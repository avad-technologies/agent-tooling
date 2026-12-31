import Foundation

extension LocalToolConfiguration {
    /// Only explicit settings are shown. Profiles, managed layers, a client
    /// command line or the current conversation may change the result.
    mutating func readCodexPermission(path: [String], value: String) {
        guard let key = path.last else { return }
        let table = Array(path.dropLast())
        if table == ["features"], ["apps", "plugins"].contains(key) {
            recordSwitch(key == "apps" ? "Account apps" : "Plugins", value: value)
            return
        }
        if table.isEmpty || table == ["sandbox_workspace_write"], key == "network_access" {
            recordSwitch("Network in workspace sandbox", value: value)
            return
        }
        if table.isEmpty, key == "approvals_reviewer" {
            recordChoice("Approval reviewer", value: value, choices: ["user", "auto_review"])
            return
        }
        // An override on a plugin's bundled MCP server is a permission
        // preference. It does not itself register a second server.
        var parts = table
        var prefix = ""
        if parts.count >= 4, parts[0] == "plugins", parts[2] == "mcp_servers" {
            guard let plugin = Self.identifier(parts[1]) else {
                incomplete = true
                return
            }
            prefix = "Plugin \(plugin) · "
            parts.removeFirst(2)
        }
        guard parts.count == 2 || (parts.count == 4 && parts[2] == "tools"),
            ["apps", "mcp_servers"].contains(parts[0])
        else { return }
        guard let id = Self.identifier(parts[1]) else {
            incomplete = true
            return
        }
        let app = parts[0] == "apps"
        prefix += app ? (id == "_default" ? "All apps" : "App \(id)") : "MCP \(id)"
        if parts.count == 4 {
            // App tool names can contain one slash, such as files/create.
            let names = parts[3].split(separator: "/", omittingEmptySubsequences: false)
            guard names.count <= 2, names.allSatisfy({ $0 != "." && $0 != ".." && Self.identifier(String($0)) != nil }) else {
                incomplete = true
                return
            }
            prefix += " · \(parts[3])"
        }
        switch key {
        case "enabled" where app || table.count > 2:
            recordSwitch("\(prefix) · Enabled", value: value)
        case "destructive_enabled" where app:
            recordSwitch("\(prefix) · Destructive actions", value: value)
        case "open_world_enabled" where app:
            recordSwitch("\(prefix) · External actions", value: value)
        case "default_tools_enabled" where app:
            recordSwitch("\(prefix) · Tools by default", value: value)
        case "approvals_reviewer":
            recordChoice("\(prefix) · Reviewer", value: value, choices: ["user", "auto_review"])
        case "default_tools_approval_mode", "approval_mode":
            recordChoice("\(prefix) · Approval", value: value, choices: ["auto", "prompt", "writes", "approve"])
        case "enabled_tools", "disabled_tools":
            guard let names = Self.stringList(value) else {
                incomplete = true
                return
            }
            let label = key == "enabled_tools" ? "Enabled tools" : "Disabled tools"
            rules["\(prefix) · \(label)"] = String(names.count)
        default: break
        }
    }

    mutating func readClientSwitches(_ root: [String: Any], client: ClientKind) {
        if client == .claude {
            for (key, label) in [
                ("disableClaudeAiConnectors", "Account connectors"), ("syncClaudeAiSkills", "Account skill sync"),
                ("syncClaudeAiPlugins", "Account plugin sync"), ("enableAllProjectMcpServers", "Approve project servers"),
            ] where root[key] != nil {
                guard let flag = Self.boolean(root[key]) else {
                    incomplete = true
                    continue
                }
                let enabled = key == "disableClaudeAiConnectors" ? !flag : flag
                rules[label] = enabled ? "On" : "Off"
            }
            for (key, label) in [
                ("deniedMcpServers", "Denied MCP servers"), ("allowedMcpServers", "Allowed MCP servers"),
                ("enabledMcpjsonServers", "Approved project servers"), ("disabledMcpjsonServers", "Blocked project servers"),
            ] {
                if let entries = root[key] as? [Any] { rules[label] = String(entries.count) }
            }
        }
        if client == .antigravity, let sandbox = Self.boolean(root["enableTerminalSandbox"]) {
            rules["Terminal sandbox"] = sandbox ? "On" : "Off"
        }
        if client == .gemini, let tools = root["tools"] as? [String: Any] {
            if let sandbox = Self.boolean(tools["sandbox"]) { rules["Sandbox"] = sandbox ? "On" : "Off" }
        }
    }

    private mutating func recordSwitch(_ label: String, value: String) {
        guard value == "true" || value == "false" else {
            incomplete = true
            return
        }
        rules[label] = value == "true" ? "On" : "Off"
    }

    private mutating func recordChoice(_ label: String, value: String, choices: Set<String>) {
        guard let choice = Self.stringLiteral(value), choices.contains(choice) else {
            incomplete = true
            return
        }
        rules[label] = choice
    }
}
