import Darwin
import Foundation

public struct CommandOutput: Sendable, Hashable {
    public var status: Int32
    public var standardOutput: String
    public var standardError: String

    public init(status: Int32, standardOutput: String, standardError: String) {
        self.status = status
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], currentDirectory: URL?) async throws -> CommandOutput
}

/// Runs a process with a bounded, non-interactive standard-input payload.
///
/// This is deliberately separate from ``CommandRunning`` so existing read-only
/// probes and their test doubles do not need to accept input. Callers must still
/// provide an executable and an argument array; no shell command string is
/// accepted by this interface.
public protocol StandardInputCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        standardInput: Data,
        currentDirectory: URL?
    ) async throws -> CommandOutput
}

public struct ProcessCommandRunner: CommandRunning, StandardInputCommandRunning {
    private static let maximumStandardInputBytes = 1_048_576
    private static let readChunkBytes = 65_536
    private static let pipeIOQueue = DispatchQueue(label: "AgentTooling.ProcessCommandRunner.pipeIO", qos: .userInitiated)
    private let timeout: Duration
    private let homeURL: URL
    private var maximumOutputBytes = 1_048_576

    public init(timeout: Duration = .seconds(60), homeURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.timeout = timeout
        self.homeURL = homeURL
    }

    /// A transport may need a larger bounded blob while ordinary commands
    /// retain the one-megabyte default and this runner's home and timeout.
    func capturingOutput(upTo maximumBytes: Int) -> Self {
        var copy = self
        copy.maximumOutputBytes = max(1, maximumBytes)
        return copy
    }

    public func run(executable: String, arguments: [String], currentDirectory: URL? = nil) async throws -> CommandOutput {
        try await runProcessWithTimeout(
            executable: executable,
            arguments: arguments,
            standardInput: nil,
            currentDirectory: currentDirectory
        )
    }

    public func run(
        executable: String,
        arguments: [String],
        standardInput: Data,
        currentDirectory: URL? = nil
    ) async throws -> CommandOutput {
        guard standardInput.count <= Self.maximumStandardInputBytes else {
            throw ProcessCommandRunnerError.standardInputTooLarge(executable, Self.maximumStandardInputBytes)
        }
        return try await runProcessWithTimeout(
            executable: executable,
            arguments: arguments,
            standardInput: standardInput,
            currentDirectory: currentDirectory
        )
    }

