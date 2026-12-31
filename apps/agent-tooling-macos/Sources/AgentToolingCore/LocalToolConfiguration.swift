import Foundation

/// Data shared by the client's inventory and a local access check. Discard
/// commands, URLs, headers, environment variables and permission patterns here.
/// No value in these files is expanded, resolved as a path or run.
struct LocalToolConfiguration {
    var plugins: [String: Bool] = [:]
    var servers: [String: ObservedMCPMetadata] = [:]
    /// Named entries whose settings could not be read. They still occupy the
    /// name, so an install must not treat it as free.
    var unreadableServers: Set<String> = []
    var rules: [String: String] = [:]
    var incomplete = false
    var allowedServers: Set<String>?
    var excludedServers: Set<String> = []

    private(set) var disabledServers: Set<String> = []
    // Grok matches exact names, even for servers inherited from other apps.
    private(set) var disabledGrokServers: Set<String> = []
    private(set) var excludedGrokSources: Set<String> = []
    private(set) var enablementUnavailable = false
    static let geminiEnablementFile = "mcp-server-enablement.json"

    private static func normalized(_ id: String) -> String { id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    func permits(_ serverID: String, extensionID: String? = nil) -> Bool {
        let name = Self.normalized(serverID)
        let id = extensionID.map { "ext:\(Self.normalized($0)):\(name)" } ?? name
        // The legacy settings lists also match unqualified extension names.
        // File switches, by contrast, target exactly one qualified ID.
        return !enablementUnavailable && !disabledGrokServers.contains(serverID) && !disabledServers.contains(id)
            && !excludedServers.contains(id) && !excludedServers.contains(name)
            && (allowedServers.map { $0.contains(id) || $0.contains(name) } ?? true)
    }

    static func read(_ text: String, file: URL, source: String, client: ClientKind) -> Self {
        if client == .gemini, file.lastPathComponent == geminiEnablementFile {
            return geminiSwitches(text)
        }
        return read(text, source: source, client: client, toml: file.pathExtension == "toml")
    }

    /// A missing file means all servers are on by default. Callers pass nil
    /// only for a file that is present but cannot be inspected safely.
    static func geminiSwitches(_ text: String?) -> Self {
        var result = Self()
        guard let text, let values = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            // Like Gemini itself, fail closed when the switch file is unreadable.
            result.enablementUnavailable = true
            result.incomplete = true
            return result
        }
        for (id, raw) in values {
            guard let entry = raw as? [String: Any], let enabled = boolean(entry["enabled"]) else {
                result.incomplete = true
                continue
            }
            if !enabled { result.disabledServers.insert(normalized(id)) }
        }
        if !result.disabledServers.isEmpty { result.rules["Disabled MCP servers"] = String(result.disabledServers.count) }
        return result
    }

