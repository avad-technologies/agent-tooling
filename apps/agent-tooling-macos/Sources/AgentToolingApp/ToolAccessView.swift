import AgentToolingCore
import AppKit
import SwiftUI

/// First-run access does not need a workspace, a catalog or account readers.
/// Closing its sheet discards the report without choosing a setup path.
struct SetupAccessSheet: View {
    let home: URL
    @State private var session = WorkspaceAccessSession()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ToolAccessView(home: home, session: session)
            Divider()
            HStack {
                Text("You can review access without starting or joining a library.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, WorkspaceLayout.pageInset)
            .padding(.vertical, Space.md)
        }
        .sheetSize(SheetSize.stageSheet)
    }
}

struct ToolAccessView: View {
    private let workspace: WorkspaceLaunch.Workspace?
    private let home: URL
    private let session: WorkspaceAccessSession

    init(workspace: WorkspaceLaunch.Workspace) {
        self.workspace = workspace
        home = workspace.homeRoot
        session = workspace.access
    }

    init(home: URL, session: WorkspaceAccessSession) {
        workspace = nil
        self.home = home
        self.session = session
    }

    @AppStorage("toolAccessT3Home") private var t3Path = ""
    @AppStorage("toolAccessManagedOnly") private var managedOnly = true
    @State private var searches: [ToolAccessApp: String] = [:]
    @State private var presentingScope = false
    @State private var scopeError: String?