    private func runProcessWithTimeout(
        executable: String,
        arguments: [String],
        standardInput: Data?,
        currentDirectory: URL?
    ) async throws -> CommandOutput {
        try Task.checkCancellation()
        let controller = RunningProcessController()
        let timeoutSource = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timeoutSource.setEventHandler {
            controller.requestTimeoutIfActive()
        }
        timeoutSource.schedule(
            deadline: .now() + Self.dispatchInterval(for: timeout),
            leeway: .milliseconds(5)
        )
        timeoutSource.activate()
        defer {
            _ = controller.completeTimeoutWindow()
            timeoutSource.cancel()
        }
        return try await withTaskCancellationHandler {
            do {
                let output = try await withThrowingTaskGroup(of: CommandOutput.self) { group in
                    group.addTask(priority: .userInitiated) {
                        try await Self.runProcess(
                            executable: executable,
                            arguments: arguments,
                            standardInput: standardInput,
                            currentDirectory: currentDirectory,
                            homeURL: homeURL,
                            maximumOutputBytes: maximumOutputBytes,
                            controller: controller
                        )
                    }

                    defer {
                        group.cancelAll()
                        controller.terminate()
                    }
                    guard let first = try await group.next() else {
                        throw ProcessCommandRunnerError.missingResult(executable)
                    }
                    return first
                }
                if controller.completeTimeoutWindow() {
                    throw ProcessCommandRunnerError.timedOut(executable)
                }
                return output
            } catch {
                if controller.completeTimeoutWindow() {
                    throw ProcessCommandRunnerError.timedOut(executable)
                }
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            controller.terminate()
        }
    }

    static func dispatchInterval(for duration: Duration) -> DispatchTimeInterval {
        let components = duration.components
        let seconds = max(
            0,
            Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
        )
        let nanoseconds = min(Double(Int.max), ceil(seconds * 1_000_000_000))
        return .nanoseconds(Int(nanoseconds))
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        standardInput: Data?,
        currentDirectory: URL?,
        homeURL: URL,
        maximumOutputBytes: Int,
        controller: RunningProcessController
    ) async throws -> CommandOutput {
        // An isolated home can have a deliberately missing client. Falling
        // through to the system PATH here would still run the host's copy.
        let isolatedExecutable: URL?
        if !executable.contains("/"),
            homeURL.standardizedFileURL.path != FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path,
            let client = ClientKind.allCases.first(where: { ClientExecutableLocator.executableName(for: $0) == executable })
        {
            guard let found = ClientExecutableLocator.locate(client, homeURL: homeURL) else {
                return CommandOutput(status: 127, standardOutput: "", standardError: "")
            }
            isolatedExecutable = found
        } else {
            isolatedExecutable = nil
        }
        let process = Process()
        process.currentDirectoryURL = currentDirectory
        let environment = childEnvironment(
            inheriting: ProcessInfo.processInfo.environment,
            homeURL: homeURL
        )
        process.environment = environment
        if let launchExecutable = isolatedExecutable
            ?? launchExecutableURL(
                for: executable,
                environment: environment,
                currentDirectory: currentDirectory
            )
        {
            // Resolve PATH explicitly for GUI launches. Preserve the installed
            // symlink path because dispatchers may select their tool by argv[0].
            process.executableURL = launchExecutable
            process.arguments = arguments
        } else {
            // Preserve the existing command-not-found behavior for probes of
            // optional tools. `/usr/bin/env` returns a normal nonzero status
            // instead of turning an unavailable client into a launch error.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [executable] + arguments
        }
        let standardOutput = Pipe()
        let standardError = Pipe()
        process.standardOutput = standardOutput
        process.standardError = standardError
        // App-launched commands have no interactive terminal. Giving a CLI the
        // app's inherited stdin can stop it with SIGTTIN while it waits for a
        // prompt, leaving the interface locked until the timeout expires.
        let inputPipe = standardInput.map { _ in Pipe() }
        process.standardInput = inputPipe ?? FileHandle.nullDevice
        let exitWaiter = ProcessExitWaiter()
        process.terminationHandler = { _ in exitWaiter.signal() }
        try process.run()
        controller.install(process)
        defer { controller.finish(process) }
        // Start draining before writing input so a process that emits output
        // before consuming stdin cannot fill a pipe and deadlock the caller.
        async let output = drain(standardOutput.fileHandleForReading, maximumBytes: maximumOutputBytes, controller: controller)
        async let error = drain(standardError.fileHandleForReading, maximumBytes: maximumOutputBytes, controller: controller)
        if let standardInput, let inputPipe {
            do {
                try await write(standardInput, to: inputPipe.fileHandleForWriting, controller: controller)
            } catch {
                controller.terminate()
                throw error
            }
        }
        // Native catalog commands can emit hundreds of kilobytes. Drain both
        // pipes while the child runs; waiting first can fill a pipe buffer and
        // deadlock setup checks indefinitely.
        await exitWaiter.wait()
        let capturedOutput = try await output
        let capturedError = try await error
        if controller.didTimeOut {
            throw ProcessCommandRunnerError.timedOut(executable)
        }
        try Task.checkCancellation()
        return CommandOutput(
            status: process.terminationStatus,
            standardOutput: capturedOutput.text,
            standardError: capturedError.text
        )
    }

    /// Finds an executable using the exact environment used for launch and
    /// resolves every symlink component before returning it.
    ///
    /// This remains internal so tests can cover resolution without exposing a
    /// second public process-launch API. A missing executable returns `nil` and
    /// is intentionally handled by the `/usr/bin/env` fallback above.
    static func canonicalExecutableURL(
        for executable: String,
        environment: [String: String],
        currentDirectory: URL?,
        fileManager: FileManager = .default
    ) -> URL? {
        launchExecutableURL(for: executable, environment: environment, currentDirectory: currentDirectory, fileManager: fileManager)
            .map { $0.resolvingSymlinksInPath().standardizedFileURL }
    }

    /// The installed path to launch: the first candidate — the absolute path
    /// given, or the tool by name on the launch `PATH` — whose target, after
    /// following every link, is a runnable regular file. The candidate itself
    /// is returned, links unresolved, because a shim dispatches on the name it
    /// is launched by.
    static func launchExecutableURL(
        for executable: String,
        environment: [String: String],
        currentDirectory: URL?,
        fileManager: FileManager = .default
    ) -> URL? {
        guard !executable.isEmpty, !executable.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }

        let candidates: [URL]
        if executable.hasPrefix("/") {
            candidates = [URL(fileURLWithPath: executable)]
        } else if executable.contains("/") {
            let base = currentDirectory ?? URL(filePath: fileManager.currentDirectoryPath, directoryHint: .isDirectory)
            candidates = [base.appending(path: executable)]
        } else {
            candidates = (environment["PATH"] ?? "").split(separator: ":").map {
                URL(filePath: String($0), directoryHint: .isDirectory).appending(path: executable)
            }
        }

        for candidate in candidates {
            let installed = candidate.standardizedFileURL
            let canonical = installed.resolvingSymlinksInPath().standardizedFileURL
            guard let values = try? canonical.resourceValues(forKeys: [.isRegularFileKey]),
                values.isRegularFile == true,
                fileManager.isExecutableFile(atPath: canonical.path(percentEncoded: false))
            else { continue }
            return installed
        }
        return nil
    }