    static func read(_ text: String, source: String, client: ClientKind, toml: Bool) -> Self {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Self() }
        if toml { return readTOML(text, source: source, client: client) }
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            return Self(incomplete: true)
        }
        return readJSON(root, source: source, client: client)
    }

    static func readJSON(_ root: [String: Any], source: String, client: ClientKind) -> Self {
        var result = Self()
        result.readClientSwitches(root, client: client)
        if let plugins = root["enabledPlugins"] as? [String: Any] {
            if plugins.count > BoundedFileAccess.maximumDirectoryEntries { result.incomplete = true }
            for (name, value) in plugins.prefix(BoundedFileAccess.maximumDirectoryEntries) {
                if client == .claude, ClaudeAccountSync.isSyncedPluginID(name) { continue }
                guard let id = identifier(name), let enabled = boolean(value) else {
                    result.incomplete = true
                    continue
                }
                result.plugins[id] = enabled
            }
        } else if root["enabledPlugins"] != nil {
            result.incomplete = true
        }
        let policy = client == .gemini ? root["mcp"] as? [String: Any] : nil
        let allowed = (policy?["allowed"] as? [String]).map { Set($0.map(normalized)) }
        let excluded = Set((policy?["excluded"] as? [String] ?? []).map(normalized))
        if (policy?["allowed"] != nil && allowed == nil) || (policy?["excluded"] != nil && !(policy?["excluded"] is [String])) {
            result.incomplete = true
        }
        result.allowedServers = allowed
        result.excludedServers = excluded
        if let allowed { result.rules["MCP allowlist"] = "\(allowed.count) servers" }
        if !excluded.isEmpty { result.rules["MCP exclusions"] = "\(excluded.count) servers" }
        if let permissions = root["permissions"] as? [String: Any] {
            for (key, label) in [("allow", "Allow"), ("ask", "Ask"), ("deny", "Deny")] {
                if let values = permissions[key] as? [String] { result.rules["\(label) rules"] = String(values.count) }
            }
            result.record(
                "Default mode", permissions["defaultMode"], in: ["default", "acceptEdits", "bypassPermissions", "plan", "auto", "dontAsk"])
        }
        if let tools = root["tools"] as? [String: Any] {
            for (key, label) in [("allowed", "Allowed tools"), ("exclude", "Excluded tools"), ("core", "Core tools")] {
                if let values = tools[key] as? [String] { result.rules[label] = String(values.count) }
            }
        }
        // A project's entry in Claude's history must not replace a user
        // registration or be counted as a server shared with every project.
        for key in ["mcpServers", "mcp_servers"] where root[key] != nil {
            guard let entries = root[key] as? [String: Any] else {
                result.incomplete = true
                continue
            }
            if entries.count > BoundedFileAccess.maximumDirectoryEntries { result.incomplete = true }
            for (name, raw) in entries.prefix(BoundedFileAccess.maximumDirectoryEntries) {
                guard let id = identifier(name) else {
                    result.incomplete = true
                    continue
                }
                guard let entry = raw as? [String: Any] else {
                    result.unreadableServers.insert(id)
                    result.incomplete = true
                    continue
                }
                guard hasSingleDestination(entry), entry["enabled"] == nil || boolean(entry["enabled"]) != nil,
                    entry["disabled"] == nil || boolean(entry["disabled"]) != nil
                else {
                    result.unreadableServers.insert(id)
                    result.incomplete = true
                    continue
                }
                var record = server(entry, source: source)
                if !result.permits(id) { record.enabled = false }
                if client == .gemini, entry["url"] is String, entry["httpUrl"] == nil, entry["type"] == nil { record.transport = "sse" }
                result.servers[id] = record
                if boolean(entry["trust"]) == true { result.rules["\(id) · Tool approval"] = "Trusted" }
                for (key, label) in [
                    ("includeTools", "Included tools"), ("excludeTools", "Excluded tools"),
                    ("disabledTools", "Disabled tools"), ("autoApprove", "Auto-approved tools"),
                ] {
                    if let values = entry[key] as? [String] { result.rules["\(id) · \(label)"] = String(values.count) }
                }
            }
        }
        return result
    }

    static func hasSingleDestination(_ entry: [String: Any], keys: [String] = ["command", "serverUrl", "httpUrl", "url"]) -> Bool {
        let values = keys.compactMap { entry[$0] }
        guard values.count == 1, let text = values.first as? String else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func server(_ entry: [String: Any], source: String) -> ObservedMCPMetadata {
        let type = (entry["type"] as? String)?.lowercased()
        let remote = ["serverUrl", "httpUrl", "url"].contains { entry[$0] is String }
        let transport: String
        switch type {
        case "http", "streamable_http", "streamable-http", "sse", "stdio": transport = type ?? "stdio"
        default: transport = remote ? "streamable_http" : "stdio"
        }
        return ObservedMCPMetadata(
            transport: transport, authentication: "Not inferred", source: source,
            enabled: boolean(entry["enabled"]) != false && boolean(entry["disabled"]) != true)
    }

    private static func readTOML(_ text: String, source: String, client: ClientKind) -> Self {
        var result = Self()
        var table: [String] = []
        var disabledPlugins = Set<String>()
        var disabledServers = Set<String>()
        var defined = Set<String>()
        var malformed = Set<String>()
        for line in TOMLTableScanner.statements(text) where !line.isEmpty {
            if line.hasPrefix("[") {
                if client == .grok, line.hasPrefix("[["), line.hasSuffix("]]"),
                    TOMLTableScanner.headerPath(String(line.dropFirst().dropLast())) == ["permission", "rules"]
                {
                    table = ["permission", "rules"]
                    continue
                }
                guard let path = TOMLTableScanner.headerPath(line) else {
                    table = ["unknown"]
                    if !TOMLTableScanner.isArrayTableHeader(line) { result.incomplete = true }
                    continue
                }
                table = path
                guard path.count == 2, ["mcp", "mcp_servers", "plugins"].contains(path[0]) else { continue }
                guard let name = identifier(path[1]) else {
                    result.incomplete = true
                    continue
                }
                if path[0] == "plugins" { result.plugins[name] = true }
                if ["mcp", "mcp_servers"].contains(path[0]) {
                    result.servers[name] = server([:], source: source)
                }
                continue
            }
            guard let equals = line.firstIndex(of: "="),
                let key = TOMLTableScanner.dottedKey(String(line[..<equals])), !key.isEmpty
            else {
                if !line.contains("=") { result.incomplete = true }
                continue
            }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if client == .codex { result.readCodexPermission(path: table + key, value: value) }
            guard key.count == 1 else {
                if ["mcp_servers", "plugins"].contains((table + key)[0]) { result.incomplete = true }
                continue
            }
            if client == .grok, table.isEmpty, key[0] == "disabled_mcp_servers" {
                guard let ids = stringList(value) else {
                    result.incomplete = true
                    continue
                }
                for id in ids {
                    guard let name = identifier(id) else {
                        result.incomplete = true
                        continue
                    }
                    result.disabledGrokServers.insert(name)
                }
            } else if client == .grok, table == ["permission"], key[0] == "rules" {
                result.recordGrokRules(value)
            } else if client == .grok, table == ["permission", "rules"], key[0] == "action" {
                result.countGrokAction(value)
            } else if client == .grok, table == ["compat", "claude"] || table == ["compat", "cursor"],
                key[0] == "mcps"
            {
                if value != "true" { result.excludedGrokSources.insert(table[1]) }
                guard ["true", "false"].contains(value) else {
                    result.incomplete = true
                    continue
                }
                result.rules["Read \(table[1].capitalized) MCP servers"] = value == "true" ? "On" : "Off"
            } else if table.count == 2, let id = identifier(table[1]) {
                if table[0] == "plugins", key[0] == "enabled", value == "false" { disabledPlugins.insert(id) }
                if ["mcp_servers", "mcp"].contains(table[0]) {
                    switch key[0] {
                    case "url", "command":
                        guard let target = stringLiteral(value), !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            defined.insert(id).inserted
                        else {
                            malformed.insert(id)
                            continue
                        }
                        if key[0] == "url" { result.servers[id]?.transport = "streamable_http" }
                    case "enabled":
                        if value == "false" { disabledServers.insert(id) } else if value != "true" { malformed.insert(id) }
                    case "enabled_tools", "disabled_tools", "auto_approve":
                        if client == .codex, key[0] != "auto_approve" { break }
                        if let list = stringList(value) {
                            let label =
                                key[0] == "enabled_tools"
                                ? "Enabled tools" : key[0] == "disabled_tools" ? "Disabled tools" : "Auto-approved tools"
                            result.rules["\(id) · \(label)"] = String(list.count)
                        }
                    default: break
                    }
                }
            } else if table == ["plugins"], client == .grok, ["enabled", "disabled"].contains(key[0]) {
                guard let list = stringList(value) else {
                    result.incomplete = true
                    continue
                }
                for id in list.compactMap(identifier) {
                    if key[0] == "disabled" { disabledPlugins.insert(id) } else { result.plugins[id] = true }
                }
            } else if client == .grok, table == ["ui"], key[0] == "permission_mode" {
                let simple = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                result.record("Permission mode", simple, in: ["default", "ask", "auto", "always-approve"])
            } else if client == .grok, table == ["permission"], ["allow", "ask", "deny"].contains(key[0]) {
                if let list = stringList(value) {
                    result.countGrokAction("\"\(key[0])\"", by: list.count)
                } else {
                    result.incomplete = true
                }
            } else if table.isEmpty {
                let simple = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                switch key[0] {
                case "approval_policy": result.record("Approval policy", simple, in: ["untrusted", "on-failure", "on-request", "never"])
                case "sandbox_mode": result.record("Sandbox", simple, in: ["read-only", "workspace-write", "danger-full-access"])
                default: break
                }
            }
        }
        for id in Set(result.servers.keys).subtracting(defined).union(malformed) {
            result.servers[id] = nil
            result.unreadableServers.insert(id)
            result.incomplete = true
        }
        for name in disabledPlugins { result.plugins[name] = false }
        for name in disabledServers.union(result.disabledGrokServers) { result.servers[name]?.enabled = false }
        for name in result.disabledGrokServers where result.servers[name] == nil {
            // A saved switch isn't evidence of a current registration.
            result.rules["\(name) · MCP switch"] = "Off"
        }
        return result
    }

    /// Read only the action field. A tool pattern can itself contain
    /// commas, braces or text that looks like another permission rule.
    private mutating func recordGrokRules(_ value: String) {
        guard let rows = TOMLTableScanner.elements(value) else {
            incomplete = true
            return
        }
        for row in rows {
            guard let fields = TOMLTableScanner.elements(row, inlineTable: true) else {
                incomplete = true
                continue
            }
            let actions = fields.compactMap { field -> String? in
                guard let equals = field.firstIndex(of: "="), TOMLTableScanner.dottedKey(String(field[..<equals])) == ["action"] else {
                    return nil
                }
                return field[field.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard actions.count == 1, let action = actions.first else {
                incomplete = true
                continue
            }
            countGrokAction(action)
        }
    }

    private mutating func countGrokAction(_ value: String, by count: Int = 1) {
        guard let action = Self.stringLiteral(value), ["allow", "ask", "deny"].contains(action) else {
            incomplete = true
            return
        }
        let label = "\(action.capitalized) rules"
        rules[label] = String((rules[label].flatMap(Int.init) ?? 0) + count)
    }

    static func stringList(_ value: String) -> [String]? {
        guard let elements = TOMLTableScanner.elements(value) else { return nil }
        let strings = elements.compactMap(stringLiteral)
        return strings.count == elements.count ? strings : nil
    }

    static func stringLiteral(_ value: String) -> String? {
        if value.count >= 2, value.first == "'", value.last == "'", !value.dropFirst().dropLast().contains("'") {
            return String(value.dropFirst().dropLast())
        }
        return try? JSONDecoder().decode(String.self, from: Data(value.utf8))
    }

    private mutating func record(_ label: String, _ raw: Any?, in allowed: Set<String>) {
        guard let value = raw as? String, allowed.contains(value) else { return }
        rules[label] = value
    }

    static func boolean(_ raw: Any?) -> Bool? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func identifier(_ raw: String) -> String? {
        guard raw.utf8.count <= 256, !raw.isEmpty, !raw.hasPrefix("-"),
            raw.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "._-@:".unicodeScalars.contains($0) }),
            SensitiveValueRedactor.redact(raw) == raw
        else { return nil }
        return raw
    }
}
