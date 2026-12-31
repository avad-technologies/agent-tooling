import AgentToolingTestSupport
import Foundation
import Testing

@testable import AgentToolingCore

@Suite("Google and Grok clients")
struct AdditionalClientTests {
    @Test func toolAndScopeAreBoundToReviewedArguments() throws {
        let home = try FixtureHome("added-clients")
        defer { home.remove() }
        let policy = OperationCommandPolicy(libraryURL: home.url, gitBackupRoot: home.url, homeURL: home.url)
        let server = ValidatedMCPDestination(endpoint: "tool --trust --flag", command: ["tool", "--trust", "--flag"])
        let remote = ValidatedMCPDestination(endpoint: "https://example.invalid/mcp", command: [])
        let cases: [(ClientKind, [String])] = [
            (.gemini, ["mcp", "add", "--scope", "user", "--transport", "stdio", "docs", "tool", "--", "--trust", "--flag"]),
            (.grok, ["mcp", "add", "--scope", "user", "--transport", "stdio", "docs", "--", "tool", "--trust", "--flag"]),
            (.antigravity, ["mcp", "add", "--type", "stdio", "docs", "--", "tool", "--trust", "--flag"]),
        ]
        for (client, expected) in cases {
            let tool = MCPClientCommand.executable(for: client)
            let args = MCPClientCommand.addArguments(serverID: "docs", transport: .stdio, destination: server, client: client, scope: .user)
            #expect(args == expected)
            try policy.validate(executable: tool, arguments: args)
            try policy.validate(
                executable: tool,
                arguments: AgentToolingConnection.previewArguments(
                    client: client, helperPath: "/Applications/Example Tool.app/Contents/Helpers/service"))
            for scope in [ToolingScope.user, .project] where MCPClientCommand.supportsScope(scope, client: client) {
                let add = MCPClientCommand.addArguments(
                    serverID: "docs", transport: .http, destination: remote, client: client, scope: scope)
                try policy.validate(executable: tool, arguments: add)
                try policy.validate(
                    executable: tool, arguments: MCPClientCommand.removeArguments(serverID: "docs", client: client, scope: scope))
                #expect(throws: OperationEngineError.self) { try policy.validate(executable: tool, arguments: add + ["--trust"]) }
            }
            if let read = ConnectionHealthListing.arguments(for: client) { try policy.validate(executable: tool, arguments: read) }
            #expect(throws: OperationEngineError.self) { try policy.validate(executable: tool, arguments: ["mcp", "doctor", "docs"]) }
            #expect(throws: OperationEngineError.self) { try policy.validate(executable: tool, arguments: ["mcp", "remove", "--all"]) }
        }
        #expect(!MCPClientCommand.supportsScope(.project, client: .antigravity))
        #expect(!MCPClientCommand.supportsScope(.localProject, client: .grok))
        #expect(throws: OperationEngineError.self) { try policy.validate(executable: "gemini", arguments: cases[1].1) }
        #expect(throws: OperationEngineError.self) { try policy.validate(executable: "grok", arguments: cases[0].1) }
        #expect(throws: OperationEngineError.self) {
            try policy.validate(executable: "gemini", arguments: Array(cases[0].1.prefix(8)) + ["--trust"])
        }
    }

    @Test func sharedSkillsAloneDoNotInstallThreeClientsAndTheFixtureCannotRunHostTools() async throws {
        let home = try FixtureHome("shared-folders")
        defer { home.remove() }
        try home.plantSkill(".agents/skills/shared", name: "shared", description: "Shared example")
        let runner = ProcessCommandRunner(homeURL: home.url)
        for target in [ClientKind.gemini, .antigravity, .codex] {
            let result = await ClientAdapterRegistry.bundledAdapter(for: target).scan(homeURL: home.url, runner: runner)
            #expect(!result.installed && !result.commandAvailable)
            #expect(result.discoveredSkills.isEmpty)
        }
        try home.installTool(.grok, in: ".grok/bin", script: "#!/bin/sh\nprintf 'fixture'\n")
        let output = try await runner.run(executable: "grok", arguments: ["--version"])
        #expect(output.status == 0 && output.standardOutput == "fixture")
    }

    @Test func settingsAndNativePluginListingsKeepTheirProvenance() async throws {
        let home = try FixtureHome("added-native")
        defer { home.remove() }
        let plugin = ".grok/installed-plugins/sampler"
        try home.plantSkill("\(plugin)/skills/look", name: "look", description: "Search docs")
        try home.plant(
            ".grok/config.toml",
            """
            [plugins]
            enabled = ['other',]
            disabled = [
              "sampler", # rules can contain commas
            ]
            [mcp_servers.docs]
            command = "private-probe"
            enabled = false
            """)
        try home.plant(
            ".gemini/config/mcp_config.json", #"{"mcpServers":{"maps":{"serverUrl":"https://example.invalid","disabled":true}}}"#)
        let runner = ScriptedCommandRunner(byTool: [
            "grok": [
                ["--version"]: .standardOutput("grok 2.0.25 (public 1.0.116) [unified]"),
                ["plugin", "list", "--json"]: .standardOutput(
                    #"[{"name":"sampler","version":"2.0.1","status":"installed","path":"\#(home.appending(plugin).path)"}]"#),
                ["mcp", "list", "--json"]: .standardOutput(
                    #"[{"name":"docs","scope":"user","enabled":true},{"name":"otherProject","scope":"project","enabled":true},{"name":"extra","scope":"user","url":"private-probe"}]"#
                ),
            ],
            "agy": [
                ["--version"]: .standardOutput("1.5.27"),
                ["plugin", "list", "--json"]: .standardOutput(#"[{"name":"sample","enabled":false,"version":"1.2.3"}]"#),
            ],
        ])
        let grok = await GrokBuildAdapter().scan(homeURL: home.url, runner: runner)
        let agy = await AntigravityCLIAdapter().scan(homeURL: home.url, runner: runner)
        #expect(grok.pluginMetadata["sampler"]?.enabled == false)
        #expect(grok.pluginMetadata["other"]?.enabled == true)
        #expect(grok.pluginMetadata["sampler"]?.skillIDs == ["sampler:look"])
        #expect(grok.mcpMetadata["docs"]?.enabled == false)
        #expect(grok.mcpMetadata["extra"]?.transport == "streamable_http")
        #expect(grok.mcpMetadata["otherProject"] == nil)
        #expect(agy.pluginMetadata["sample"]?.enabled == false)
        #expect(agy.mcpMetadata["maps"]?.enabled == false)
        #expect(agy.mcpMetadata["maps"]?.transport == "streamable_http")
        #expect(!String(decoding: try JSONEncoder().encode([grok, agy]), as: UTF8.self).contains("private-probe"))
    }

    @Test func grokSwitchesAlsoApplyToInheritedServersWithoutCreatingRegistrations() async throws {
        let home = try FixtureHome("grok-disabled")
        defer { home.remove() }
        try home.plant(
            ".grok/config.toml",
            """
            disabled_mcp_servers = [
              "docs", 'maps', 'UPPER', 'unused',
            ]
            [mcp_servers.docs]
            command = "private-probe"
            enabled = true
            """)
        let list = #"""
            [
              {"name":"maps","enabled":false,"scope":"user","source":"~/.cursor/mcp.json","url":"private-probe"},
              {"name":"upper","enabled":true,"scope":"user","source":"private-probe","command":"private-probe"}
            ]
            """#
        let runner = ScriptedCommandRunner(byTool: ["grok": [["mcp", "list", "--json"]: .standardOutput(list)]])
        let scan = await GrokBuildAdapter().scan(homeURL: home.url, runner: runner)
        #expect(scan.mcpMetadata["maps"]?.source == "Inherited from Cursor")
        #expect(scan.mcpMetadata["maps"]?.enabled == false)
        #expect(scan.mcpMetadata["docs"]?.enabled == false)
        #expect(scan.mcpMetadata["upper"]?.enabled == true)
        #expect(scan.userScopeMCPRegistration(ofServer: "docs")?.isEnabled == false)
        #expect(scan.userScopeMCPRegistration(ofServer: "maps") == nil)
        #expect(scan.mcpMetadata["unused"] == nil)
        let entries = try #require(ConnectionHealthReport.configuredEntries(client: .grok, text: list))
        #expect(entries.allSatisfy { $0.source == .unknown })
        #expect(!String(decoding: try JSONEncoder().encode(scan), as: UTF8.self).contains("private-probe"))
        let report = ToolAccessReview(homeURL: home.url, clients: [.grok]).inspect()
        #expect(report.clientServers["maps"] == nil)
        #expect(report[.grok]?.entries.contains { $0.name == "maps · MCP switch" && $0.value == "Off" } == true)
    }

    /// An entry this app cannot read is still the person's registration. The
    /// planner must see it, or an install would replace it as if it were new
    /// (Kiro's add command overwrites by name).
    @Test func anEntryThatCannotBeReadStillHoldsItsName() async throws {
        let home = try FixtureHome("unreadable-registrations")
        defer { home.remove() }
        try home.plant(
            ".kiro/settings/mcp.json",
            #"""
            {"mcpServers":{
                "empty-url":{"command":"serve","url":"","env":{"PRIVATE":"private-probe"}},
                "null-url":{"command":"serve","url":null},
                "text-switch":{"command":"serve","disabled":"false"},
                "no-destination":{},
                "not-an-object":"serve"}}
            """#)
        try home.plant(
            ".gemini/settings.json",
            #"{"mcpServers":{"two-addresses":{"url":"https://example.invalid/a","httpUrl":"https://example.invalid/b"}}}"#)
        try home.plant(
            ".grok/config.toml",
            """
            mcp_servers.dotted.command = "serve"

            [mcp_servers]
            inline = { command = "serve" }
            startup_timeout = 3

            [mcp_servers.text-switch]
            command = "serve"
            enabled = "yes"
            """)
        let runner = ScriptedCommandRunner(standardOutput: [["--version"]: "1.0.0"])
        let kiro = await KiroCLIAdapter().scan(homeURL: home.url, runner: runner)
        let gemini = await GeminiCLIAdapter().scan(homeURL: home.url, runner: runner)
        let grok = await GrokBuildAdapter().scan(homeURL: home.url, runner: runner)

        let kiroNames: Set = ["empty-url", "null-url", "text-switch", "no-destination", "not-an-object"]
        #expect(Set(kiro.userScopeMCPRegistrations().keys) == kiroNames)
        #expect(kiroNames.allSatisfy { kiro.mcpMetadata[$0]?.enabled == false })
        #expect(gemini.userScopeMCPRegistration(ofServer: "two-addresses") != nil)
        #expect(Set(grok.userScopeMCPRegistrations().keys) == ["dotted", "inline", "text-switch"])
        #expect(grok.userScopeMCPRegistration(ofServer: "inline") == .init(command: nil, arguments: nil))
        #expect(!String(decoding: try JSONEncoder().encode([kiro, gemini, grok]), as: UTF8.self).contains("private-probe"))
    }

    @Test func geminiSwitchesAffectHelpersAndExtensionsWithoutStartingThem() async throws {
        let home = try FixtureHome("gemini-switches")
        defer { home.remove() }
        let helper = "/Applications/Example.app/Contents/Helpers/service"
        try home.plant(
            ".gemini/settings.json",
            #"""
            {"mcp":{"allowed":[" agent-tooling ","EXt:Pack:maps","docs"]},"mcpServers":{
                "agent-tooling":{"command":"\#(helper)"},"docs":{"type":"http","url":"https://example.invalid/mcp"},
                "other":{"httpUrl":"https://example.invalid"} }}
            """#)
        try home.plant(".gemini/mcp-server-enablement.json", #"{"agent-tooling":{"enabled":false},"ext:pack:maps":{"enabled":false}}"#)
        try home.plant(
            ".gemini/extensions/installed/gemini-extension.json",
            #"{"name":"pack","version":"1.4.0","mcpServers":{"maps":{"command":"private-probe"}}}"#)
        let runner = ScriptedCommandRunner(standardOutput: [["--version"]: "0.74.1"])
        let scan = await GeminiCLIAdapter().scan(homeURL: home.url, runner: runner)
        #expect(scan.mcpMetadata["agent-tooling"]?.enabled == false)
        #expect(scan.mcpMetadata["docs"]?.enabled == true)
        #expect(scan.mcpMetadata["docs"]?.transport == "http")
        #expect(scan.mcpMetadata["other"]?.enabled == false)
        #expect(scan.mcpMetadata["maps"]?.enabled == false)
        #expect(scan.pluginMetadata["installed"]?.mcpServerIDs == ["maps"])
        #expect(scan.userScopeMCPRegistration(ofServer: "agent-tooling")?.isEnabled == false)
        #expect(scan.userScopeMCPRegistration(ofServer: "maps") == nil)
        #expect(AgentToolingConnection.states(observations: [scan], helperPath: helper)[.gemini] == .disabled)
        let health = await ConnectionHealthProbe(runner: runner, homeURL: home.url).probe(.gemini)
        #expect(health.entries.first { $0.name == "agent-tooling" }?.status == .disabled)
        #expect(health.entries.first { $0.name == "docs" }?.status == .configured)
        #expect(await runner.calls == [["--version"]])
        try home.plant(".gemini/mcp-server-enablement.json", "malformed")
        let partial = ToolAccessReview(homeURL: home.url).inspect()[.gemini]
        #expect(partial?.incomplete == true)
        #expect(partial?.entries.contains { $0.kind == .server && $0.value == "On" } == false)
    }

    @Test func oversizedGeminiSwitchFileDoesNotMakeTheHelperLookConnected() async throws {
        let home = try FixtureHome("gemini-unreadable")
        defer { home.remove() }
        try home.plant(".gemini/settings.json", #"{"mcpServers":{"agent-tooling":{"command":"sample"}}}"#)
        try home.plant(".gemini/extensions/demo/gemini-extension.json", #"{"name":"demo","mcpServers":{"docs":{"command":"example"}}}"#)
        let review = ToolAccessReview(homeURL: home.url, clients: [.gemini])
        let before = try #require(review.inspect()[.gemini])
        #expect(!before.incomplete)
        #expect(before.entries.filter { $0.kind == .server && $0.value == "On" }.count == 2)
        try home.plant(".gemini/mcp-server-enablement.json", String(repeating: " ", count: BoundedFileAccess.maximumConfigurationBytes + 1))
        let after = try #require(review.inspect()[.gemini])
        #expect(after.incomplete)
        #expect(after.entries.filter { $0.kind == .server && $0.value == "Off" }.count == 2)
        let runner = ScriptedCommandRunner(standardOutput: [["--version"]: "0.74.1"])
        let scan = await GeminiCLIAdapter().scan(homeURL: home.url, runner: runner)
        #expect(scan.mcpMetadata["agent-tooling"]?.enabled == false)
        #expect(scan.mcpMetadata["docs"]?.enabled == false)
        #expect(scan.userScopeMCPRegistration(ofServer: "agent-tooling")?.isEnabled == false)
        #expect(AgentToolingConnection.states(observations: [scan], helperPath: "sample")[.gemini] == .disabled)
        #expect(await runner.calls == [["--version"]])
    }

    @Test func geminiExtensionOwnershipAndLastMatchingSwitchStaySeparateFromDirectDefinitions() async throws {
        let home = try FixtureHome("gemini-extensions")
        defer { home.remove() }
        try home.plant(".gemini/settings.json", #"{"mcpServers":{"docs":{"command":"private-probe"}}}"#)
        try home.plant(
            ".gemini/extensions/pack/gemini-extension.json",
            #"{"name":"pack","version":"1.1.0","mcpServers":{"docs":{"command":"private-probe"},"maps":{"httpUrl":"https://example.invalid"}}}"#
        )
        try home.plantSkill(".gemini/extensions/pack/skills/look", name: "look", description: "Read a map")
        try home.plantSkill(".gemini/extensions/pack/test/secret", name: "secret", description: "Not a skill root")
        try home.plant("project/folder/file", "fixture")
        let project = home.appending("project")
        let switches = ".gemini/extensions/extension-enablement.json"
        try home.plant(switches, #"{"pack":{"overrides":["!/*","\#(project.path)/*","!\#(project.path)/"]}}"#)
        let runner = ScriptedCommandRunner(standardOutput: [["--version"]: "0.74.1"])
        let scan = await GeminiCLIAdapter().scan(homeURL: home.url, runner: runner)
        #expect(scan.pluginMetadata["pack"]?.enabled == false)
        #expect(scan.pluginMetadata["pack"]?.skillIDs == ["pack:look"])
        #expect(scan.discoveredSkills == ["pack:look"])
        #expect(scan.skillMetadata["pack:look"]?.providerPluginID == "pack")
        #expect(scan.mcpMetadata["docs"]?.enabled == true)
        #expect(scan.mcpMetadata["maps"]?.enabled == false)
        let health = await ConnectionHealthProbe(runner: runner, homeURL: home.url).probe(.gemini)
        #expect(health.entries.first { $0.name == "ext:pack:docs" }?.source == .plugin("pack"))
        #expect(health.entries.first { $0.name == "docs" }?.status == .configured)
        #expect(Set(health.entries.map(\.id)).count == 3)
        func review(_ selected: URL?) throws -> ToolAccessReport.Finding {
            let report = ToolAccessReview(homeURL: home.url, project: selected, clients: [.gemini]).inspect()
            let output = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
            #expect(!output.contains("private-probe") && !output.contains(project.path))
            return try #require(report[.gemini])
        }
        for root in [nil, project] {
            let finding = try review(root)
            #expect(!finding.incomplete && finding.filesRead == 3)
            #expect(finding.entries.first { $0.kind == .plugin }?.value == "Off")
            #expect(finding.entries.first { $0.name == "docs" && $0.extensionID == "pack" }?.value == "Off")
        }
        let child = try review(project.appending(path: "folder"))
        #expect(child.entries.first { $0.kind == .plugin }?.value == "On")
        #expect(child.entries.first { $0.name == "maps" }?.value == "On")
        try home.plant(switches, #"{"pack":{"overrides":["private-probe/*/"]}}"#)
        let partial = try review(nil)
        #expect(partial.incomplete && partial.entries.allSatisfy { $0.extensionID == nil })
        #expect(await runner.calls == [["--version"]])
    }

    @Test func savedListingsKeepNoRawCommandsAndNeverPromiseHealth() throws {
        let grok = try #require(
            ConnectionHealthReport.configuredEntries(
                client: .grok,
                text:
                    #"[{"name":"docs","scope":"project","enabled":true,"command":"private-probe"},{"name":"other","scope":"user","enabled":false}]"#
            ))
        let agy = try #require(
            ConnectionHealthReport.configuredEntries(
                client: .antigravity,
                text: """
                    NAME TYPE STATUS COMMAND/URL
                    docs stdio enabled /bin/tool private-probe
                    other http disabled https://example.invalid/private-probe
                    """))
        for entries in [grok, agy] {
            #expect(entries.map(\.status) == [.configured, .disabled])
            #expect(
                !entries.contains {
                    $0.status.needsAttention || $0.rawLine.contains("private-probe") || $0.summary.contains("private-probe")
                })
        }
        #expect(grok.first?.source == .project)
        #expect(ConnectionHealthReport.configuredEntries(client: .grok, text: "[{}]") == nil)
        #expect(ConnectionHealthReport.configuredEntries(client: .antigravity, text: "unexpected status") == nil)
        #expect(ConnectionHealthReport.configuredEntries(client: .antigravity, text: "No MCP servers configured.") == [])
        #expect(ConnectionHealthReport.parse(client: .claude, text: "docs: tool - Disconnected").first?.status != .connected)
    }

    @Test func grokRuleCountsIgnorePatternTextAndProjectPreferences() throws {
        let home = try FixtureHome("grok-policy")
        defer { home.remove() }
        try home.plant(
            ".grok/config.toml",
            #"""
            [ui]
            permission_mode = "ask"
            [compat.claude]
            mcps = false
            [compat.cursor]
            mcps = true
            [permission]
            rules = [
              { action = "allow", tool = "read", pattern = 'private-probe }, { action = "deny", #' },
              { tool = "bash", action = 'deny' },
            ]
            """#)
        try home.plant(
            "project/.grok/config.toml",
            """
            [ui]
            permission_mode = "always-approve"
            [compat.claude]
            mcps = true
            [[permission.rules]]
            action = "ask"
            tool = "mcp"
            """)
        let report = ToolAccessReview(homeURL: home.url, project: home.appending("project")).inspect()
        let finding = try #require(report[.grok])
        #expect(!finding.incomplete)
        let rules = Dictionary(uniqueKeysWithValues: finding.entries.map { ($0.name, $0.value) })
        #expect(
            rules == [
                "Permission mode": "ask", "Read Claude MCP servers": "Off", "Read Cursor MCP servers": "On", "Allow rules": "1",
                "Deny rules": "1", "Ask rules": "1",
            ])
        #expect(!String(decoding: try JSONEncoder().encode(report), as: UTF8.self).contains("private-probe"))
    }
}
