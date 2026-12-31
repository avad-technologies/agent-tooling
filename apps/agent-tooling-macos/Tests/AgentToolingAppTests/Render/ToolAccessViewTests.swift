import AgentToolingCore
import AgentToolingTestSupport
import Foundation
import SwiftUI
import Testing

@testable import AgentToolingApp

extension ShellRenderFixture {
    func populateToolAccess() async throws {
        let local = try FixtureHome("access-gallery")
        defer { local.remove() }
        try local.installTool(.claude)
        try local.installTool(.codex)
        try local.installTool(.grok, in: ".grok/bin")
        try local.installTool(.antigravity)
        for app in ["ChatGPT", "Grok Bot", "Claude Duet", "Antigravity", "T3 Code"] {
            try local.plant(
                "Applications/\(app).app/Contents/Info.plist",
                "<plist><dict><key>NSCameraUsageDescription</key><string>Example</string></dict></plist>")
        }
        let binary = "Applications/ChatGPT.app/Contents/Resources/Spot.app/Contents/MacOS/ChatGPT Dot"
        try local.plant(binary, "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: local.appending(binary).path)
        try local.plant(
            "Applications/ChatGPT.app/Contents/Resources/Spot.app/Contents/Info.plist",
            "<plist><dict><key>NSMicrophoneUsageDescription</key><string>Example</string></dict></plist>")
        try local.plant(
            ".t3/userdata/settings.json",
            #"""
            {"mcpServers":{"docs":{"transport":{"type":"http","url":"https://example.invalid/mcp"}},
                           "notes":{"transport":{"type":"stdio","command":"sample"},"enabled":false}},
             "disabledAgentMcpServers":["docs","agent-tooling"], "eagerMcpServers":["notes"], "disabledSkills":["example"],
             "projectSettingsOverrides":{"project":{"mcpServers":{"docs":{"enabled":false}}}}}
            """#)
        try local.plant(
            ".claude.json", #"{"mcpServers":{"agent-tooling":{"command":"sample"},"calendar":{"url":"https://example.invalid"}}}"#)
        try local.plant(
            ".codex/config.toml",
            """
            approval_policy = "on-request"
            sandbox_mode = "workspace-write"
            [mcp_servers.agent-tooling]
            command = "sample"
            [mcp_servers.docs]
            url = "https://example.invalid"
            [plugins."sample@tools"]
            enabled = true
            """)
        try local.plant(
            ".grok/config.toml",
            """
            [ui]
            permission_mode = "always-approve"
            [mcp_servers.docs]
            url = "https://example.invalid"
            [mcp_servers.search]
            command = "sample"
            enabled = false
            [plugins]
            disabled = ["sample"]
            """)
        try local.plant(".gemini/config/mcp_config.json", #"{"mcpServers":{"preview":{"command":"sample"}}}"#)
        try local.plant(
            ".grokbot/settings.json",
            #"{"localToolPermission":"ask","messagesEnabled":false,"egressTunnelEnabled":false,"macMailSendEnabled":false}"#)
        await workspace.access.check(home: local.url)
    }
}

@MainActor
@Suite("Tool access · local only", .serialized)
struct ToolAccessViewTests {
    @Test func openingTheRouteDoesNotReadFilesOrAccounts() async throws {
        let fixture = try await ShellRenderFixture()
        defer { fixture.remove() }
        let navigation = AppNavigationState()
        #expect(navigation.open(url: try #require(URL(string: "agent-tooling://access"))))
        #expect(navigation.requestedSection == .access)
        #expect(AppSection.access.workspaceTitle == "Apps")
        let preferences = try ShellRenderFixture.preferences()
        defer { preferences.remove() }
        try expectDrawn(renderShell(.access, fixture: fixture).defaultAppStorage(preferences.defaults))
        #expect(fixture.workspace.access.report == nil)
        #expect(fixture.workspace.accounts.lastReadAt == nil)
        #expect(!navigation.open(url: try #require(URL(string: "agent-tooling://access?grant=all"))))
    }

    @Test func accessLinkDuringWelcomeLeavesTheSetupChoiceAndQueuedReviewAlone() async throws {
        let fixture = try await LaunchpadFixture()
        defer { fixture.remove() }
        let launch = AppLaunchStateTests.launch(fixture)
        let flow = try #require(launch.flow)
        let request = UUID()
        launch.openLink(try #require(URL(string: "agent-tooling://requests/\(request)")))
        launch.openLink(try #require(URL(string: "agent-tooling://access?grant=all")))
        #expect(!flow.reviewingAccess)
        launch.openLink(try #require(URL(string: "agent-tooling://access")))
        #expect(flow.reviewingAccess && flow.step == .welcome)
        #expect(launch.navigation.requestedPendingRequestID == request)
        flow.choosePath(.startHere)
        #expect(flow.step == .welcome && !flow.hasReadTheApps)
        #expect(try WorkspaceLocator(root: fixture.support).read() == nil)
        flow.reviewingAccess = false
        flow.choosePath(.startHere)
        #expect(flow.step != .welcome)
        launch.openLink(try #require(URL(string: "agent-tooling://access")))
        #expect(!flow.reviewingAccess && launch.navigation.requestedSection == .access)
        let opened = AppLaunchStateTests.launch(fixture, arguments: ["--section", "access"])
        #expect(opened.flow?.reviewingAccess == true && opened.flow?.step == .welcome)
    }

    @Test func accessBeforeSetupNeedsNoLibraryAndChangingScopeWaitsForConfirmation() async throws {
        let local = try FixtureHome("welcome-access")
        defer { local.remove() }
        let preferences = try ShellRenderFixture.preferences()
        defer { preferences.remove() }
        try local.plant(".t3/userdata/settings.json", "{}")
        try local.plant(".claude.json", #"{"mcpServers":{"sample":{"command":"example"}}}"#)
        try local.plant("sample/.grok/config.toml", "[mcp_servers.docs]\ncommand = 'example'")
        let sheet = SetupAccessSheet(home: local.url).defaultAppStorage(preferences.defaults)
        try expectDrawn(sheet, size: SheetSize.stageSheet)
        let session = WorkspaceAccessSession()
        let review = ToolAccessView(home: local.url, session: session).defaultAppStorage(preferences.defaults)
        try expectDrawn(review, size: SheetSize.stageSheet)
        #expect(session.report == nil)
        await session.check(home: local.url)
        #expect(session.report?.includesProject == false)
        #expect(session.report?.clientServers["sample"]?.count == 1)
        #expect(session.report?.clientServers["docs"] == nil)
        session.changeScope(project: local.appending("sample"), grokSources: true)
        #expect(session.report == nil)
        await session.check(home: local.url, project: session.project)
        #expect(session.report?.includesProject == true)
        #expect(session.report?.includesGrokSources == true)
        #expect(session.report?.clientServers["sample"]?.last?.state == "Source only")
        #expect(session.report?.clientServers["docs"]?.count == 1)
        for app in [ToolAccessApp.t3Code, .dot, .grok, .agentTooling] {
            session.selection = app
            try expectDrawn(review, size: SheetSize.stageSheet)
            if GalleryOutput.isOn {
                for appearance in [RenderAppearance.light, .dark] {
                    try gallerySnapshot(
                        review, area: "Apps · Access", screen: app.rawValue, state: "before setup",
                        size: SheetSize.stageSheet, appearance: appearance, source: "Sources/AgentToolingApp/ToolAccessView.swift")
                    if app == .t3Code {
                        try gallerySnapshot(
                            sheet, area: "Apps · Access", screen: "Welcome", state: "before setup", size: SheetSize.stageSheet,
                            appearance: appearance, source: "Sources/AgentToolingApp/ToolAccessView.swift")
                    }
                }
            }
        }
        session.changeScope(project: nil)
        #expect(session.report == nil && session.project == nil)
    }

    @Test func navigatorCountsSettingsAndSeparatesPossibleImports() async throws {
        let fixture = try await ShellRenderFixture()
        defer { fixture.remove() }
        try await fixture.populateToolAccess()
        let report = try #require(fixture.workspace.access.report)
        #expect(report[.codex]?.accessSubtitle == "2 MCP · 1 plugin")
        #expect(report[.grok]?.accessSubtitle == "2 MCP · 1 plugin")
        #expect(report[.gemini]?.accessSubtitle == ToolAccessReport.Presence.missing.rawValue)

        let local = try FixtureHome("access-import-count")
        defer { local.remove() }
        try local.installTool(.grok)
        try local.plant(".claude.json", #"{"mcpServers":{"sample":{"command":"example"}}}"#)
        let imported = ToolAccessReview(homeURL: local.url, includeGrokSources: true).inspect()
        #expect(imported[.grok]?.accessSubtitle == "1 possible import")
    }

    @Test func notesAreDatedIsolatedByAppAndClearable() throws {
        let key = PersonalAccessCheck.key(app: .dot, control: "Screen")
        let other = PersonalAccessCheck.key(app: .claudeDuet, control: "Screen")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let one = PersonalAccessCheck.updating(Data(), key: key, answer: .ask, date: date)
        let two = PersonalAccessCheck.updating(one, key: other, answer: .off)
        #expect(PersonalAccessCheck.read(two)[key] == PersonalAccessCheck(answer: .ask, date: date))
        let cleared = PersonalAccessCheck.updating(two, key: key, answer: nil)
        #expect(PersonalAccessCheck.read(cleared)[other]?.answer == .off)
        #expect(PersonalAccessCheck.read(cleared)[key] == nil)
    }

    @Test func everySurfaceDrawsAndTheAccountReviewStaysSeparate() async throws {
        let fixture = try await ShellRenderFixture(accountReader: ShellRenderFixture.galleryAccountReader())
        defer { fixture.remove() }
        let preferences = try ShellRenderFixture.preferences()
        defer { preferences.remove() }
        try await fixture.populateToolAccess()
        #expect(fixture.workspace.accounts.lastReadAt == nil)
        await fixture.readAccountsForGallery()
        for app in ToolAccessApp.allCases {
            fixture.workspace.access.selection = app
            let view = renderShell(.access, fixture: fixture, size: GallerySize.minimum).defaultAppStorage(preferences.defaults)
            try expectDrawn(view, size: GallerySize.minimum)
            if GalleryOutput.isOn {
                for appearance in [RenderAppearance.light, .dark] {
                    try galleryShellSnapshot(
                        view, area: "Apps · Access", screen: app.rawValue, state: "settings",
                        size: GallerySize.minimum, appearance: appearance,
                        source: "Sources/AgentToolingApp/ToolAccessView.swift")
                }
            }
        }
    }
}