    /// Constructs the complete child environment from an allowlist. GUI
    /// launches often inherit credentials, build-system flags, or dynamic
    /// loader settings that have no place in a client inventory/install
    /// command. Paths are app-owned instead of accepting a caller's leading
    /// PATH entry.
    static func childEnvironment(
        inheriting parent: [String: String],
        homeURL: URL,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> [String: String] {
        let home = plainPath(of: homeURL)
        let user = parent["USER"].flatMap(safeEnvironmentAtom) ?? NSUserName()
        let language = parent["LANG"].flatMap(safeLocale) ?? "en_US.UTF-8"
        var environment = [
            "HOME": home,
            "USER": user,
            "LOGNAME": parent["LOGNAME"].flatMap(safeEnvironmentAtom) ?? user,
            "TMPDIR": temporaryDirectory.standardizedFileURL.path(percentEncoded: false),
            "PATH": searchPath(home: home).joined(separator: ":"),
            "LANG": language,
            "LC_CTYPE": parent["LC_CTYPE"].flatMap(safeLocale) ?? language,
            "TERM": "dumb",
        ]
        if parent["NO_COLOR"] != nil { environment["NO_COLOR"] = "1" }
        return environment
    }

    /// Shared command search roots in precedence order. `home` has no trailing slash.
    static func searchPath(home: String) -> [String] {
        let folders = [
            "\(home)/.local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            "\(home)/Library/pnpm",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
            "\(home)/.npm-global/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/.asdf/shims",
            "\(home)/bin",
        ]
        return folders
    }

    /// The same folders, in the same order, as directory URLs: for a caller
    /// that looks a command up itself rather than handing its name to a child.
    static func searchDirectories(homeURL: URL) -> [URL] {
        searchPath(home: plainPath(of: homeURL)).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// A home folder as a plain path with no trailing slash, so `HOME` does not
    /// end in `/` and no search-path entry contains `//`.
    static func plainPath(of homeURL: URL) -> String {
        let raw = homeURL.standardizedFileURL.path(percentEncoded: false)
        return raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    private static func safeEnvironmentAtom(_ value: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !value.isEmpty, value.count <= 128,
            value.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { return nil }
        return value
    }

    private static func safeLocale(_ value: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._@-"))
        guard !value.isEmpty, value.count <= 64,
            value.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { return nil }
        return value
    }

    private static func drain(
        _ handle: FileHandle, maximumBytes: Int, controller: RunningProcessController
    ) async throws -> CapturedStream {
        try await withCheckedThrowingContinuation { continuation in
            let captured = ProcessStreamCapture(limit: maximumBytes)
            let channel = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: pipeIOQueue) { _ in
                try? handle.close()
            }
            channel.setLimit(highWater: readChunkBytes)
            controller.install(channel)
            channel.read(offset: 0, length: Int.max, queue: pipeIOQueue) { done, chunk, error in
                if let chunk { captured.append(chunk) }
                guard done else { return }
                channel.close()
                controller.finish(channel)
                if error == 0 {
                    continuation.resume(returning: captured.result())
                } else {
                    continuation.resume(throwing: POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO))
                }
            }
        }
    }

    private static func write(_ data: Data, to handle: FileHandle, controller: RunningProcessController) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let channel = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: pipeIOQueue) { _ in
                // EOF must reach the child even if the caller is cancelled or a write fails.
                try? handle.close()
            }
            let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
            controller.install(channel)
            channel.write(offset: 0, data: bytes, queue: pipeIOQueue) { done, _, error in
                guard done else { return }
                channel.close()
                controller.finish(channel)
                if error == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO))
                }
            }
        }
    }
}

