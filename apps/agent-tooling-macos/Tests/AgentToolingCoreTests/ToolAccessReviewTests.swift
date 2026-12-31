import AgentToolingTestSupport
import Foundation
import Testing

@testable import AgentToolingCore

@Suite("Local tool access")
struct ToolAccessReviewTests {
    @Test func t3HasItsOwnScopesAndNeverCopiesNativeDefinitions() throws {
        let home = try FixtureHome("access-t3")
        defer { home.remove() }
        try home.plant(".t3/userdata/settings.json", "{}")
        try home.plant(
            "other/userdata/settings.json",
            #"""
            {
              "mcpServers": {
                "docs": {"url":"https://example.invalid/private-probe","headers":{"Authorization":"private-probe"}},
                "lint": {"command":"private-probe","args":["private-probe"],"enabled":false}
              },
              "disabledSkills": ["review"],
              "projectSettingsOverrides": {
                "private-probe": {
                  "mcpServers": {
                    "docs":{"enabled":false}, "lint":{"command":"private-probe"}, "tests":{"url":"https://example.invalid"}
                  },
                  "disabledSkills": {"review":false}
                }
              }
            }
            """#)
        try home.plant(".claude.json", #"{"mcpServers":{"docs":{"command":"private-probe"},"from-claude":{"command":"private-probe"}}}"#)
        try home.plant(".codex/config.toml", "[mcp_servers.docs]\ncommand = 'private-probe'\n")
        let empty = ToolAccessReview(homeURL: home.url).inspect()
        #expect(empty[.t3Code]?.filesRead == 1)
        #expect(empty[.t3Code]?.entries.isEmpty == true)
        let review = ToolAccessReview(homeURL: home.url, t3Home: home.appending("other")).inspect()
        let t3 = try #require(review[.t3Code])
        #expect(!t3.incomplete)
        #expect(t3.entries.count == 7)
        #expect(t3.entries.contains { $0.name == "review" && $0.value == "Restored" && $0.scope == "Project 1" })
        #expect(t3.entries.contains { $0.name == "docs" && $0.value == "Off · Override" && $0.transport == "streamable_http" })
        #expect(t3.entries.contains { $0.name == "lint" && $0.value == "On · Replaced" })
        #expect(t3.entries.contains { $0.name == "lint" && $0.value == "Off" && $0.scope == "All projects" })
        #expect(!t3.entries.contains { $0.name == "from-claude" })
        #expect(review.clientServers["docs"]?.map(\.app) == [.claude, .codex])
        #expect(review.clientServers["from-claude"]?.map(\.app) == [.claude])
        try assertPrivate(review, home: home)
    }

    @Test func t3ReadsSavedTransportsAndFlatDefinitionsWithoutTheirArgumentsOrSecrets() throws {
        let home = try FixtureHome("access-t3-transports")
        defer { home.remove() }
        try home.plant(
            ".t3/userdata/settings.json",
            #"""
            {
              "mcpServers": {
                "agent-tooling": {"enabled":true,"transport":{
                  "type":"stdio","command":"private-probe","args":["private-probe"],
                  "env":[{"name":"TOKEN","value":"private-probe","sensitive":true}]}},
                "docs": {"enabled":false,"transport":{
                  "type":"http","url":"https://example.invalid/private-probe",
                  "headers":[{"name":"Authorization","value":"private-probe"}],
                  "oauth":{"clientSecret":{"value":"private-probe","sensitive":true}}}},
                "flat": {"command":"private-probe"}
              },
              "projectSettingsOverrides": {"private-probe":{"mcpServers":{
                "agent-tooling":{"enabled":false}, "docs":{"transport":{"type":"stdio","command":"private-probe"}},
                "third":{"transport":{"type":"http","url":"https://example.invalid/private-probe"}}
              }}}
            }
            """#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let t3 = try #require(review[.t3Code])
        #expect(!t3.incomplete)
        #expect(t3.entries.count == 6)
        #expect(t3.entries.contains { $0.name == "agent-tooling" && $0.value == "On" && $0.transport == "stdio" })
        #expect(t3.entries.contains { $0.name == "agent-tooling" && $0.value == "Off · Override" && $0.scope == "Project 1" })
        #expect(t3.entries.contains { $0.name == "docs" && $0.value == "Off" && $0.transport == "streamable_http" })
        #expect(t3.entries.contains { $0.name == "docs" && $0.value == "On · Replaced" && $0.transport == "stdio" })
        #expect(t3.entries.contains { $0.name == "third" && $0.value == "On" && $0.transport == "streamable_http" })
        try assertPrivate(review, home: home)
    }

    @Test func t3RejectsAmbiguousOrMalformedTransports() throws {
        let home = try FixtureHome("access-t3-invalid")
        defer { home.remove() }
        try home.plant(
            ".t3/userdata/settings.json",
            #"""
            {"mcpServers":{
              "ambiguous":{"command":"private-probe","transport":{"type":"http","url":"private-probe"}},
              "both":{"transport":{"type":"stdio","command":"private-probe","url":"private-probe"}},
              "blank":{"transport":{"type":"stdio","command":" "}},
              "untagged":{"transport":{"command":"private-probe"}},
              "unknown":{"transport":{"type":"other","url":"private-probe"}},
              "invalid":{"transport":false,"url":"private-probe"},
              "wrong":{"transport":{"type":"http","command":"private-probe"}},
              "valid":{"transport":{"type":"stdio","command":"private-probe"}}
            },"projectSettingsOverrides":{"private-probe":{"mcpServers":{
              "valid":{"enabled":true,"transport":null},"wrong":{"enabled":true}
            }}}}
            """#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let t3 = try #require(review[.t3Code])
        #expect(t3.incomplete)
        #expect(t3.entries.map(\.name) == ["valid"])
        try assertPrivate(review, home: home)
    }

    @Test func t3NativeSwitchesStaySeparateFromClientSettingsEvenWithNoT3Definitions() throws {
        let home = try FixtureHome("access-agent-switches")
        defer { home.remove() }
        try home.plant(".claude.json", #"{"mcpServers":{"notes":{"command":"private-probe"}}}"#)
        try home.plant(".t3/userdata/settings.json", #"{"disabledAgentMcpServers":["notes","notes","provider.preview"]}"#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let t3 = try #require(review[.t3Code])
        #expect(!t3.incomplete)
        #expect(t3.entries.map(\.name) == ["notes", "provider.preview"])
        #expect(t3.entries.allSatisfy { $0.kind == .agentSwitch && $0.value == "Off in T3" })
        #expect(review.clientServers["notes"]?.map(\.state) == ["On"])
        #expect(review.clientServers["provider.preview"] == nil)
        try assertPrivate(review, home: home)
    }

    @Test func t3OwnedServerSwitchesTakePriorityEvenForDisabledOrProjectOnlyDefinitions() throws {
        let home = try FixtureHome("access-t3-precedence")
        defer { home.remove() }
        try home.plant(
            ".t3/userdata/settings.json",
            #"""
            {
              "mcpServers":{
                "notes":{"enabled":false,"transport":{"type":"stdio","command":"private-probe"}},
                "docs":{"transport":{"type":"http","url":"https://example.invalid"}}
              },
              "disabledAgentMcpServers":["notes","build","other","Notes"],
              "eagerMcpServers":["notes","docs"],
              "projectSettingsOverrides":{
                "private-probe":{"mcpServers":{
                  "notes":{"enabled":true},
                  "build":{"transport":{"type":"stdio","command":"private-probe"},"eager":true}
                }},
                "second":{"mcpServers":{"notes":{"transport":{"type":"stdio","command":"private-probe"},"eager":false}}}
              }
            }
            """#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let result = try #require(review[.t3Code])
        #expect(!result.incomplete)
        let controls = result.entries.filter { $0.kind == .agentSwitch }
        #expect(Set(controls.filter { $0.value == "T3 takes priority" }.map(\.name)) == ["notes", "build"])
        #expect(Set(controls.filter { $0.value == "Off in T3" }.map(\.name)) == ["other", "Notes"])
        let registrations = result.entries.filter { $0.kind == .server }
        #expect(registrations.count == 5)
        #expect(registrations.contains { $0.name == "notes" && $0.value == "Off" && $0.startup == .withSession })
        #expect(registrations.contains { $0.name == "notes" && $0.value == "On · Override" && $0.startup == .withSession })
        #expect(registrations.contains { $0.name == "notes" && $0.value == "On · Replaced" && $0.startup == .onDemand })
        #expect(registrations.contains { $0.name == "build" && $0.startup == .withSession })
        #expect(registrations.contains { $0.name == "docs" && $0.startup == nil })
        try assertPrivate(review, home: home)
    }

    @Test func t3SwitchesRedactUnrecognizedNamesAndIndicatePartialCoverage() throws {
        let home = try FixtureHome("access-t3-bad-switches")
        defer { home.remove() }
        try home.plant(
            ".t3/userdata/settings.json",
            #"""
            {"disabledAgentMcpServers":["../private-probe","notes",4],"eagerMcpServers":{},
             "projectSettingsOverrides":{"private-probe":{"mcpServers":{"notes":{"command":"private-probe","eager":1}}}}}
            """#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let result = try #require(review[.t3Code])
        #expect(result.incomplete)
        #expect(result.entries.map(\.name) == ["notes"])
        #expect(result.entries.first?.value == "Check in T3")
        try assertPrivate(review, home: home)
    }

    @Test func companionsNeverInheritCliOrAccountGrants() throws {
        let home = try FixtureHome("access-companion")
        defer { home.remove() }
        try home.plant("Applications/ChatGPT.app/Contents/Info.plist", "<plist><dict/></plist>")
        try home.plant("Applications/Claude.app/Contents/Info.plist", "")
        try home.plant(".claude/settings.json", #"{"permissions":{"allow":["private-probe"]}}"#)
        try home.plant(".grok/config.toml", "[ui]\npermission_mode = \"always-approve\"\n")
        try home.plant(
            ".grokbot/settings.json",
            #"""
            {"activeAccountScope":"private-probe","localToolPermission":"allow","accountScopes":{
                "private-probe":{"localToolPermission":"ask","messagesEnabled":false,"messagesReadEnabled":true,"webauthnProxyEnabled":true,"macMailSendEnabled":true},
                "foreign":{"localToolPermission":"deny","messagesEnabled":true}
            },"mcpBoxServers":[{"name":"private-probe"}],"mcpDisabledToolsByServerId":{"private-probe":["private-probe"]}}
            """#)
        try home.plant(
            ".gemini/config/config.json",
            #"{"userSettings":{"permissionPreset":"AGENT_PERMISSION_PRESET_AUTO","enableTerminalSandbox":true}}"#)
        try home.plant(".gemini/config/mcp_config.json", #"{"mcpServers":{"service":{"serverUrl":"https://example.invalid"}}}"#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        #expect(review[.dot]?.presence == .host)
        #expect(review[.dot]?.entries.isEmpty == true)
        #expect(review[.claudeDuet]?.presence == .unconfirmed)
        #expect(review[.claudeDuet]?.entries.isEmpty == true)
        #expect(review[.claude]?.entries.first?.value == "1")
        #expect(review[.grok]?.entries.first?.warrantsReview == true)
        let bot = try #require(review[.grokBot])
        #expect(bot.entries.contains { $0.name == "Local commands" && $0.value == "Ask every time" })
        #expect(bot.entries.contains { $0.name == "Messages" && $0.value == "Off" })
        #expect(bot.entries.contains { $0.name == "Hardware key forwarding" && $0.value == "On" && !$0.warrantsReview })
        #expect(bot.entries.contains { $0.name == "Send with Mail" && $0.warrantsReview })
        #expect(!bot.entries.contains { $0.name == "Read messages" || $0.value == "Always allow" })
        #expect(bot.entries.contains { $0.name == "Disabled MCP tools" && $0.value == "1" })
        #expect(review[.antigravityApp]?.entries.count == 2)
        #expect(review[.antigravity]?.entries.map(\.name) == ["service"])
        #expect(review[.gemini]?.presence == .missing)
        #expect(review[.agentTooling]?.entries.filter { $0.kind == .lookup }.count == AgentToolingConnection.lookUpTools.count)
        #expect(review[.agentTooling]?.entries.filter { $0.kind == .request }.count == AgentToolingConnection.askTools.count)
        try assertPrivate(review, home: home)
    }

    @Test func botExecutionReflectsTheActiveMacAndFlagsBroadLocalAccess() throws {
        let home = try FixtureHome("access-bot-execution")
        defer { home.remove() }
        let file = ".grokbot/settings.json"
        try home.plant(
            file,
            #"""
            {"localToolPermission":"ask","activeAccountScope":"private-probe","accountScopes":{
              "private-probe":{"localToolPermission":"always","messagesEnabled":true,
                               "messagesReadEnabled":true,"messagesSendEnabled":true,
                               "macMailSendEnabled":true,"egressTunnelEnabled":false,
                               "webauthnProxyEnabled":true}
            }}
            """#)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        let bot = try #require(review[.grokBot])
        #expect(!bot.incomplete)
        #expect(bot.entries.count == 7)
        #expect(bot.entries.contains { $0.name == "Local commands" && $0.value == "Always allow" && $0.scope == "This Mac" })
        let warned = Set(bot.entries.filter(\.warrantsReview).map(\.name))
        #expect(warned == ["Local commands", "Read messages", "Send messages", "Send with Mail"])
        try assertPrivate(review, home: home)
        for (raw, expected) in [("allow", "Always allow"), ("never", "Never allow"), ("deny", "Never allow")] {
            try home.plant(file, #"{"localToolPermission":"\#(raw)"}"#)
            let result = try #require(ToolAccessReview(homeURL: home.url).inspect()[.grokBot])
            #expect(!result.incomplete)
            #expect(result.entries.map(\.value) == [expected])
            #expect(result.entries.first?.warrantsReview == (raw == "allow"))
        }
    }

    @Test func botUnknownPolicyAndBrokenScopesDoNotImplyAGrant() throws {
        let home = try FixtureHome("access-bot-unknown")
        defer { home.remove() }
        for raw in [#"{"localToolPermission":"private-probe"}"#, #"{"localToolPermission":"always","accountScopes":[]}"#] {
            try home.plant(".grokbot/settings.json", raw)
            let review = ToolAccessReview(homeURL: home.url).inspect()
            let bot = try #require(review[.grokBot])
            #expect(bot.incomplete)
            #expect(bot.entries.isEmpty)
            try assertPrivate(review, home: home)
        }
    }

    @Test func projectSelectionsAreExplicitAndSettingsRemainDistinct() throws {
        let home = try FixtureHome("access-project")
        defer { home.remove() }
        try home.plant(
            ".gemini/settings.json",
            #"{"mcp":{"excluded":["docs"]},"mcpServers":{"docs":{"url":"https://example.invalid","trust":true,"includeTools":["private-probe"]}}}"#
        )
        try home.plant("sample/.gemini/settings.json", #"{"mcpServers":{"docs":{"httpUrl":"https://example.invalid"}}}"#)
        try home.plant("sample/.agents/mcp_config.json", #"{"mcpServers":{"user-test":{"command":"private-probe","disabled":true}}}"#)
        try home.plant("sample/.grok/config.toml", "[ui]\npermission_mode = 'auto'\n[mcp_servers.docs]\ncommand = 'private-probe'")
        let base = ToolAccessReview(homeURL: home.url, clients: [.gemini]).inspect()
        #expect(!base.includesProject && base[.grok] == nil)
        #expect(base[.gemini]?.entries.contains { $0.name == "docs" && $0.value == "Off" && $0.transport == "sse" } == true)
        #expect(base[.gemini]?.entries.allSatisfy { $0.scope == "User" } == true)
        let review = ToolAccessReview(homeURL: home.url, project: home.appending("sample")).inspect()
        #expect(review.includesProject)
        #expect(review[.gemini]?.entries.contains { $0.name == "docs" && $0.scope == "Project" && $0.value == "On" } == true)
        #expect(review.clientServers["docs"]?.first { $0.app == .gemini }?.state == "Mixed")
        #expect(base.clientServers["docs"]?.first?.state == "Off")
        #expect(review[.antigravity]?.entries.first?.value == "Off")
        #expect(review[.grok]?.entries.map(\.name) == ["docs"])
        try assertPrivate(review, home: home)
    }

    @Test func inspectionNeverRunsCodeOrReadsOutsideSelectedRoots() throws {
        let home = try FixtureHome("access-safe")
        defer { home.remove() }
        let flag = home.appending("executed")
        try home.installTool(.grok, in: ".grok/bin", script: "#!/bin/sh\ntouch '\(flag.path)'\n")
        try home.plant(".t3/userdata/settings.json", #"{"mcpServers":{"docs":{"enabled":true},"broken":{"url":true}}}"#)
        try home.plant(".gemini/config/mcp_config.json", "")
        try home.plant(".gemini/settings.json", "{broken")
        try home.plant(".grokbot/settings.json", #"{"accountScopes":{"private-probe":{"localToolPermission":"allow"}}}"#)
        try home.plant(".claude.json", String(repeating: "x", count: BoundedFileAccess.maximumConfigurationBytes + 1))
        let outside = home.root.appending(path: "outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try "[mcp_servers.escaped]".write(to: outside.appending(path: "config.toml"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: home.appending(".codex"), withDestinationURL: outside)
        let review = ToolAccessReview(homeURL: home.url).inspect()
        for app in [ToolAccessApp.claude, .codex, .gemini, .t3Code, .grokBot] {
            let finding = try #require(review[app])
            #expect(finding.incomplete && finding.entries.isEmpty)
        }
        #expect(review[.antigravity]?.incomplete == false)
        #expect(review[.grok]?.presence == .command)
        #expect(!FileManager.default.fileExists(atPath: flag.path))
        try assertPrivate(review, home: home)
    }

    @Test func codexPermissionsStaySeparateFromAccountsAndPluginEndpoints() throws {
        let home = try FixtureHome("access-codex")
        defer { home.remove() }
        try home.plant(
            ".codex/config.toml",
            """
            approval_policy = "never"
            sandbox_mode = "danger-full-access"
            [features]
            apps = true
            [apps._default]
            destructive_enabled = false
            [apps.calendar.tools."events/create"]
            approval_mode = "prompt"
            [mcp_servers.docs]
            command = "private-probe"
            enabled_tools = ["read", "browse"]
            default_tools_approval_mode = "writes"
            [mcp_servers.docs.tools.lookup]
            approval_mode = "prompt"
            [mcp_servers.docs.env]
            NAME = "private-probe"
            [plugins."sample@market".mcp_servers.docs]
            enabled = false
            [apps.calendar.tools."../../private-probe"]
            approval_mode = "private-probe"
            """)
        let report = ToolAccessReview(homeURL: home.url).inspect()
        let finding = try #require(report[.codex])
        #expect(finding.incomplete)
        let permissions = Dictionary(uniqueKeysWithValues: finding.entries.filter { $0.kind == .permission }.map { ($0.name, $0.value) })
        #expect(permissions["Account apps"] == "On")
        #expect(permissions["All apps · Destructive actions"] == "Off")
        #expect(permissions["App calendar · events/create · Approval"] == "prompt")
        #expect(permissions["MCP docs · Enabled tools"] == "2")
        #expect(permissions["MCP docs · Approval"] == "writes")
        #expect(permissions["MCP docs · lookup · Approval"] == "prompt")
        #expect(permissions["Plugin sample@market · MCP docs · Enabled"] == "Off")
        #expect(finding.entries.filter(\.warrantsReview).count == 2)
        #expect(finding.entries.filter { $0.kind == .server }.map(\.name) == ["docs"])
        #expect(report[.dot]?.entries.isEmpty == true)
        try assertPrivate(report, home: home)
    }

    @Test func malformedServerEntriesCannotShowUpAsSwitchedOn() throws {
        let home = try FixtureHome("access-invalid")
        defer { home.remove() }
        try home.plant(
            ".claude.json",
            #"""
            {"mcpServers":{"empty":{},"wrong":{"command":1},"bad":{"url":"private-probe","enabled":"false"},
              "both":{"command":"private-probe","url":"private-probe"},"docs":{"command":"private-probe"}}}
            """#)
        try home.plant(
            ".grok/config.toml",
            """
            [mcp_servers.empty]
            [mcp_servers.bad]
            command = 'private-probe'
            enabled = 0
            [mcp_servers.both]
            command = 'private-probe'
            url = 'private-probe'
            [mcp_servers.docs]
            command = 'private-probe'
            """)
        try home.plant(
            ".t3/userdata/settings.json",
            #"{"mcpServers":{"empty":{"command":" "},"wrong":{"command":null,"url":"private-probe"},"docs":{"command":"private-probe"}}}"#)
        let report = ToolAccessReview(homeURL: home.url).inspect()
        for app in [ToolAccessApp.t3Code, .grok, .claude] {
            let finding = try #require(report[app])
            #expect(finding.incomplete)
            #expect(finding.entries.map(\.name) == ["docs"])
        }
        try assertPrivate(report, home: home)
    }

    @Test func aSelectedProjectIncludesOnlyItsOwnClaudeRegistrations() throws {
        let home = try FixtureHome("access-claude")
        defer { home.remove() }
        let project = home.appending("project")
        try home.plant("project/.mcp.json", #"{"mcpServers":{"shared":{"command":"private-probe"}}}"#)
        try home.plant(".claude/settings.json", #"{"disableClaudeAiConnectors":true,"syncClaudeAiPlugins":false}"#)
        try home.plant(
            ".claude.json",
            #"""
            {"projects":{
                "\#(project.path)":{"mcpServers":{"local":{"command":"private-probe"}}},
                "another":{"mcpServers":{"private-probe":{"command":"private-probe"}}}
            }}
            """#)
        let base = ToolAccessReview(homeURL: home.url).inspect()
        #expect(base.clientServers.isEmpty)
        #expect(base[.claude]?.entries.filter { $0.value == "Off" }.count == 2)
        #expect(!ToolAccessReview(homeURL: home.url, project: home.url).inspect().includesProject)
        let report = ToolAccessReview(homeURL: home.url, project: project).inspect()
        #expect(report[.claude]?.entries.contains { $0.name == "local" && $0.scope == "Project · Local" } == true)
        #expect(report[.claude]?.entries.contains { $0.name == "shared" && $0.scope == "Project" } == true)
        try assertPrivate(report, home: home)
    }

    @Test func appDeclarationsAreSeparateFromApprovalsAndKeepOnlyKnownCategoryNames() throws {
        let home = try FixtureHome("access-declarations")
        defer { home.remove() }
        let host = "Applications/ChatGPT.app/Contents"
        let dot = "\(host)/Resources/Spot.app/Contents"
        let binary = "\(dot)/MacOS/ChatGPT Dot"
        try home.plant(binary, "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.appending(binary).path)
        let plist = """
            <plist version="1.0"><dict>
            <key>NSBluetoothAlwaysUsageDescription</key><string>private-probe</string>
            <key>NSBluetoothPeripheralUsageDescription</key><string>private-probe</string>
            <key>NSCameraUsageDescription</key><string>private-probe</string>
            <key>NSPrivateUsageDescription</key><string>private-probe</string>
            <key>NSAppleEventsUsageDescription</key><false/>
            </dict></plist>
            """
        try home.plant("\(host)/Info.plist", plist)
        try home.plant(
            "\(dot)/Info.plist",
            "<plist><dict><key>NSMicrophoneUsageDescription</key><string>private-probe</string></dict></plist>")
        let duet = plist.replacingOccurrences(
            of: "</dict>",
            with: """
                <key>NSAlarmKitUsageDescription</key><string>private-probe</string>
                <key>NSFaceIDUsageDescription</key><string>private-probe</string>
                <key>NSFileProviderDomainUsageDescription</key><string>private-probe</string>
                </dict>
                """)
        try home.plant("Applications/Claude Duet.app/Contents/Info.plist", duet)
        try home.plant("Applications/Grok Bot.app/Contents/Info.plist", "private-probe")
        let report = ToolAccessReview(homeURL: home.url).inspect()
        let finding = try #require(report[.dot])
        #expect(finding.privacyDeclarations.map(\.component) == ["ChatGPT", "Dot"])
        #expect(finding.privacyDeclarations.map(\.categories) == [["Bluetooth", "Camera"], ["Microphone"]])
        #expect(finding.entries.isEmpty && !finding.incomplete && finding.filesRead == 0)
        #expect(
            report[.claudeDuet]?.privacyDeclarations.first?.categories == [
                "Alarms", "Bluetooth", "Camera", "Face ID", "File provider domains",
            ])
        #expect(report[.grokBot]?.incomplete == true)
        try assertPrivate(report, home: home)
    }

    @Test func aBundledDotDoesNotProveTheComputerIsConnected() throws {
        let home = try FixtureHome("access-dot")
        defer { home.remove() }
        let binary = "Applications/ChatGPT.app/Contents/Resources/Spot.app/Contents/MacOS/ChatGPT Dot"
        try home.plant(binary, "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.appending(binary).path)
        let report = ToolAccessReview(homeURL: home.url).inspect()
        #expect(report[.dot]?.presence == .dotComponent)
        #expect(report[.dot]?.entries.isEmpty == true)
    }

    @Test func grokCompatibilityChecksAreExplicitAndNeverProveAvailability() throws {
        let home = try FixtureHome("access-grok-sources")
        defer { home.remove() }
        let project = home.appending("workspace")
        try home.plant(
            ".grok/config.toml",
            """
            disabled_mcp_servers = ["off"]
            [mcp_servers.direct]
            command = "private-probe"
            """)
        try home.plant(
            ".claude.json",
            #"""
            {"mcpServers":{"docs":{"command":"private-probe"},"direct":{"command":"private-probe"}},
              "projects":{"\#(project.path)":{"mcpServers":{"selected":{"command":"private-probe"}}},
              "other":{"mcpServers":{"private-probe":{"command":"private-probe"}}}}}
            """#)
        try home.plant(
            ".cursor/mcp.json",
            #"""
            {"mcpServers":{"docs":{"url":"https://example.invalid","headers":{"Authorization":"private-probe"}},
                "off":{"command":"private-probe"},"direct":{"url":"https://example.invalid"}}}
            """#)
        try home.plant("workspace/.cursor/mcp.json", #"{"mcpServers":{"local":{"command":"private-probe"}}}"#)
        try home.plant("workspace/.mcp.json", #"{"mcpServers":{"shared":{"command":"private-probe"}}}"#)
        let ordinary = ToolAccessReview(homeURL: home.url, project: project, clients: [.grok]).inspect()
        #expect(!ordinary.includesGrokSources)
        #expect(ordinary[.grok]?.filesRead == 1)
        #expect(Set(ordinary.clientServers.keys) == ["direct"])
        let user = ToolAccessReview(homeURL: home.url, clients: [.grok], includeGrokSources: true).inspect()
        #expect(user.includesGrokSources)
        #expect(user[.grok]?.filesRead == 3)
        #expect(Set(user.clientServers.keys) == ["direct", "off", "docs"])
        #expect(user.clientServers["docs"]?.map(\.state) == ["Source only"])
        #expect(user.clientServers["off"]?.map(\.state) == ["Off in Grok"])
        let scoped = ToolAccessReview(homeURL: home.url, project: project, clients: [.grok], includeGrokSources: true).inspect()
        let result = try #require(scoped[.grok])
        #expect(!result.incomplete)
        #expect(Set(scoped.clientServers.keys) == ["direct", "off", "docs", "selected", "local", "shared"])
        #expect(result.entries.filter { $0.kind == .server }.map(\.name) == ["direct"])
        #expect(result.entries.filter { $0.kind == .possibleServer && $0.name == "docs" }.count == 2)
        #expect(result.entries.filter { $0.name == "direct" }.count == 1)
        try assertPrivate(scoped, home: home)
        let omitted = ToolAccessReview(homeURL: home.url, clients: [.codex], includeGrokSources: true).inspect()
        #expect(!omitted.includesGrokSources && omitted[.grok] == nil)
    }

    @Test func grokSourceExclusionsAndFolderBoundariesAreHonored() throws {
        let home = try FixtureHome("access-grok-exclusions")
        defer { home.remove() }
        try home.plant(".grok/config.toml", "[compat.claude]\nmcps = false\n[compat.cursor]\nmcps = false")
        try home.plant(".claude.json", "private-probe")
        let outside = home.root.appending(path: "outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try #"{"mcpServers":{"private-probe":{"command":"private-probe"}}}"#.write(
            to: outside.appending(path: "mcp.json"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: home.appending(".cursor"), withDestinationURL: outside)
        let review = ToolAccessReview(homeURL: home.url, clients: [.grok], includeGrokSources: true)
        let blocked = try #require(review.inspect()[.grok])
        #expect(!blocked.incomplete && blocked.filesRead == 1)
        try home.plant(".grok/config.toml", "[compat.claude]\nmcps = false")
        let warning = review.inspect()
        #expect(warning[.grok]?.incomplete == true && warning.clientServers.isEmpty)
        try assertPrivate(warning, home: home)
    }

    private func assertPrivate(_ report: ToolAccessReport, home: FixtureHome) throws {
        let text = String(decoding: try JSONEncoder().encode(report), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        #expect(!text.contains("private-probe"))
        #expect(!text.contains("example.invalid"))
        #expect(!text.contains(home.url.path))
    }
}
