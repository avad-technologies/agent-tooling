import AgentToolingCore
import Foundation
import Observation

@MainActor @Observable
final class WorkspaceAccessSession {
    var selection = ToolAccessApp.t3Code
    private(set) var report: ToolAccessReport?
    private(set) var project: URL?
    private(set) var isChecking = false
    private(set) var includeGrokSources = false

    /// The next check is explicit. Stale results never appear under a
    /// different project, T3 profile or managed-app filter.
    func changeScope(project: URL?, grokSources: Bool? = nil) {
        guard !isChecking else { return }
        if let grokSources { includeGrokSources = grokSources }
        self.project = project
        report = nil
    }

    func check(home: URL, t3Home: URL? = nil, project: URL? = nil, clients: Set<ClientKind> = Set(ClientKind.allCases)) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let review = ToolAccessReview(
            homeURL: home, t3Home: t3Home, project: project, clients: clients, includeGrokSources: includeGrokSources)
        let next = await Task.detached(priority: .userInitiated) { review.inspect() }.value
        self.project = project
        report = next
    }
}

/// A person's own dated check is always kept separate from a file observation.
/// The values are fixed choices. There is no place for a token or an account ID.
struct PersonalAccessCheck: Codable, Equatable {
    enum Answer: String, CaseIterable, Codable {
        case off = "Off"
        case ask = "Ask"
        case limited = "Limited"
        case allowed = "Allowed"
    }

    let answer: Answer
    let date: Date

    static func key(app: ToolAccessApp, control: String) -> String { "\(app.id).\(control)" }

    static func read(_ data: Data) -> [String: PersonalAccessCheck] {
        (try? JSONDecoder().decode([String: PersonalAccessCheck].self, from: data)) ?? [:]
    }

    static func updating(_ data: Data, key: String, answer: Answer?, date: Date = .now) -> Data {
        var checks = read(data)
        checks[key] = answer.map { PersonalAccessCheck(answer: $0, date: date) }
        return (try? JSONEncoder().encode(checks)) ?? data
    }
}

extension ToolAccessReport.Finding {
    /// Counts describe saved entries across the checked scopes. Possible
    /// imports and the last live scan never inflate a client’s total.
    var accessSubtitle: String {
        guard app.client != nil, presence == .command, !incomplete else { return presence.rawValue }
        let servers = entries.count { $0.kind == .server }
        let plugins = entries.count { $0.kind == .plugin }
        let possible = entries.count { $0.kind == .possibleServer }
        var parts: [String] = []
        if servers > 0 { parts.append("\(servers) MCP") }
        if plugins > 0 { parts.append(CountNoun.plugin.phrase(plugins)) }
        if parts.isEmpty, possible > 0 { return CountNoun("possible import").phrase(possible) }
        return parts.isEmpty ? presence.rawValue : parts.joined(separator: " · ")
    }
}

extension ToolAccessApp {
    var accessSymbol: String {
        if let client { return ClientBrandIcon.symbol(for: client) }
        switch self {
        case .t3Code: return "rectangle.split.3x1"
        case .agentTooling: return "slider.horizontal.3"
        case .claudeDuet: return "bubble.left.and.bubble.right"
        case .dot: return "circle.inset.filled"
        case .grokBot: return "desktopcomputer"
        case .geminiApp: return "sparkles"
        case .antigravityApp: return "triangle"
        default: return "terminal"
        }
    }

    var accessSummary: String {
        switch self {
        case .t3Code:
            "In Settings › Tools, Add copies a server into T3 Code. Turn on lets supported agents load their own copy again. Neither changes the original file. Check the active session for available tools."
        case .agentTooling:
            "A connected agent can read your library and queue requests. Each change still needs your review in Agent Tooling."
        case .claudeDuet:
            "Open Settings › This Mac to check app control, folders, Calendar, Reminders and access from other devices. Under Connections, review connectors and Other Claude apps."
        case .grokBot:
            "Check Settings › Computer › Your computer. A team policy can restrict this Mac further. The cloud computer has separate access. In General, review Auto Review and Security key. Each use of a hardware key still needs approval."
        case .dot:
            "Check shared plugin permissions in ChatGPT’s Plugins tab. In your Dot profile, review Computers and action approvals. Verify ChatGPT’s camera, microphone and screen access in macOS."
        case .geminiApp:
            "Review Connected Apps and browser actions in Gemini. Gemini CLI and Antigravity have separate settings."
        case .antigravityApp:
            "Review Settings › Permissions in the app. Antigravity CLI uses separate rules. The two share MCP settings shown under Antigravity CLI."
        case .claude:
            "User settings and MCP registrations are separate from Claude account connectors. Check /permissions in the session for active rules."
        case .codex:
            "User defaults can be overridden by profiles, project policy or the session host. Check /status and /permissions in the active session."
        case .gemini:
            "Gemini CLI has its own MCP settings, extension manifests and tool rules. Check /mcp to confirm what loaded for this workspace."
        case .antigravity:
            "Check /permissions for the CLI rules and /mcp for loaded servers. A workspace can add servers under .agents. The desktop app has separate permission settings."
        case .grok:
            "Under Scope, include Claude and Cursor sources to check which servers Grok could inherit. Use grok inspect for their origins and /mcp in Grok for the active session. Grok Bot has separate approvals."
        case .kiro:
            "Check tool approvals inside Kiro CLI. A server entry can exist even when an agent has disabled individual tools."
        }
    }

    /// Provider pages are fixed links. Never create a URL from a report entry.
    var accessGuide: URL? {
        let address: String
        switch self {
        case .t3Code: address = "https://github.com/pingdotgg/t3code/blob/main/docs/user/tools.md"
        case .claudeDuet: address = "https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac"
        case .dot: address = "https://help.openai.com/en/articles/20001529-dots-privacy-security-and-safety-faqs"
        case .grokBot: address = "https://docs.grok.com/grok-bot/approvals-security-and-privacy"
        case .grok: address = "https://docs.grok.com/build/features/permissions"
        case .geminiApp: address = "https://support.google.com/gemini/answer/18766567"
        case .gemini: address = "https://geminicli.com/docs/tools/mcp-server/"
        case .antigravity, .antigravityApp: address = "https://antigravity.google/docs/permissions/"
        case .codex: address = "https://learn.chatgpt.com/docs/config-file/config-reference"
        case .claude: address = "https://code.claude.com/docs/en/permissions"
        case .kiro: address = "https://kiro.dev/docs/cli/"
        case .agentTooling: return nil
        }
        return URL(string: address)
    }

    var checks: [String] {
        switch self {
        case .claudeDuet:
            ["Connectors", "Other Claude apps", "Mac apps", "Folders", "Calendar", "Reminders", "Use this Mac from other devices"]
        case .dot: ["Shared plugins", "Connected computer", "Action approvals", "Screen", "Microphone", "Camera"]
        case .grokBot: ["Apps", "Cloud MCP servers", "Local execution", "Auto Review", "Hardware security keys"]
        case .geminiApp: ["Connected Apps", "Browser actions"]
        case .antigravityApp: ["Local tools", "Remote agents", "MCP and web"]
        default: []
        }
    }
}
