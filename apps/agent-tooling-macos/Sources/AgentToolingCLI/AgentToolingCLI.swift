import AgentToolingCore
import Darwin
import Foundation

@main
struct AgentToolingCLI {
    static func main() async {
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            writeError("agent-tooling: \(error.localizedDescription)\n")
            Darwin.exit(1)
        }
    }

    private static func run(_ arguments: [String]) async throws {
        guard let command = arguments.first else {
            printHelp()
            return
        }
        let remaining = Array(arguments.dropFirst())
        switch command {
        case "help", "--help", "-h":
            printHelp()
        case "access":
            try access(remaining)
        case "scan":
            try await scan(remaining)
        case "doctor":
            try await doctor(remaining)
        case "search":
            try search(remaining)
        case "request":
            try request(remaining)
        case "export-diagnostics":
            try exportDiagnostics(remaining)
        default:
            throw CLIError.unknownCommand(command)
        }
    }

    private static func access(_ arguments: [String]) throws {
        let options = try CLIOptions(
            arguments: arguments, valueOptions: ["--home", "--t3-home", "--project"], flagOptions: ["--json", "--grok-sources"])
        try options.requireNoPositionals()
        for option in ["--home", "--t3-home", "--project"] {
            guard let url = options.fileURL(for: option) else { continue }
            guard url.path != "/", (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                throw CLIError.invalidValue(option)
            }
        }
        let home = options.fileURL(for: "--home") ?? FileManager.default.homeDirectoryForCurrentUser
        let project = options.fileURL(for: "--project")
        if let project, !ProjectDiscovery.isEligibleProjectRoot(project, homeURL: home) { throw CLIError.invalidValue("--project") }
        let review = ToolAccessReview(
            homeURL: home, t3Home: options.fileURL(for: "--t3-home"), project: project,
            includeGrokSources: options.contains("--grok-sources"))
        try writeJSON(review.inspect())
    }

    private static func scan(_ arguments: [String]) async throws {
        let options = try CLIOptions(arguments: arguments, valueOptions: ["--home"])
        try options.requireNoPositionals()
        let homeURL = options.fileURL(for: "--home") ?? FileManager.default.homeDirectoryForCurrentUser
        let observations = await ClientAdapterRegistry().scanAll(homeURL: homeURL, runner: ProcessCommandRunner(homeURL: homeURL))
        try writeJSON(observations)
    }

    private static func doctor(_ arguments: [String]) async throws {
        let options = try CLIOptions(arguments: arguments, valueOptions: ["--home"], flagOptions: ["--json"])
        try options.requireNoPositionals()
        let homeURL = options.fileURL(for: "--home") ?? FileManager.default.homeDirectoryForCurrentUser
        let observations = await ClientAdapterRegistry().scanAll(homeURL: homeURL, runner: ProcessCommandRunner(homeURL: homeURL))
        let unavailable = observations.filter { !$0.isCommandAvailable }.map(\.surface)
        try writeJSON(
            DoctorReport(
                schemaVersion: IntegrationResponseLimits.schemaVersion,
                isHealthy: unavailable.isEmpty,
                unavailableTargets: unavailable,
                observations: observations
            ))
        if !unavailable.isEmpty { Darwin.exit(2) }
    }

    private static func search(_ arguments: [String]) throws {
        let options = try CLIOptions(
            arguments: arguments,
            valueOptions: ["--query", "--workspace", "--limit", "--kind"],
            flagOptions: ["--json"]
        )
        try options.requireNoPositionals()
        let query = (options.value(for: "--query") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count <= IntegrationResponseLimits.searchQueryMaximumCharacters,
            !IntegrationTextSanitizer.containsUnsupportedControlCharacter(query)
        else {
            throw CLIError.invalidValue("--query")
        }
        let limit: Int
        if let rawLimit = options.value(for: "--limit") {
            guard let parsedLimit = Int(rawLimit), (1...IntegrationResponseLimits.searchMaximumLimit).contains(parsedLimit) else {
                throw CLIError.invalidValue("--limit")
            }
            limit = parsedLimit
        } else {
            limit = IntegrationResponseLimits.searchDefaultLimit
        }
        let kinds: Set<String>?
        if let kind = options.value(for: "--kind") {
            guard ["skill", "mcp-server", "plugin"].contains(kind) else {
                throw CLIError.invalidValue("--kind")
            }
            kinds = [kind]
        } else {
            kinds = nil
        }
        let snapshot = try Self.workspaceSnapshot(root: options.fileURL(for: "--workspace"))
        try writeJSON(IntegrationSearchIndex.response(for: snapshot, query: query, kinds: kinds, limit: limit))
    }

    /// Opens the workspace this Mac uses.
    ///
    /// `--workspace` names the app's support folder, not the store inside it,
    /// so a test can point the CLI at a scratch copy without knowing how the
    /// store is laid out. Nothing is created: a CLI that made a workspace by
    /// being run would make one nobody chose to have.
    private static func openWorkspace(root: URL?) throws -> WorkspaceRevisionStore {
        let locator = try WorkspaceLocator(
            root: root?.standardizedFileURL
                ?? (try WorkspaceLocator.defaultRoot()))
        guard let store = try locator.open() else { throw CLIError.noWorkspace }
        return store
    }

    private static func workspaceSnapshot(root: URL?) throws -> WorkspaceSnapshot {
        try VersionedInventorySource(store: try openWorkspace(root: root)).workspaceSnapshot()
    }

    private static func request(_ arguments: [String]) throws {
        guard let subcommand = arguments.first else { throw CLIError.missingPositional("request type") }
        let remaining = Array(arguments.dropFirst())
        switch subcommand {
        case "create-skill":
            try createSkillRequest(remaining)
        default:
            throw CLIError.unknownRequest(subcommand)
        }
    }

    private static func createSkillRequest(_ arguments: [String]) throws {
        let options = try CLIOptions(
            arguments: arguments,
            valueOptions: ["--provider", "--scope", "--targets", "--project", "--name", "--workspace"],
            flagOptions: ["--instruction-stdin", "--json"]
        )
        try options.requireNoPositionals()
        // The assistant that writes the draft. Both run locally, signed in as
        // the person; the app shows every file before anything is saved.
        let client: ClientKind
        switch options.value(for: "--provider") {
        case "codex": client = .codex
        case "claude", "claude-code": client = .claude
        default: throw CLIError.invalidProvider
        }
        guard options.contains("--instruction-stdin") else {
            throw CLIError.missingOption("--instruction-stdin")
        }
        let instruction =
            try BoundedInputReader.readUTF8(
                from: .standardInput,
                maximumBytes: SkillDraftRequest.maximumInstructionBytes
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty,
            instruction.count <= SkillDraftRequest.maximumInstructionCharacters,
            !IntegrationTextSanitizer.containsUnsupportedControlCharacter(instruction, allowsLineBreaks: true)
        else { throw CLIError.invalidInstruction }

        let scope: ToolingScope
        switch options.value(for: "--scope") {
        case "global", "user": scope = .user
        case "project": scope = .project
        default: throw CLIError.invalidValue("--scope")
        }

        guard let rawTargets = options.value(for: "--targets") else { throw CLIError.missingOption("--targets LIST") }
        guard let targets = IntegrationTextSanitizer.parseTargets(rawTargets) else { throw CLIError.invalidValue("--targets") }
        let proposedName: String?
        if let name = options.value(for: "--name"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            proposedName = try WorkspaceLibrary.normalizedIdentifier(name)
        } else {
            proposedName = nil
        }

        var projectRoot: String?
        if scope == .project {
            guard let rawProject = options.value(for: "--project") else {
                throw CLIError.missingOption("--project PATH")
            }
            let projectURL = URL(fileURLWithPath: rawProject, isDirectory: true).standardizedFileURL
            let values = try projectURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard projectURL.path(percentEncoded: false).hasPrefix("/"),
                projectURL.path(percentEncoded: false) != "/",
                values.isDirectory == true,
                values.isSymbolicLink != true
            else { throw CLIError.invalidValue("--project") }
            projectRoot = projectURL.path(percentEncoded: false)
        } else if options.value(for: "--project") != nil {
            throw CLIError.invalidValue("--project")
        }

        let store = try Self.openWorkspace(root: options.fileURL(for: "--workspace"))
        var draftRequest = SkillDraftRequest(
            client: client,
            instruction: instruction,
            proposedName: proposedName,
            scope: scope,
            projectRoot: projectRoot,
            targets: targets
        )
        let outcome = try PendingRequestQueueService.enqueue(
            kind: .createSkill,
            title: "Create the skill '\(proposedName ?? "(unnamed)")'",
            summary: "Agent Tooling CLI is asking to create a skill"
                + (proposedName.map { " named '\($0)'" } ?? "") + ".",
            componentID: proposedName,
            scope: scope,
            targets: targets,
            reason: nil,
            reviewDetails: PendingRequestReviewDetails(
                projectRoot: projectRoot,
                instruction: instruction
            ),
            fingerprintInputs: draftRequest.pendingRequestFingerprintInputs,
            clientLabel: "Agent Tooling CLI",
            store: store,
            identifier: draftRequest.id
        )
        draftRequest.id = outcome.request.id
        do {
            try store.saveRequestDraft(draftRequest.id, draftRequest, replacingExisting: false)
        } catch {
            if !outcome.collapsed {
                _ = try? PendingRequestQueueService.resolve(
                    id: outcome.request.id,
                    expectedFingerprint: outcome.request.fingerprint,
                    store: store
                )
            }
            throw error
        }
        try writeJSON(
            IntegrationRequestResponse(
                schemaVersion: IntegrationResponseLimits.schemaVersion,
                request: .init(id: outcome.request.id, state: "pending-review")
            ))
    }

    private static func exportDiagnostics(_ arguments: [String]) throws {
        let options = try CLIOptions(arguments: arguments, valueOptions: ["--workspace", "--home", "--app-version"])
        let destinationPath = try options.requireOnePositional(label: "destination file")
        let workspaceURL = options.fileURL(for: "--workspace")
        let homeURL = options.fileURL(for: "--home") ?? FileManager.default.homeDirectoryForCurrentUser
        let snapshot = try Self.workspaceSnapshot(root: workspaceURL)
        let exporter = DiagnosticBundleExporter(homeURL: homeURL)
        let manifest = exporter.manifest(
            snapshot: snapshot,
            appVersion: options.value(for: "--app-version") ?? "development"
        )
        let destination = URL(fileURLWithPath: destinationPath)
        try exporter.export(manifest, to: destination)
        print(destination.standardizedFileURL.path(percentEncoded: false))
    }

    private static func writeJSON<Value: Encodable>(_ value: Value, prettyPrinted: Bool = false) throws {
        var data = try AgentToolingCoding.encoder(prettyPrinted: prettyPrinted).encode(value)
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    private static func writeError(_ value: String) {
        FileHandle.standardError.write(Data(value.utf8))
    }

    private static func printHelp() {
        print(
            """
            Usage: agent-tooling <command> [options]

              access [--json] [--home PATH] [--t3-home PATH] [--project PATH] [--grok-sources]
                  Read local MCP, plugin and permission settings. No commands or sign-ins.
                  --grok-sources also checks Claude and Cursor files for possible Grok sources.
              scan [--home PATH]
              doctor [--home PATH]
              search [--query TEXT] [--kind skill|mcp-server|plugin] [--limit 1...100] [--workspace PATH] [--json]
              request create-skill --provider claude|codex --scope global|project --targets LIST --instruction-stdin [--project PATH]
              export-diagnostics OUTPUT.json [--workspace PATH] [--home PATH] [--app-version VERSION]

            Access, scan, doctor, search, and diagnostics are read-only. Requests only add bounded items to the app's review
            queue. Client changes can be approved and run only inside the macOS app.
            """)
    }
}

private struct CLIOptions {
    private var positionals: [String] = []
    private var values: [String: String] = [:]
    private var flags: Set<String> = []

    init(arguments: [String], valueOptions: Set<String>, flagOptions: Set<String> = []) throws {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix("--") {
                if flagOptions.contains(argument) {
                    guard !flags.contains(argument) else { throw CLIError.duplicateOption(argument) }
                    flags.insert(argument)
                    index += 1
                    continue
                }
                guard valueOptions.contains(argument), index + 1 < arguments.count else {
                    throw CLIError.unknownOrIncompleteOption(argument)
                }
                guard values[argument] == nil else { throw CLIError.duplicateOption(argument) }
                values[argument] = arguments[index + 1]
                index += 2
            } else {
                positionals.append(argument)
                index += 1
            }
        }
    }

    func value(for option: String) -> String? { values[option] }
    func contains(_ option: String) -> Bool { flags.contains(option) }

    func fileURL(for option: String) -> URL? {
        value(for: option).map { URL(fileURLWithPath: $0).standardizedFileURL }
    }

    func requireNoPositionals() throws {
        guard positionals.isEmpty else { throw CLIError.unexpectedArguments }
    }

    func requireOnePositional(label: String) throws -> String {
        guard positionals.count == 1, let value = positionals.first else {
            throw CLIError.missingPositional(label)
        }
        return value
    }
}

private enum CLIError: LocalizedError {
    case unknownCommand(String)
    case unknownOrIncompleteOption(String)
    case duplicateOption(String)
    case missingOption(String)
    case missingPositional(String)
    case unexpectedArguments
    case invalidValue(String)
    case invalidProvider
    case invalidInstruction
    case unknownRequest(String)
    case noWorkspace

    var errorDescription: String? {
        switch self {
        case .unknownCommand(let command): "Unknown command '\(command)'. Run agent-tooling help."
        case .unknownOrIncompleteOption(let option): "Unknown option or missing value for '\(option)'."
        case .duplicateOption(let option): "Option '\(option)' was provided more than once."
        case .missingOption(let option): "Required option missing: \(option)."
        case .missingPositional(let label): "Provide exactly one \(label)."
        case .unexpectedArguments: "This command does not accept positional arguments."
        case .invalidValue(let option): "The value for '\(option)' is invalid."
        case .invalidProvider:
            "Skill creation runs in your signed-in local Claude Code or Codex: pass --provider claude or --provider codex."
        case .invalidInstruction: "Provide a non-empty UTF-8 instruction no larger than 64 KB."
        case .unknownRequest(let request): "Unknown request type '\(request)'."
        case .noWorkspace:
            "This Mac has no Agent Tooling workspace yet. Open Agent Tooling once to set one up."
        }
    }
}