private struct CapturedStream: Sendable {
    var text: String
}

/// DispatchIO drains ready pipe data without parking a Swift concurrency worker.
private final class ProcessStreamCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var captured = Data()
    private var wasTruncated = false

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ chunk: DispatchData) {
        lock.withLock {
            let remaining = limit - captured.count
            if remaining > 0 { captured.append(contentsOf: chunk.prefix(remaining)) }
            if chunk.count > remaining { wasTruncated = true }
        }
    }

    func result() -> CapturedStream {
        lock.withLock {
            var text = String(decoding: captured, as: UTF8.self)
            if wasTruncated { text += "\n[output truncated after \(limit) bytes]" }
            return CapturedStream(text: text)
        }
    }
}

private final class ProcessExitWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var didExit = false

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if didExit {
                lock.unlock()
                continuation.resume()
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }
    }

    func signal() {
        lock.lock()
        didExit = true
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }
}

private final class RunningProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var processGroupIdentifier: pid_t?
    private var terminationRequested = false
    private var timeoutRequested = false
    private var timeoutActive = true
    private var channels: [ObjectIdentifier: DispatchIO] = [:]

    var didTimeOut: Bool {
        lock.withLock { timeoutRequested }
    }

    func install(_ process: Process) {
        let processIdentifier = process.processIdentifier
        let groupIdentifier = Darwin.setpgid(processIdentifier, processIdentifier) == 0 ? processIdentifier : nil
        lock.lock()
        self.process = process
        processGroupIdentifier = groupIdentifier
        let terminateNow = terminationRequested
        lock.unlock()
        if terminateNow, process.isRunning { signal(process, groupIdentifier: groupIdentifier, signal: SIGTERM) }
    }

    func install(_ channel: DispatchIO) {
        let stopNow = lock.withLock {
            channels[ObjectIdentifier(channel)] = channel
            return terminationRequested
        }
        if stopNow { channel.close(flags: .stop) }
    }

    func finish(_ channel: DispatchIO) {
        _ = lock.withLock { channels.removeValue(forKey: ObjectIdentifier(channel)) }
    }

    func requestTimeoutIfActive() {
        lock.lock()
        guard timeoutActive else {
            lock.unlock()
            return
        }
        timeoutActive = false
        terminationRequested = true
        timeoutRequested = true
        let process = process
        let groupIdentifier = processGroupIdentifier
        let channels = Array(channels.values)
        lock.unlock()
        // A descendant may still hold a pipe after the direct child has exited.
        // Stop pending reads and writes as well as the process so EOF is never
        // required to complete a timed-out command.
        for channel in channels { channel.close(flags: .stop) }
        terminate(process, groupIdentifier: groupIdentifier)
    }

    @discardableResult
    func completeTimeoutWindow() -> Bool {
        lock.withLock {
            timeoutActive = false
            return timeoutRequested
        }
    }

    func terminate() {
        lock.lock()
        terminationRequested = true
        let process = process
        let groupIdentifier = processGroupIdentifier
        let channels = Array(channels.values)
        lock.unlock()
        for channel in channels { channel.close(flags: .stop) }
        terminate(process, groupIdentifier: groupIdentifier)
    }

    private func terminate(_ process: Process?, groupIdentifier: pid_t?) {
        guard let process, process.isRunning else { return }
        signal(process, groupIdentifier: groupIdentifier, signal: SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self, weak process] in
            guard let self, let process else { return }
            self.lock.lock()
            let isCurrentProcess = self.process === process
            let groupIdentifier = self.processGroupIdentifier
            self.lock.unlock()
            if isCurrentProcess, process.isRunning {
                self.signal(process, groupIdentifier: groupIdentifier, signal: SIGKILL)
            }
        }
    }

    func finish(_ process: Process) {
        lock.lock()
        if self.process === process {
            self.process = nil
            processGroupIdentifier = nil
            timeoutActive = false
        }
        lock.unlock()
    }

    private func signal(_ process: Process, groupIdentifier: pid_t?, signal: Int32) {
        if let groupIdentifier {
            _ = Darwin.kill(-groupIdentifier, signal)
        } else {
            for descendant in ProcessTree.descendantIdentifiers(of: process.processIdentifier).reversed() {
                _ = Darwin.kill(descendant, signal)
            }
            _ = Darwin.kill(process.processIdentifier, signal)
        }
    }
}

