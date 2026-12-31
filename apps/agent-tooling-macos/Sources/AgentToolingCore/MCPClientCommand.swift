import Foundation

/// The one place that knows how each client spells an MCP command.
///
/// These argument shapes are matched exactly by `OperationCommandPolicy`, so a
/// change here that the policy does not recognise turns into a refused step
/// rather than a wrong command. They were previously written out in three
/// places — the app's own configuration plan, the multi-server stack builder,
/// and the registry's install routes — which meant a client changing its CLI
/// needed three edits to stay consistent, and any one of them drifting would
/// only surface when a plan was executed.
enum MCPClientCommand {
    static func executable(for client: ClientKind) -> String {
        ClientExecutableLocator.executableName(for: client)
    }

    /// The scope word a client expects. Gemini has no separate local scope, so
    /// a local request is spelled as project there rather than silently
    /// widening to user. Kiro speaks `global`/`workspace` (verified against
    /// kiro-cli 2.23.0), so both project scopes map to `workspace`.
    static func scopeArgument(for scope: ToolingScope, client: ClientKind) -> String {
        let requested: String =
            switch scope {
            case .project, .workspace: "project"
            case .localProject: "local"
            default: "user"
            }
        if client == .gemini, requested == "local" { return "project" }
        if client == .kiro { return requested == "user" ? "global" : "workspace" }
        return requested
    }

    /// Bridges a stored display name back to a scope. Records hold the display
    /// string rather than the enum, so this keeps that translation in one place
    /// too.
    static func scope(fromDisplayName displayName: String) -> ToolingScope {
        ToolingScope.allCases.first { $0.displayName == displayName } ?? .user
    }

    static func addArguments(
        serverID: String,
        transport: MCPTransport,
        destination: ValidatedMCPDestination,
        client: ClientKind,
        scope: ToolingScope
    ) -> [String] {
        let scopeWord = scopeArgument(for: scope, client: client)
        switch (client, transport) {
        case (.claude, .http):
            return ["mcp", "add", "--transport", "http", "--scope", scopeWord, serverID, destination.endpoint]
        case (.claude, .stdio):
            return ["mcp", "add", "--transport", "stdio", "--scope", scopeWord, serverID, "--"] + destination.command
        // Codex's MCP command exposes no scope flag. A non-user scope is
        // refused before it reaches here rather than being written into the
        // global configuration under a scope the CLI cannot honour.
        case (.codex, .http):
            return ["mcp", "add", serverID, "--url", destination.endpoint]
        case (.codex, .stdio):
            return ["mcp", "add", serverID, "--"] + destination.command
        case (.gemini, .http), (.grok, .http):
            return ["mcp", "add", "--scope", scopeWord, "--transport", "http", serverID, destination.endpoint]
        case (.gemini, .stdio):
            // Gemini CLI 0.74 requires the executable as its second positional.
            // Put the separator before server arguments so --trust and --env
            // can never be interpreted as options to Gemini.
            guard let program = destination.command.first else { return [] }
            var arguments = ["mcp", "add", "--scope", scopeWord, "--transport", "stdio", serverID, program]
            if destination.command.count > 1 { arguments += ["--"] + destination.command.dropFirst() }
            return arguments
        case (.grok, .stdio):
            return ["mcp", "add", "--scope", scopeWord, "--transport", "stdio", serverID, "--"] + destination.command
        case (.antigravity, .http):
            return ["mcp", "add", "--type", "http", serverID, destination.endpoint]
        case (.antigravity, .stdio):
            return ["mcp", "add", "--type", "stdio", serverID, "--"] + destination.command
        // Verified against kiro-cli 2.23.0 (`kiro-cli mcp add --help`): named
        // flags rather than positional arguments, one `--args` per argument.
        case (.kiro, .http):
            return ["mcp", "add", "--name", serverID, "--url", destination.endpoint, "--scope", scopeWord, "--force"]
        case (.kiro, .stdio):
            guard let command = destination.command.first else { return [] }
            return ["mcp", "add", "--name", serverID, "--command", command, "--scope", scopeWord, "--force"]
                + destination.command.dropFirst().flatMap { ["--args", $0] }
        }
    }

    static func removeArguments(serverID: String, client: ClientKind, scope: ToolingScope) -> [String] {
        let scopeWord = scopeArgument(for: scope, client: client)
        switch client {
        case .claude: return ["mcp", "remove", "--scope", scopeWord, serverID]
        case .codex: return ["mcp", "remove", serverID]
        case .gemini, .grok: return ["mcp", "remove", "--scope", scopeWord, serverID]
        case .antigravity: return ["mcp", "remove", serverID]
        case .kiro: return ["mcp", "remove", "--name", serverID, "--scope", scopeWord]
        }
    }

    /// Never widen a project request to a user's global configuration.
    static func supportsScope(_ scope: ToolingScope, client: ClientKind) -> Bool {
        switch client {
        case .codex, .antigravity: scope == .user
        case .grok: scope == .user || scope == .project
        case .claude, .gemini, .kiro: true
        }
    }

    /// The OAuth login command for one server, for the clients that run one.
    ///
    /// Claude Code and Codex open the browser themselves; nil for the clients
    /// that have no verified login (Gemini here, Kiro CLI as of 2.23.0), so a
    /// caller offers re-authentication exactly where a command exists to run.
    /// The shape is matched by `OperationCommandPolicy`, so a name that is not
    /// a safe identifier is refused at execution rather than mis-run.
    static func loginArguments(client: ClientKind, serverID: String) -> [String]? {
        switch client {
        // `--no-browser` makes the tool print the authorization URL instead of
        // opening a browser from inside a process the app owns; the app opens
        // that URL itself, so the person sees where they are being sent.
        case .claude, .codex: ["mcp", "login", serverID, "--no-browser"]
        case .gemini, .kiro, .grok, .antigravity: nil
        }
    }
}
