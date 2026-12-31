import Foundation

/// Only command-line clients are deployment targets. A companion may share a
/// provider or a settings file without accepting the same commands or grants.
public enum ToolAccessApp: String, CaseIterable, Encodable, Sendable, Identifiable {
    case t3Code = "T3 Code"
    case agentTooling = "Agent Tooling"
    case claudeDuet = "Claude Duet"
    case grokBot = "Grok Bot"
    case dot = "Dot"
    case geminiApp = "Gemini"
    case antigravityApp = "Antigravity"
    case claude = "Claude Code"
    case codex = "Codex"
    case gemini = "Gemini CLI"
    case antigravity = "Antigravity CLI"
    case grok = "Grok Build"
    case kiro = "Kiro CLI"

    public var id: String { rawValue }
    public var client: ClientKind? { ClientKind(rawValue: rawValue) }

    public var account: AccountProvider? {
        switch self {
        case .claudeDuet, .claude: .claude
        case .dot, .codex: .chatGPT
        default: nil
        }
    }

    var applicationNames: [String] {
        switch self {
        case .t3Code: ["T3 Code", "T3 Code (Beta)", "T3 Code (Nightly)"]
        case .dot: ["ChatGPT"]
        case .claudeDuet, .grokBot, .geminiApp, .antigravityApp: [rawValue]
        default: []
        }
    }
}

/// An on-demand, local report. Deliberately not part of a workspace document,
/// a diagnostics bundle or an MCP response. Only displayable identifiers and
/// fixed phrases, modes and counts leave the readers below.
public struct ToolAccessReport: Encodable, Sendable {
    public enum Presence: String, Encodable, Sendable {
        case bundled = "Bundled helper"
        case command = "Command found"
        case application = "App found"
        case host = "ChatGPT found"
        case dotComponent = "Bundled with ChatGPT"
        case configuration = "Settings only"
        case unconfirmed = "Check in app"
        case missing = "Not found"
    }

    public struct Entry: Encodable, Hashable, Sendable {
        public enum Kind: String, Encodable, Sendable {
            case server = "MCP"
            case possibleServer = "MCP source"
            case agentSwitch = "Agent MCP"
            case plugin = "Plugin"
            case skill = "Skill"
            case permission = "Permission"
            case lookup = "Read only"
            case request = "Needs review"
        }

        public enum Startup: String, Encodable, Sendable {
            case withSession = "With session"
            case onDemand = "On demand"
        }

        public let kind: Kind
        public let name: String
        public let value: String
        public let scope: String
        public let transport: String?
        public let extensionID: String?
        public let startup: Startup?

        init(
            _ kind: Kind, _ name: String, _ value: String, scope: String, transport: String? = nil,
            extensionID: String? = nil, startup: Startup? = nil
        ) {
            self.kind = kind
            self.name = name
            self.value = value
            self.scope = scope
            self.transport = transport
            self.extensionID = extensionID
            self.startup = startup
        }

        public var warrantsReview: Bool {
            guard kind == .permission else { return false }
            if value == "On",
                ["Approve project servers", "Read messages", "Send messages", "Send with Mail", "Route traffic through this Mac"].contains(
                    name)
            {
                return true
            }
            if ["Sandbox", "Terminal sandbox"].contains(name), value == "Off" { return true }
            if name.hasSuffix("Auto-approved tools"), (Int(value) ?? 0) > 0 { return true }
            return [
                "Always allow", "always-approve", "always-proceed", "Trusted", "Turbo", "bypassPermissions", "danger-full-access", "never",
                "approve",
            ].contains(value)
        }
    }

    public struct Finding: Encodable, Sendable {
        public let app: ToolAccessApp
        public internal(set) var presence: Presence
        public internal(set) var entries: [Entry] = []
        public internal(set) var privacyDeclarations: [PrivacyDeclaration] = []
        public internal(set) var filesRead = 0
        public internal(set) var incomplete = false

        mutating func add(_ configuration: LocalToolConfiguration, scope: String, extensionID: String? = nil) {
            if configuration.incomplete { incomplete = true }
            for (name, record) in configuration.servers {
                entries.append(
                    Entry(.server, name, record.enabled ? "On" : "Off", scope: scope, transport: record.transport, extensionID: extensionID)
                )
            }
            for (name, enabled) in configuration.plugins {
                entries.append(Entry(.plugin, name, enabled ? "On" : "Off", scope: scope))
            }
            for (name, value) in configuration.rules {
                entries.append(Entry(.permission, name, value, scope: scope))
            }
        }

