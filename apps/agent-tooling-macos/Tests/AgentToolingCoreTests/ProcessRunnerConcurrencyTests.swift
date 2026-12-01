import AgentToolingTestSupport
import Darwin
import Foundation
import Testing

@testable import AgentToolingCore

struct ProcessRunnerConcurrencyTests {
    @Test func timeoutDoesNotWaitForAnExitedChildsInheritedPipes() async throws {
        let home = try FixtureHome("process-inherited-pipe-timeout")
        defer {
            stopDescendant(in: home)
            home.remove()
        }
        let started = ContinuousClock.now

        await #expect(throws: ProcessCommandRunnerError.timedOut("/bin/sh")) {
            try await ProcessCommandRunner(timeout: .seconds(1), homeURL: home.url).run(
                executable: "/bin/sh", arguments: inheritedPipeArguments(home))
        }

        #expect(started.duration(to: .now) < .seconds(5))
        #expect(FileManager.default.fileExists(atPath: home.appending("processes").path))
    }

    @Test func cancellationDoesNotWaitForAnExitedChildsInheritedPipes() async throws {
        let home = try FixtureHome("process-inherited-pipe-cancel")
        defer {
            stopDescendant(in: home)
            home.remove()
        }
        let operation = Task {
            try await ProcessCommandRunner(timeout: .seconds(30), homeURL: home.url).run(
                executable: "/bin/sh", arguments: inheritedPipeArguments(home))
        }
        defer { operation.cancel() }
        // Wait for the shell to exit, leaving only the background descendant's
        // copies of stdout and stderr open, before requesting cancellation.
        var exited = false
        for _ in 0..<200 {
            if let parent = processIdentifiers(in: home).first, Darwin.kill(parent, 0) == -1, errno == ESRCH {
                exited = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(exited)
        let cancelled = ContinuousClock.now
        operation.cancel()

        await #expect(throws: CancellationError.self) { try await operation.value }

        #expect(cancelled.duration(to: .now) < .seconds(5))
    }

    @Test func normalCompletionPreservesOutputWrittenAfterTheDirectChildExits() async throws {
        let output = try await ProcessCommandRunner(timeout: .seconds(10)).run(
            executable: "/bin/sh",
            arguments: ["-c", "( /bin/sleep 0.1; printf 'late output'; printf 'late error' >&2 ) & exit 0"])

        #expect(output.status == 0)
        #expect(output.standardOutput == "late output")
        #expect(output.standardError == "late error")
    }

    private func inheritedPipeArguments(_ home: FixtureHome) -> [String] {
        ["-c", "/bin/sleep 10 & printf '%s %s' \"$$\" \"$!\" > \"$1\"; exit 0", "fixture", home.appending("processes").path]
    }

    private func processIdentifiers(in home: FixtureHome) -> [pid_t] {
        guard let text = try? String(contentsOf: home.appending("processes"), encoding: .utf8) else { return [] }
        return text.split(separator: " ").compactMap { pid_t($0) }
    }

    private func stopDescendant(in home: FixtureHome) {
        if let descendant = processIdentifiers(in: home).dropFirst().first {
            _ = Darwin.kill(descendant, SIGKILL)
        }
    }

    @Test func concurrentInputAndOutputDoNotBlockConcurrencyWorkers() async throws {
        let input = Data(repeating: 0x61, count: 131_072)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<32 {
                group.addTask {
                    // Only a hang should run out of this time: at the start of
                    // a parallel run, a command that ends at once can wait
                    // seconds for its task to resume.
                    let output = try await ProcessCommandRunner(timeout: .seconds(30)).run(
                        executable: "/bin/cat", arguments: [], standardInput: input)
                    #expect(output.status == 0)
                    #expect(output.standardOutput.utf8.count == input.count)
                    #expect(output.standardOutput.utf8.allSatisfy { $0 == 0x61 })
                    #expect(output.standardError.isEmpty)
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func bothOutputStreamsAreDrainedAfterTheirCaptureLimits() async throws {
        // A stream left undrained hangs the command; only that should run out
        // of this time, not a parallel run's slow start.
        let output = try await ProcessCommandRunner(timeout: .seconds(30)).run(
            executable: "/bin/sh",
            arguments: ["-c", "/usr/bin/head -c 1114112 /dev/zero; /usr/bin/head -c 1114112 /dev/zero >&2"])
        let marker = "\n[output truncated after 1048576 bytes]"
        #expect(output.status == 0)
        for captured in [output.standardOutput, output.standardError] {
            #expect(captured.hasSuffix(marker))
            #expect(captured.utf8.count == 1_048_576 + marker.utf8.count)
        }
    }
}
