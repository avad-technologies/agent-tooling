import Foundation

extension ToolAccessReview {
    /// Project IDs can carry identifying information. Give projects stable,
    /// report-local numbers and never mistake an override for another global.
    func readT3(_ settings: [String: Any], into finding: inout Finding) {
        let global = "All projects"
        let eager = t3Names(settings["eagerMcpServers"], into: &finding)
        let base = t3Servers(settings["mcpServers"], scope: global, inherited: nil, eager: eager, into: &finding)
        for name in t3Names(settings["disabledSkills"], into: &finding).sorted() {
            addSkill(name, hidden: true, scope: global, into: &finding)
        }
        t3Projects(settings["projectSettingsOverrides"], base: base, eager: eager, into: &finding)

        // T3's agent-only switch is ignored for an exact name T3 defines
        // globally or in any project, even if that definition is off.
        let managed = Set(finding.entries.filter { $0.kind == .server }.map(\.name))
        let unmatched = finding.incomplete ? "Check in T3" : "Off in T3"
        for name in t3Names(settings["disabledAgentMcpServers"], into: &finding).sorted() {
            guard finding.entries.count < BoundedFileAccess.maximumDirectoryEntries else {
                finding.incomplete = true
                break
            }
            let state = managed.contains(name) ? "T3 takes priority" : unmatched
            finding.entries.append(Entry(.agentSwitch, name, state, scope: global))
        }
    }

    private func t3Names(_ raw: Any?, into finding: inout Finding) -> Set<String> {
        guard let raw else { return [] }
        guard let items = raw as? [Any] else {
            finding.incomplete = true
            return []
        }
        let bound = BoundedFileAccess.maximumDirectoryEntries
        if items.count > bound { finding.incomplete = true }
        var names = Set<String>()
        for item in items.prefix(bound) {
            guard let rawName = item as? String, let name = LocalToolConfiguration.identifier(rawName) else {
                finding.incomplete = true
                continue
            }
            names.insert(name)
        }
        return names
    }

    private func t3Projects(_ raw: Any?, base: [String: String], eager: Set<String>, into finding: inout Finding) {
        guard let raw else { return }
        guard let projects = raw as? [String: Any] else {
            finding.incomplete = true
            return
        }
        if projects.count > 512 { finding.incomplete = true }
        for (index, id) in projects.keys.sorted().prefix(512).enumerated() {
            guard let settings = projects[id] as? [String: Any] else {
                finding.incomplete = true
                continue
            }
            let scope = "Project \(index + 1)"
            _ = t3Servers(settings["mcpServers"], scope: scope, inherited: base, eager: eager, into: &finding)
            guard let raw = settings["disabledSkills"] else { continue }
            guard let rules = raw as? [String: Any] else {
                finding.incomplete = true
                continue
            }
            for (name, value) in rules {
                guard let hidden = LocalToolConfiguration.boolean(value) else {
                    finding.incomplete = true
                    continue
                }
                addSkill(name, hidden: hidden, scope: scope, into: &finding)
            }
        }
    }

    private func addSkill(_ raw: String, hidden: Bool, scope: String, into finding: inout Finding) {
        guard finding.entries.count < BoundedFileAccess.maximumDirectoryEntries, let name = LocalToolConfiguration.identifier(raw) else {
            finding.incomplete = true
            return
        }
        finding.entries.append(Entry(.skill, name, hidden ? "Hidden" : "Restored", scope: scope))
    }

    private func t3Servers(
        _ raw: Any?, scope: String, inherited: [String: String]?, eager: Set<String>, into finding: inout Finding
    ) -> [String: String] {
        guard let raw else { return [:] }
        guard let servers = raw as? [String: Any] else {
            finding.incomplete = true
            return [:]
        }
        var definitions: [String: String] = [:]
        for name in servers.keys.sorted() {
            guard finding.entries.count < BoundedFileAccess.maximumDirectoryEntries else {
                finding.incomplete = true
                break
            }
            guard name.wholeMatch(of: /[a-z][a-z0-9_-]{0,47}/) != nil, !["t3-code", "t3-code-direct"].contains(name),
                LocalToolConfiguration.identifier(name) != nil, let server = servers[name] as? [String: Any],
                server["enabled"] == nil || LocalToolConfiguration.boolean(server["enabled"]) != nil,
                server["eager"] == nil || LocalToolConfiguration.boolean(server["eager"]) != nil
            else {
                finding.incomplete = true
                continue
            }
            let enabled = LocalToolConfiguration.boolean(server["enabled"]) ?? true
            let state = enabled ? "On" : "Off"
            if let transport = t3Transport(server) {
                definitions[name] = transport
                let value = inherited?[name] == nil ? state : "\(state) · Replaced"
                // Only a project's own command can override the global startup preference.
                let local = inherited == nil ? nil : LocalToolConfiguration.boolean(server["eager"])
                let preference: Entry.Startup? = local.map { $0 ? .withSession : .onDemand } ?? (eager.contains(name) ? .withSession : nil)
                finding.entries.append(
                    Entry(.server, name, value, scope: scope, transport: transport, startup: transport == "stdio" ? preference : nil))
            } else if server.keys.allSatisfy({ $0 == "enabled" || $0 == "eager" }), let transport = inherited?[name] {
                let startup: Entry.Startup? = transport == "stdio" && eager.contains(name) ? .withSession : nil
                finding.entries.append(
                    Entry(.server, name, "\(state) · Override", scope: scope, transport: transport, startup: startup))
            } else {
                // A switch with no environment definition is not a server.
                finding.incomplete = true
            }
        }
        return definitions
    }