        mutating func finish() {
            if filesRead > 0 && (presence == .missing || presence == .unconfirmed) { presence = .configuration }
            entries.sort { ($0.scope, $0.kind.rawValue, $0.name, $0.value) < ($1.scope, $1.kind.rawValue, $1.name, $1.value) }
        }
    }

    public let schemaVersion = 1
    public let checkedAt: Date
    public let includesProject: Bool
    public let includesGrokSources: Bool
    public let findings: [Finding]

    public subscript(_ app: ToolAccessApp) -> Finding? { findings.first { $0.app == app } }

    /// Same-name comparisons help locate duplicates, without comparing secret
    /// URLs or implying that a gateway and a native server are equivalent.
    public struct ServerSource: Identifiable, Sendable {
        public let app: ToolAccessApp
        public let state: String
        public var id: ToolAccessApp { app }
    }

    public var clientServers: [String: [ServerSource]] {
        var sources: [String: [ServerSource]] = [:]
        for finding in findings where finding.app.client != nil {
            let servers = finding.entries.filter { $0.kind == .server || $0.kind == .possibleServer }
            for (name, entries) in Dictionary(grouping: servers, by: \.name) {
                let states = Set(entries.map(\.value))
                let state = states.count == 1 ? entries[0].value : "Mixed"
                sources[name, default: []].append(ServerSource(app: finding.app, state: state))
            }
        }
        return sources
    }
}

public struct ToolAccessReview: Sendable {
    typealias Finding = ToolAccessReport.Finding
    typealias Entry = ToolAccessReport.Entry

    let home: URL
    let t3Home: URL
    let project: URL?
    let applications: [URL]
    private let clients: Set<ClientKind>
    private let includeGrokSources: Bool

    public init(
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        t3Home: URL? = nil,
        project: URL? = nil,
        clients: Set<ClientKind> = Set(ClientKind.allCases),
        includeGrokSources: Bool = false
    ) {
        home = homeURL.standardizedFileURL
        self.t3Home = t3Home?.standardizedFileURL ?? Self.defaultT3Home(homeURL: homeURL)
        self.project = project.flatMap {
            ProjectDiscovery.isEligibleProjectRoot($0, homeURL: homeURL) ? $0.standardizedFileURL : nil
        }
        self.clients = clients
        self.includeGrokSources = includeGrokSources && clients.contains(.grok)
        let local = home.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        applications = [home.appending(path: "Applications")] + (local ? [URL(filePath: "/Applications")] : [])
    }

    public static func defaultT3Home(homeURL: URL) -> URL {
        if homeURL.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path,
            let path = ProcessInfo.processInfo.environment["T3CODE_HOME"], path.hasPrefix("/"), path != "/"
        {
            return URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
        }
        return homeURL.appending(path: ".t3", directoryHint: .isDirectory)
    }

    /// File inspection only. Do not launch an app or an MCP server, evaluate
    /// a command, read a credential store or ask macOS for a privacy grant.
    public func inspect() -> ToolAccessReport {
        var findings: [Finding] = []
        for app in ToolAccessApp.allCases {
            if let client = app.client, !clients.contains(client) { continue }
            var finding = initialFinding(app)
            switch app {
            case .agentTooling:
                for tool in AgentToolingConnection.lookUpTools {
                    finding.entries.append(Entry(.lookup, tool.name, tool.words, scope: "Helper"))
                }
                for tool in AgentToolingConnection.askTools {
                    finding.entries.append(Entry(.request, tool.name, tool.words, scope: "Helper"))
                }
            case .t3Code:
                if let json = json("userdata/settings.json", under: t3Home, finding: &finding) {
                    readT3(json, into: &finding)
                }
            case .grokBot:
                if let json = json(".grokbot/settings.json", under: home, finding: &finding) {
                    readBot(json, into: &finding)
                }
            case .antigravityApp:
                if let json = json(".gemini/config/config.json", under: home, finding: &finding) {
                    readGoogleApp(json, into: &finding)
                }
            case .claudeDuet, .dot, .geminiApp: break
            default:
                if let client = app.client { read(client, into: &finding) }
            }
            finding.finish()
            findings.append(finding)
        }
        return ToolAccessReport(
            checkedAt: Date(), includesProject: project != nil, includesGrokSources: includeGrokSources, findings: findings)
    }

