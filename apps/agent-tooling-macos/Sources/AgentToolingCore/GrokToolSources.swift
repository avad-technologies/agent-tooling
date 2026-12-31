import Foundation

extension ToolAccessReview {
    /// Grok's list command and its inspection command can disagree about
    /// compatibility imports. A file identifies a possible source only.
    /// Keep these out of deployment, the inventory and helper registration.
    func readGrokSources(policy: LocalToolConfiguration, into finding: inout Finding) {
        let direct = Set(finding.entries.filter { $0.kind == .server }.map(\.name))
        let blocked = policy.disabledGrokServers

        func add(_ file: [String: Any], scope: String) {
            guard let raw = file["mcpServers"] else { return }
            guard let definitions = raw as? [String: Any] else {
                finding.incomplete = true
                return
            }
            for key in definitions.keys.sorted() where !direct.contains(key) {
                guard finding.entries.count < BoundedFileAccess.maximumDirectoryEntries else {
                    finding.incomplete = true
                    return
                }
                guard let name = LocalToolConfiguration.identifier(key), let item = definitions[key] as? [String: Any],
                    LocalToolConfiguration.hasSingleDestination(item, keys: ["command", "url"])
                else {
                    finding.incomplete = true
                    continue
                }
                let server = LocalToolConfiguration.server(item, source: scope)
                finding.entries.append(
                    Entry(
                        .possibleServer, name, blocked.contains(name) ? "Off in Grok" : "Source only",
                        scope: scope, transport: server.transport))
            }
        }

        if !policy.excludedGrokSources.contains("claude"),
            let file = json(".claude.json", under: home, finding: &finding)
        {
            add(file, scope: "Claude · User")
            if let project, let projects = file["projects"] as? [String: Any],
                let selected = projects[project.path] as? [String: Any]
            {
                add(selected, scope: "Claude · Project")
            }
        }
        if !policy.excludedGrokSources.contains("cursor") {
            if let file = json(".cursor/mcp.json", under: home, finding: &finding) {
                add(file, scope: "Cursor · User")
            }
            if let project, let file = json(".cursor/mcp.json", under: project, finding: &finding) {
                add(file, scope: "Cursor · Project")
            }
        }
        if let project, let file = json(".mcp.json", under: project, finding: &finding) {
            add(file, scope: "Project .mcp.json")
        }
    }
}