    /// The tools API accepts a flat command or URL. Persisted environment
    /// and project definitions wrap that destination in a tagged transport.
    private func t3Transport(_ server: [String: Any]) -> String? {
        let details: [String: Any]
        if let raw = server["transport"] {
            guard let nested = raw as? [String: Any], nested["type"] != nil,
                server["command"] == nil, server["url"] == nil
            else { return nil }
            details = nested
        } else {
            details = server
        }
        guard LocalToolConfiguration.hasSingleDestination(details, keys: ["command", "url"]) else { return nil }
        let isCommand = details["command"] != nil
        if let type = details["type"], type as? String != (isCommand ? "stdio" : "http") { return nil }
        return isCommand ? "stdio" : "streamable_http"
    }

    /// A saved desktop preference is evidence about this Mac. Its account's
    /// cloud computer, organization policy and OS grants remain separate.
    func readBot(_ raw: [String: Any], into finding: inout Finding) {
        var settings = raw
        if let value = raw["accountScopes"] {
            guard let scopes = value as? [String: Any] else {
                finding.incomplete = true
                return
            }
            if !scopes.isEmpty {
                guard let key = raw["activeAccountScope"] as? String, let active = scopes[key] as? [String: Any] else {
                    finding.incomplete = true
                    return
                }
                settings.merge(active) { _, current in current }
            }
        }
        if let mode = settings["localToolPermission"] {
            let labels = [
                "ask": "Ask every time",
                "always": "Always allow", "allow": "Always allow",
                "never": "Never allow", "deny": "Never allow",
            ]
            if let rawValue = mode as? String, let label = labels[rawValue] {
                finding.entries.append(Entry(.permission, "Local commands", label, scope: "This Mac"))
            } else {
                finding.incomplete = true
            }
        }
        var switches = [
            ("messagesEnabled", "Messages"), ("macMailSendEnabled", "Send with Mail"),
            ("egressTunnelEnabled", "Route traffic through this Mac"),
            ("webauthnProxyEnabled", "Hardware key forwarding"),
        ]
        if LocalToolConfiguration.boolean(settings["messagesEnabled"]) == true {
            switches += [("messagesReadEnabled", "Read messages"), ("messagesSendEnabled", "Send messages")]
        }
        for (key, label) in switches where settings[key] != nil {
            guard let on = LocalToolConfiguration.boolean(settings[key]) else {
                finding.incomplete = true
                continue
            }
            finding.entries.append(Entry(.permission, label, on ? "On" : "Off", scope: "This Mac"))
        }
        // Omit server IDs, accounts, commands, headers and tunnel details.
        if let cached = settings["mcpBoxServers"] as? [Any], !cached.isEmpty {
            finding.entries.append(Entry(.permission, "Saved MCP entries", String(cached.count), scope: "Local cache"))
        }
        if let disabled = settings["mcpDisabledToolsByServerId"] as? [String: [String]], !disabled.isEmpty {
            let count = disabled.values.reduce(0) { $0 + $1.count }
            finding.entries.append(Entry(.permission, "Disabled MCP tools", String(count), scope: "Local cache"))
        }
    }

    func readGoogleApp(_ raw: [String: Any], into finding: inout Finding) {
        guard let settings = raw["userSettings"] as? [String: Any] else { return }
        if let enabled = LocalToolConfiguration.boolean(settings["enableTerminalSandbox"]) {
            finding.entries.append(Entry(.permission, "Terminal sandbox", enabled ? "On" : "Off", scope: "App"))
        }
        let labels = [
            "AGENT_PERMISSION_PRESET_AUTO": "Auto", "AGENT_PERMISSION_PRESET_TURBO": "Turbo",
            "AGENT_PERMISSION_PRESET_REQUEST_REVIEW": "Request review",
        ]
        if let preset = settings["permissionPreset"] as? String {
            if let label = labels[preset] {
                finding.entries.append(Entry(.permission, "Permission preset", label, scope: "App"))
            } else {
                finding.incomplete = true
            }
        }
        if let policy = settings["nonWorkspaceFileAccessPolicy"] as? String,
            let value = [
                "AGENT_SETTING_POLICY_ASK": "Ask", "AGENT_SETTING_POLICY_DENY": "Deny", "AGENT_SETTING_POLICY_ALLOW": "Always allow",
            ][policy]
        {
            finding.entries.append(Entry(.permission, "Files outside workspace", value, scope: "App"))
        }
    }
}