    func inspectClient(_ app: ToolAccessApp) -> Finding {
        var finding = initialFinding(app)
        if let client = app.client { read(client, into: &finding) }
        finding.finish()
        return finding
    }

    private func read(_ client: ClientKind, into finding: inout Finding) {
        let locations = ClientReadLocations.declared(for: client, homeURL: home)
        var files = locations.configurationFiles
        if client == .antigravity { files.append(home.appending(path: ".gemini/antigravity-cli/settings.json")) }
        let switches = files.first { $0.lastPathComponent == LocalToolConfiguration.geminiEnablementFile }.flatMap {
            file -> LocalToolConfiguration? in
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return .geminiSwitches(contents(file, under: home, finding: &finding))
        }
        if let switches { finding.add(switches, scope: "User") }
        var policies = [switches].compactMap { $0 }
        for file in files where file.lastPathComponent != LocalToolConfiguration.geminiEnablementFile {
            if let config = readConfiguration(file, under: home, client: client, scope: "User", switches: switches, finding: &finding) {
                policies.append(config)
            }
        }
        if client == .gemini, let root = locations.pluginRoots.first {
            let inventory = GeminiExtensionInventory(root: root, home: home, project: project, policies: policies)
            finding.filesRead += inventory.filesRead
            if inventory.incomplete { finding.incomplete = true }
            let scope = project == nil ? "Extension" : "Extension in project"
            for item in inventory.packages {
                finding.entries.append(Entry(.plugin, item.name, item.enabled ? "On" : "Off", scope: scope))
                finding.add(item.configuration, scope: "\(scope) · \(item.name)", extensionID: item.name)
            }
        }
        if let project {
            for descriptor in ProjectFileDescriptor.manifest
            where descriptor.client == client && (descriptor.role == .settings || descriptor.role == .mcpDefinitions) {
                readConfiguration(
                    project.appending(path: descriptor.relativePath), under: project, client: client,
                    scope: descriptor.sharing == .machineLocal ? "Project · Local" : "Project", switches: switches, finding: &finding)
            }
        }
        if client == .grok, includeGrokSources, finding.presence == .command || finding.filesRead > 0 {
            readGrokSources(policy: policies.first ?? LocalToolConfiguration(), into: &finding)
        }
    }

    @discardableResult
    private func readConfiguration(
        _ file: URL, under root: URL, client: ClientKind, scope: String, switches: LocalToolConfiguration?, finding: inout Finding
    ) -> LocalToolConfiguration? {
        guard let text = contents(file, under: root, finding: &finding) else { return nil }
        var config = LocalToolConfiguration.read(text, file: file, source: scope, client: client)
        for name in config.servers.keys where switches?.permits(name) == false { config.servers[name]?.enabled = false }
        if client == .claude, let project, file.lastPathComponent == ".claude.json",
            let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let projects = json["projects"] as? [String: Any],
            let local = projects[project.path] as? [String: Any]
        {
            // Never inventory the other projects in Claude's user history.
            let selected = LocalToolConfiguration.readJSON(local, source: "Project · Local", client: .claude)
            finding.add(selected, scope: "Project · Local")
        }
        if scope != "User" && client == .grok {
            for key in ["Permission mode", "Read Claude MCP servers", "Read Cursor MCP servers"] { config.rules.removeValue(forKey: key) }
        }
        finding.add(config, scope: scope)
        return config
    }

    func json(_ path: String, under root: URL, finding: inout Finding) -> [String: Any]? {
        guard let text = contents(root.appending(path: path), under: root, finding: &finding) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            finding.incomplete = true
            return nil
        }
        return json
    }

    private func contents(_ file: URL, under root: URL, finding: inout Finding) -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard PathContainment.containsResolved(file, in: root),
            let text = try? BoundedFileAccess.readUTF8(
                at: file, maximumBytes: BoundedFileAccess.maximumConfigurationBytes, allowSymbolicLink: false)
        else {
            finding.incomplete = true
            return nil
        }
        finding.filesRead += 1
        return text
    }
}
