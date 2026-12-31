import AgentToolingCore
import SwiftUI

struct AccessIntroduction: View {
    let offersManagedScope: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("What the check covers").font(AgentFont.heading).accessibilityAddTraits(.isHeader)
            note(
                "folder",
                offersManagedScope
                    ? "Select Scope to choose a T3 home, include one project or check coding apps outside your managed list."
                    : "Select Scope to choose a T3 home or include a project. The check covers all six coding apps.")
            note(
                "doc.text.magnifyingglass",
                "Check this Mac reads saved tool settings and the privacy requests declared by installed apps. It runs no commands and contacts no accounts."
            )
            note("checklist", "Verify active connections and macOS permissions in the original app. You can record your own checks here.")
        }
        .padding(WorkspaceLayout.paneInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .standardPanel()
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: symbol).frame(width: AccessLayout.symbolColumn).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text).font(AgentFont.body).wrapsLines()
        }
    }
}

struct AppPrivacyRequests: View {
    let declarations: [ToolAccessReport.PrivacyDeclaration]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Declared privacy requests").font(AgentFont.heading).accessibilityAddTraits(.isHeader)
            Text(
                "The app declares these categories. Some apply to other platforms. Check actual grants in Privacy & Security. Some permissions have no declaration."
            )
            .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            ForEach(declarations, id: \.component) { declaration in
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    Text(declaration.component).font(AgentFont.bodyMedium).wrapsLines()
                        .frame(width: AccessLayout.control, alignment: .leading)
                    Text(declaration.categories.joined(separator: ", ")).font(AgentFont.body)
                        .textSelection(.enabled).wrapsLines().frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A native switch applies inside T3 sessions. Keep the source app's
/// own state visible beside it even when the two disagree.
struct T3AccessComparison: View {
    let report: ToolAccessReport
    let finding: ToolAccessReport.Finding
    @Binding var query: String
    let selectServer: (ToolAccessApp, String) -> Void

    var body: some View {
        let sources = report.clientServers
        let skip = Set(finding.entries.filter { $0.kind == .agentSwitch && $0.value == "Off in T3" }.map(\.name))
        let names = sources.keys.sorted().filter { name in
            matches(name, query) || (skip.contains(name) && matches("Off in T3", query))
                || sources[name, default: []].contains { matches($0.app.rawValue, query) || matches($0.state, query) }
        }
        let managed = Set(finding.entries.filter { $0.kind == .server }.map(\.name))
        let entries = finding.entries.filter { $0.matches(query) }
        let servers = entries.filter { $0.kind == .server }
        let switches = entries.filter { $0.kind == .agentSwitch }
        let skills = entries.filter { $0.kind == .skill }
        VStack(alignment: .leading, spacing: Space.lg) {
            InventorySearchField(placeholder: "Search servers, skills and apps", text: $query)
            AccessHeading(title: "MCP servers in T3 Code", count: finding.filesRead > 0 && !finding.incomplete ? servers.count : nil)
            if servers.isEmpty {
                Text(emptyMessage).font(AgentFont.body).foregroundStyle(.secondary).wrapsLines()
            } else {
                AccessEntryList(entries: servers)
            }
            if !switches.isEmpty {
                AccessHeading(title: "Agent server switches in T3", count: switches.count)
                AccessEntryList(entries: switches)
                Text(
                    "These switches work by name in supported agent sessions. A T3 definition in any project takes priority over a saved off switch."
                )
                .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            }
            if !skills.isEmpty {
                AccessHeading(title: "T3 Code skill switches", count: skills.count)
                AccessEntryList(entries: skills)
                Text("Skill hiding depends on the agent. Some agents can still use hidden skills.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            }
            Divider().padding(.vertical, Space.xs)
            AccessHeading(title: "MCP servers in coding app settings", count: names.count)
            if report.includesGrokSources, report[.grok]?.entries.contains(where: { $0.kind == .possibleServer }) == true {
                Text("“Source only” marks a possible Grok import. Run `grok inspect` to check what Grok loaded.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            }
            if names.isEmpty {
                Text(query.isEmpty ? "No entries in the checked app files." : "No matching server or app.")
                    .font(AgentFont.body).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(names, id: \.self) { name in
                        let apps = sources[name, default: []]
                        let sameName = managed.contains(name)
                        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                            Text(name).font(AgentFont.monoBody).textSelection(.enabled).wrapsLines()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: Space.sm) {
                                ForEach(apps) { source in
                                    Button {
                                        selectServer(source.app, name)
                                    } label: {
                                        HStack(spacing: Space.sm) {
                                            Text(source.app.rawValue).font(AgentFont.bodyMedium).wrapsLines()
                                            Text(source.state).font(AgentFont.caption).foregroundStyle(.secondary)
                                            Image(systemName: "chevron.right").font(AgentFont.caption).foregroundStyle(.secondary)
                                                .accessibilityHidden(true)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Show \(name) in \(source.app.rawValue) settings")
                                    .accessibilityLabel("\(name) in \(source.app.rawValue), \(source.state)")
                                }
                            }
                            .padding(.vertical, Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Group {
                                if skip.contains(name) {
                                    Label("Off in T3", systemImage: "pause.circle")
                                        .font(AgentFont.captionMedium)
                                        .help("T3 asks supported agents to skip this name. The app’s own settings are unchanged.")
                                } else if sameName {
                                    Label("Same name", systemImage: "square.on.square")
                                        .font(AgentFont.captionMedium)
                                        .help("Also defined in T3 Code. Check both definitions before enabling them.")
                                } else {
                                    Color.clear.frame(height: 0).accessibilityHidden(true)
                                }
                            }
                            .frame(width: AccessLayout.control, alignment: .trailing)
                        }
                        .frame(minHeight: AccessLayout.recordRow)
                        .accessibilityElement(children: .contain)
                        .hairlineBottom()
                    }
                }
            }
            if !names.isEmpty {
                Text("Select an app to review its settings. Confirm the destination and sign-in in each app, even when names match.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                if names.contains(where: { name in sources[name, default: []].contains { $0.state == "Mixed" } }) {
                    Text("“Mixed” means scopes or extensions have different switches for the same name.")
                        .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                }
            }
        }
    }

    private var emptyMessage: String {
        if finding.incomplete { return "The check could not confirm the T3 settings." }
        if finding.filesRead == 0 { return "No T3 settings file found. Choose the T3 home folder under Scope." }
        if !query.isEmpty { return "No matching T3 server." }
        return "T3 has no server definitions here. Agents can still use servers from their own settings."
    }
}

struct AccessEntries: View {
    let finding: ToolAccessReport.Finding
    @Binding var query: String

    var body: some View {
        let entries = finding.entries.filter { $0.matches(query) }
        VStack(alignment: .leading, spacing: Space.md) {
            if finding.entries.count > 6 || !query.isEmpty {
                InventorySearchField(placeholder: "Search tools and rules", text: $query)
            }
            AccessHeading(
                title: finding.app == .agentTooling ? "Bundled MCP tools" : "Saved settings",
                count: finding.incomplete ? nil : entries.count)
            if entries.isEmpty {
                Text(emptyMessage).font(AgentFont.body).foregroundStyle(.secondary).wrapsLines()
            } else {
                AccessEntryList(entries: entries)
            }
        }
    }

    private var emptyMessage: String {
        if !query.isEmpty { return "No matching entries." }
        if finding.incomplete { return "The check could not confirm these settings." }
        if finding.filesRead == 0 { return "No settings file found in the checked locations." }
        return "No supported tool or permission entries in the checked files. The app can still use built-in and account tools."
    }
}

private func matches(_ text: String, _ query: String) -> Bool {
    query.isEmpty || text.localizedCaseInsensitiveContains(query)
}

private extension ToolAccessReport.Entry {
    func matches(_ query: String) -> Bool {
        query.isEmpty
            || [kind.rawValue, name, value, scope, transport ?? "", startup?.rawValue ?? ""].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
    }

    var detail: String {
        let mode: String
        switch transport {
        case "streamable_http", "streamable-http", "http": mode = "HTTP"
        case "sse": mode = "SSE"
        case "stdio": mode = "stdio"
        default: return scope
        }
        return [scope, mode, startup?.rawValue].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct AccessHeading: View {
    let title: String
    let count: Int?

    var body: some View {
        HStack(spacing: Space.sm) {
            Text(title).font(AgentFont.heading).wrapsLines()
            if let count { Text("(\(count))").font(AgentFont.body).foregroundStyle(.secondary).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct AccessEntryList: View {
    let entries: [ToolAccessReport.Entry]

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                let tool = entry.kind == .request || entry.kind == .lookup
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    Text(entry.kind.rawValue)
                        .font(AgentFont.captionMedium).foregroundStyle(.secondary)
                        .frame(width: AccessLayout.kind, alignment: .leading)
                    Text(entry.name)
                        .font(entry.kind == .permission ? AgentFont.body : AgentFont.monoBody)
                        .textSelection(.enabled).wrapsLines()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !tool {
                        Text(entry.detail).font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                    }
                    HStack(spacing: Space.xs) {
                        if entry.warrantsReview {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(AgentTheme.warning).accessibilityLabel("Review access")
                        }
                        Text(entry.value).font(tool ? AgentFont.caption : AgentFont.bodyMedium).wrapsLines()
                    }
                    .frame(maxWidth: tool ? .infinity : AccessLayout.value, alignment: .trailing)
                }
                .padding(.vertical, Space.xs)
                .frame(minHeight: AccessLayout.recordRow)
                .accessibilityElement(children: .combine)
                .hairlineBottom()
            }
        }
    }
}

struct AccessLastScan: View {
    let client: ClientKind
    let device: WorkspaceDeviceSession
    @Environment(\.workspaceNavigate) private var navigate

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let scan = device.observations.first(where: { $0.surface == client.defaultSurface }) {
                Text("Last app scan · \(SnapshotTime.compact(scan.lastScannedAt))")
                    .font(AgentFont.heading).accessibilityAddTraits(.isHeader)
                Text("Includes items reported by the app and its plugins. Availability can change between sessions.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                items("MCP servers", names: scan.discoveredMCPServers)
                items("Plugins", names: scan.discoveredPlugins)
                items("Skills", names: scan.discoveredSkills)
            } else {
                Text("Check managed apps in Clients for a scan of skills, extensions and plugin tools.")
                    .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            }
            Button("View managed apps") { navigate(.syncCenter) }.buttonStyle(.link)
        }
    }

    private func items(_ title: String, names: [String]) -> some View {
        DisclosureGroup("\(title) · \(names.count)") {
            if !names.isEmpty {
                Text(names.sorted().joined(separator: ", ")).font(AgentFont.mono)
                    .textSelection(.enabled).wrapsLines()
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Space.sm)
            }
        }.disabled(names.isEmpty)
    }
}

struct AccessAccountContext: View {
    let provider: AccountProvider
    let observation: AccountObservation?
    @Environment(\.workspaceNavigate) private var navigate

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Related \(provider.accountName) account").font(AgentFont.heading).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("View accounts") { navigate(.accounts) }.buttonStyle(.link)
                    .help("Accounts may ask Claude Code or Codex to check connections.")
            }
            if let observation, observation.contentsRead && observation.unavailableReason == nil {
                let items = observation.items.filter { $0.kind != .skill }
                Text(
                    "Reported by \(provider.client.rawValue) \(SnapshotTime.compact(observation.observedAt)). Confirm each app’s permissions separately."
                )
                .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
                if items.isEmpty {
                    Text("No account tools reported in this check.").font(AgentFont.body)
                } else {
                    DisclosureGroup("Account tools · \(items.count)") {
                        ForEach(items) { item in
                            LabeledContent(item.name, value: item.state.label)
                                .font(AgentFont.body).padding(.vertical, Space.xs)
                        }
                    }
                }
            } else {
                Text("Accounts can check what \(provider.client.rawValue) sees. That list alone cannot confirm companion access.")
                    .font(AgentFont.body).foregroundStyle(.secondary).wrapsLines()
            }
        }
    }
}

struct PersonalAccessChecks: View {
    let app: ToolAccessApp
    @AppStorage("toolAccessChecks") private var data = Data()

    var body: some View {
        let checks = PersonalAccessCheck.read(data)
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Your checks").font(AgentFont.heading).accessibilityAddTraits(.isHeader)
                Spacer()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                    Link("Privacy & Security", destination: url)
                }
            }
            Text(
                "Record what you verified for this account on this Mac. These notes stay here and never change permissions. Recheck after switching accounts."
            )
            .font(AgentFont.caption).foregroundStyle(.secondary).wrapsLines()
            VStack(spacing: 0) {
                ForEach(app.checks, id: \.self) { control in
                    let key = PersonalAccessCheck.key(app: app, control: control)
                    let check = checks[key]
                    HStack {
                        Text(control).font(AgentFont.body).wrapsLines()
                        Spacer()
                        if let check {
                            Text(check.date.formatted(date: .abbreviated, time: .omitted))
                                .font(AgentFont.caption).foregroundStyle(.secondary)
                        }
                        Menu(check?.answer.rawValue ?? "Unchecked") {
                            ForEach(PersonalAccessCheck.Answer.allCases, id: \.self) { answer in
                                Button(answer.rawValue) { data = PersonalAccessCheck.updating(data, key: key, answer: answer) }
                            }
                            if check != nil {
                                Divider()
                                Button("Clear check") { data = PersonalAccessCheck.updating(data, key: key, answer: nil) }
                            }
                        }
                        .frame(width: AccessLayout.control)
                        .accessibilityLabel("\(control) · \(check?.answer.rawValue ?? "Unchecked")")
                        .help("Record a check on this Mac. This does not change access.")
                    }
                    .frame(minHeight: AccessLayout.recordRow).hairlineBottom()
                }
            }
        }
    }
}