    private var app: ToolAccessApp { session.selection }
    private var t3Home: URL {
        t3Path.isEmpty ? ToolAccessReview.defaultT3Home(homeURL: home) : URL(filePath: t3Path)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar(title: "Tool access", context: context) {
                Button {
                    presentingScope.toggle()
                } label: {
                    Label(session.project == nil ? "Scope" : "User + project", systemImage: "folder")
                }
                .secondaryActionStyle()
                .disabled(session.isChecking)
                .popover(isPresented: $presentingScope, arrowEdge: .bottom) { scopeOptions }
                Button {
                    check()
                } label: {
                    Label(session.isChecking ? "Checking…" : "Check this Mac", systemImage: "arrow.clockwise")
                }
                .primaryActionStyle()
                .help("Read local settings and check for apps. Runs no commands and makes no account requests.")
                .disabled(session.isChecking)
            }
            HStack(spacing: 0) {
                navigator
                Divider()
                ScrollView {
                    ToolAccessDetail(workspace: workspace, session: session, query: query(for: app)) { client, name in
                        searches[client] = name
                        session.selection = client
                    }
                    .padding(WorkspaceLayout.pageInset)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .id(app)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert("Choose a different folder", isPresented: Binding(get: { scopeError != nil }, set: { if !$0 { scopeError = nil } })) {
            Button("OK") { scopeError = nil }
        } message: {
            Text(scopeError ?? "")
        }
    }

    private func query(for app: ToolAccessApp) -> Binding<String> {
        Binding(get: { searches[app, default: ""] }, set: { searches[app] = $0 })
    }

    private var context: String {
        guard let report = session.report else {
            return workspace != nil && managedOnly
                ? "T3 Code, companion apps and managed coding apps"
                : "T3 Code, companion apps and all coding apps"
        }
        let scope = report.includesProject ? "User and selected project" : "User settings"
        return "\(scope) · Checked \(SnapshotTime.compact(report.checkedAt))"
    }

    private var navigator: some View {
        List(selection: Binding<ToolAccessApp?>(get: { app }, set: { if let value = $0 { session.selection = value } })) {
            appGroup("Tool sources", [.t3Code, .agentTooling])
            appGroup("Companion apps", [.claudeDuet, .grokBot, .dot, .geminiApp, .antigravityApp])
            appGroup("Coding apps", ToolAccessApp.allCases.filter { $0.client != nil })
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("Apps and tool sources")
        .frame(width: AccessLayout.navigator)
        .paneMaterial()
    }

    private func appGroup(_ title: String, _ apps: [ToolAccessApp]) -> some View {
        Section(title) {
            ForEach(apps) { item in
                let result = session.report?[item]
                let needsReview = result?.entries.contains(where: \.warrantsReview) == true
                HStack(spacing: Space.md) {
                    Image(systemName: item.accessSymbol)
                        .frame(width: AccessLayout.symbolColumn)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(item.rawValue).font(AgentFont.bodyMedium)
                        if let report = session.report {
                            Text(report[item]?.accessSubtitle ?? "Outside scope")
                                .font(AgentFont.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if needsReview || result?.incomplete == true {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(AgentTheme.warning)
                            .accessibilityLabel(needsReview ? "Review access" : "Partial check")
                    }
                }
                .frame(minHeight: session.report == nil ? AccessLayout.recordRow : AccessLayout.appRow)
                .listRowInsets(EdgeInsets(top: 0, leading: Space.md, bottom: 0, trailing: Space.md))
                .listRowSeparator(.hidden)
                .contentShape(Rectangle())
                .tag(item)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var scopeOptions: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("What to check").font(AgentFont.title)
            Text(
                "Choose the scope, then select Check this Mac. The check reads local app declarations and settings. It makes no account requests."
            )
            .font(AgentFont.body).wrapsLines()
            if workspace != nil {
                Toggle(
                    "Only managed coding apps",
                    isOn: Binding(
                        get: { managedOnly },
                        set: { enabled in
                            managedOnly = enabled
                            changeScope(project: session.project)
                        }))
            }
            if !managedOnly || workspace?.device.managedClients.contains(.grok) != false {
                Toggle(
                    "Include Grok’s Claude and Cursor sources",
                    isOn: Binding(
                        get: { session.includeGrokSources },
                        set: { changeScope(project: session.project, grokSources: $0) }))
                Text("Checks Claude and Cursor MCP files for possible sources on this Mac and in the selected project.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            }
            Divider()
            Text("T3 Code home").font(AgentFont.heading)
            Text(PathDisplay.abbreviatingHome(t3Home.path, home: home))
                .font(AgentFont.mono).textSelection(.enabled).wrapsLines()
            HStack {
                Button("Choose T3 folder…") {
                    chooseDirectory { url in
                        guard FileManager.default.fileExists(atPath: url.appending(path: "userdata").path) else {
                            scopeError = "Select the T3 home folder that contains userdata."
                            return
                        }
                        t3Path = url.path
                        changeScope(project: session.project)
                    }
                }
                if !t3Path.isEmpty {
                    Button("Reset") {
                        t3Path = ""
                        changeScope(project: session.project)
                    }
                }
            }
            Text("Choose the folder that contains userdata. T3 project overrides appear separately by number.")
                .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            Divider()
            Text("Coding app project").font(AgentFont.heading)
            if let project = session.project {
                Text(PathDisplay.abbreviatingHome(project.path, home: home))
                    .font(AgentFont.mono).textSelection(.enabled).wrapsLines()
            }
            HStack {
                Button("Choose folder…") {
                    chooseDirectory { url in
                        guard ProjectDiscovery.isEligibleProjectRoot(url, homeURL: home) else {
                            scopeError = "Choose one project folder. Your home folder is already part of the user check."
                            return
                        }
                        changeScope(project: url)
                    }
                }
                if session.project != nil { Button("Clear") { changeScope(project: nil) } }
            }
            Text("Checks known settings files in this folder only. The folder stays out of the shared library.")
                .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
        }
        .padding(WorkspaceLayout.paneInset)
        .frame(width: Size.fieldStandard)
    }

    private func chooseDirectory(perform: (URL) -> Void) {
        presentingScope = false
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Use folder"
        panel.directoryURL = home
        if panel.runModal() == .OK, let url = panel.url {
            guard url.standardizedFileURL.path != "/" else {
                scopeError = "Select a folder inside this volume."
                return
            }
            perform(url.standardizedFileURL)
        }
    }

    private func changeScope(project: URL?, grokSources: Bool? = nil) {
        searches = [:]
        session.changeScope(project: project, grokSources: grokSources)
    }

    private func check() {
        presentingScope = false
        let clients = managedOnly ? (workspace?.device.managedClients ?? ClientKind.allCases) : ClientKind.allCases
        let folder = t3Home
        let project = session.project
        Task { await session.check(home: home, t3Home: folder, project: project, clients: Set(clients)) }
    }
}

private struct ToolAccessDetail: View {
    let workspace: WorkspaceLaunch.Workspace?
    let session: WorkspaceAccessSession
    @Binding var query: String
    let selectServer: (ToolAccessApp, String) -> Void
    @Environment(\.workspaceNavigate) private var navigate
    private var app: ToolAccessApp { session.selection }
    private var report: ToolAccessReport? { session.report }
    private var finding: ToolAccessReport.Finding? { report?[app] }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            heading
            if report == nil {
                AccessIntroduction(offersManagedScope: workspace != nil)
            } else if finding == nil {
                Text("To check this app, turn off Only managed coding apps in Scope, then choose Check this Mac.")
                    .font(AgentFont.body).wrapsLines()
            }
            if let finding {
                if finding.incomplete {
                    AttentionBanner(
                        title: "Partial check",
                        message: "Some settings were unreadable or unsupported. Check the original app before relying on these results.")
                }
                if finding.entries.contains(where: \.warrantsReview) {
                    Label(
                        app == .grokBot
                            ? "Review local actions in Grok Bot and confirm which computer and apps your Bot can use."
                            : "Broad access is configured. Check approval and sandbox settings before opening an unfamiliar project.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(AgentFont.bodyMedium).wrapsLines()
                }
                if app == .t3Code, let report {
                    T3AccessComparison(report: report, finding: finding, query: $query, selectServer: selectServer)
                } else if !finding.entries.isEmpty || app.client != nil {
                    if finding.entries.contains(where: { $0.kind == .possibleServer }) {
                        Text(
                            "“Source only” means the server was found in another app’s settings. Confirm imports in Grok."
                        )
                        .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                    }
                    AccessEntries(finding: finding, query: $query)
                }
            }
            if let finding, !finding.privacyDeclarations.isEmpty {
                AppPrivacyRequests(declarations: finding.privacyDeclarations)
            }
            if app == .agentTooling, workspace != nil {
                Button("Review connections") { navigate(.mcpServers) }.buttonStyle(.link)
            }
            if let workspace, let client = app.client, finding != nil {
                AccessLastScan(client: client, device: workspace.device)
            }
            if let workspace, let provider = app.account {
                AccessAccountContext(provider: provider, observation: workspace.accounts.observation(provider))
            }
            if !app.checks.isEmpty { PersonalAccessChecks(app: app) }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Label(app.rawValue, systemImage: app.accessSymbol).font(AgentFont.titleLarge)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let guide = app.accessGuide {
                    Link(destination: guide) {
                        Label("Guide", systemImage: "arrow.up.right")
                    }.font(AgentFont.captionMedium)
                }
            }
            Text(app.accessSummary).font(AgentFont.body).foregroundStyle(.secondary).wrapsLines()
            if let finding, app != .agentTooling {
                let count = finding.filesRead
                Text(
                    count == 0
                        ? finding.presence.rawValue
                        : "\(finding.presence.rawValue) · Read \(CountNoun("file").phrase(count))"
                )
                .font(AgentFont.captionMedium)
                .foregroundStyle(.secondary)
                if app == .grokBot || app == .antigravityApp {
                    Text("Saved preferences only. Account policy and macOS can further restrict access.")
                        .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                }
            }
        }
    }
}