/// Finds a process's descendants so they can be signalled individually.
///
/// Putting a child in its own process group is the clean way to stop a whole
/// tree, but `setpgid` from the parent races the child's own `exec` and loses
/// once the child has run. Every place that spawns a wrapper — `npx` and
/// friends start children of their own — needs this fallback, so it lives in
/// one place rather than being written out again at each spawn site.
enum ProcessTree {
    static func descendantIdentifiers(of parent: pid_t, limit: Int = 1_024) -> [pid_t] {
        var result: [pid_t] = []
        var pending = [parent]
        var visited = Set([parent])
        while let current = pending.popLast(), result.count < limit {
            let requiredBytes = Darwin.proc_listchildpids(current, nil, 0)
            guard requiredBytes > 0 else { continue }
            var children = [pid_t](repeating: 0, count: Int(requiredBytes) / MemoryLayout<pid_t>.stride)
            let populatedBytes = children.withUnsafeMutableBytes {
                Darwin.proc_listchildpids(current, $0.baseAddress, requiredBytes)
            }
            guard populatedBytes > 0 else { continue }
            let populatedCount = min(Int(populatedBytes) / MemoryLayout<pid_t>.stride, children.count)
            for child in children.prefix(populatedCount) where child > 0 && visited.insert(child).inserted {
                result.append(child)
                pending.append(child)
            }
        }
        return result
    }
}

/// Why a command did not return an output. Public so a test double can stand
/// in for the runner exactly, a timeout included.
public enum ProcessCommandRunnerError: LocalizedError, Equatable, Sendable {
    case timedOut(String)
    case missingResult(String)
    case standardInputTooLarge(String, Int)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let command): "\(command) did not finish within the allowed time and was stopped."
        case .missingResult(let command): "\(command) ended without returning a result."
        case .standardInputTooLarge(let command, let maximumBytes):
            "\(command) standard input exceeds the \(maximumBytes / 1_024) KB limit."
        }
    }
}
