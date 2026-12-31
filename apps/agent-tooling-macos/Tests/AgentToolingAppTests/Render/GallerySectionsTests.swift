import Foundation
import SwiftUI
import Testing

@testable import AgentToolingApp
@testable import AgentToolingCore

/// Every section through the shell, at the default and minimum window sizes, in
/// light and dark. This is the backbone of the gallery: the screens a person
/// reaches from the sidebar, drawn the way a window would give them.
///
/// Enabled only when `AGENT_TOOLING_SCREEN_GALLERY` names an output folder, so a
/// normal `swift test` never renders any of it.
@Suite("Gallery · Sections", .serialized, .enabled(if: GalleryOutput.isOn))
@MainActor
struct GallerySectionsTests {
    /// The sidebar sections, with the area each belongs to and the `path:line`
    /// of the view the shell puts in its detail column.
    static let sections: [(section: AppSection, area: String, source: String)] = [
        (.overview, "Home", "Sources/AgentToolingApp/OverviewView.swift"),
        (.marketplace, "Discover", "Sources/AgentToolingApp/MarketplaceView.swift"),
        (.skills, "Library · Skills", "Sources/AgentToolingApp/SkillsView.swift"),
        (.plugins, "Library · Plugins", "Sources/AgentToolingApp/PluginsView.swift"),
        (.mcpServers, "Library · Connections", "Sources/AgentToolingApp/MCPServersView.swift"),
        (.presets, "Library · Presets", "Sources/AgentToolingApp/PresetsView.swift"),
        (.insights, "Insights", "Sources/AgentToolingApp/InsightsView.swift"),
        (.syncCenter, "Apps · Clients", "Sources/AgentToolingApp/Sections/ClientsSection.swift"),
        (.access, "Apps · Access", "Sources/AgentToolingApp/ToolAccessView.swift"),
        (.accounts, "Apps · Accounts", "Sources/AgentToolingApp/AccountsView.swift"),
        (.checkup, "Apps · Checkup", "Sources/AgentToolingApp/CheckupView.swift"),
        (.appSettings, "Apps · App settings", "Sources/AgentToolingApp/EffectiveSettingsView.swift"),
        (.health, "Apps · Health", "Sources/AgentToolingApp/HealthView.swift"),
        (.projects, "Projects", "Sources/AgentToolingApp/ProjectsView.swift"),
        (.activity, "Activity", "Sources/AgentToolingApp/Sections/ActivitySection.swift"),
        (.history, "History", "Sources/AgentToolingApp/Sections/HistorySection.swift"),
        (.settings, "Settings", "Sources/AgentToolingApp/SyncSettingsView.swift"),
        (.sync, "Sync", "Sources/AgentToolingApp/SyncSettingsView.swift"),
    ]

    /// A fixture populated past every screen's empty state, so the gallery
    /// shows real rows rather than empty lists.
    private func populated(for section: AppSection) async throws -> (ShellRenderFixture, RenderPreferences) {
        // Accounts and Checkup read from sessions the default offline fixture
        // leaves empty, so each is built with the gallery's scripted reader or
        // kept checkup. Every other section reads from a session the shared
        // fixture already wires, so it takes the plain fixture.
        let fixture: ShellRenderFixture
        switch section {
        case .accounts, .access:
            fixture = try await ShellRenderFixture(
                accountReader: ShellRenderFixture.galleryAccountReader())
        case .checkup:
            fixture = try await ShellRenderFixture(
                setupServices: ShellRenderFixture.galleryCheckupServices())
        default:
            fixture = try await ShellRenderFixture()
        }
        let preferences = try ShellRenderFixture.preferences()
        await fixture.populateForGallery()
        return (fixture, preferences)
    }

    /// Reads the sessions a screen loads before it is captured, so a screen is
    /// never shot on its first loading frame. Accounts reads its scripted
    /// accounts; every section refreshes the sessions the shared fixture wires.
    private func prepare(_ fixture: ShellRenderFixture, for section: AppSection) async throws {
        await fixture.refreshForGallery()
        if section == .accounts || section == .access { await fixture.readAccountsForGallery() }
        if section == .access { try await fixture.populateToolAccess() }
    }

    @Test func everySectionAtStandardSizeLightAndDark() async throws {
        for entry in Self.sections {
            let (fixture, preferences) = try await populated(for: entry.section)
            defer {
                fixture.remove()
                preferences.remove()
            }
            try await prepare(fixture, for: entry.section)
            for appearance in [RenderAppearance.light, .dark] {
                try galleryShellSnapshot(
                    renderShell(entry.section, fixture: fixture, size: GallerySize.standard)
                        .environment(\.skillContentService, StubSkillContentService())
                        .environment(\.operationReceiptReader, StubOperationReceiptReader(receipts: [ShellRenderFixture.receipt()]))
                        .defaultAppStorage(preferences.defaults),
                    area: entry.area, screen: entry.section.navigationTitle, state: Self.state(for: entry.section),
                    size: GallerySize.standard, appearance: appearance, source: entry.source)
            }
        }
    }

    @Test func everySectionAtMinimumSizeLight() async throws {
        for entry in Self.sections {
            let (fixture, preferences) = try await populated(for: entry.section)
            defer {
                fixture.remove()
                preferences.remove()
            }
            try await prepare(fixture, for: entry.section)
            try galleryShellSnapshot(
                renderShell(entry.section, fixture: fixture, size: GallerySize.minimum)
                    .environment(\.skillContentService, StubSkillContentService())
                    .environment(\.operationReceiptReader, StubOperationReceiptReader(receipts: [ShellRenderFixture.receipt()]))
                    .defaultAppStorage(preferences.defaults),
                area: entry.area, screen: entry.section.navigationTitle, state: Self.state(for: entry.section),
                size: GallerySize.minimum, appearance: .light, source: entry.source)
        }
    }

    /// The state label a section's shell image carries. Health reads its
    /// listing through a command runner the launch wiring builds for real and
    /// does not let a test replace, so the shell Health screen can only show
    /// its "nothing checked yet" state; it is labelled honestly here, and the
    /// scripted listing is drawn from `HealthView` directly in
    /// `GalleryMoreSurfacesTests`. The generic fixture has no operation
    /// receipts and leaves History's restore preview unselected. App Settings
    /// starts a new asynchronous read on mount; its populated rows are captured
    /// separately by `GalleryRegressionScreensTests` after bounded settling.
    static func state(for section: AppSection) -> String {
        switch section {
        case .health: "unchecked"
        case .appSettings: "reading-settings"
        case .activity: "no-receipts"
        case .history: "list-unselected"
        default: "populated"
        }
    }

    /// The empty and first-run states a reviewer should see distinctly from the
    /// populated screen: a library nothing has been assigned in yet, Discover
    /// with every catalog failed, and an empty projects list.
    @Test func distinctEmptyStates() async throws {
        // A library nothing has been assigned in, as a Mac's first run leaves
        // it: Skills opens straight onto its rows.
        let unassignedFixture = try await ShellRenderFixture()
        defer { unassignedFixture.remove() }
        let unassignedPreferences = try ShellRenderFixture.preferences()
        defer { unassignedPreferences.remove() }
        try galleryShellSnapshot(
            renderShell(.skills, fixture: unassignedFixture, size: GallerySize.standard)
                .environment(\.skillContentService, StubSkillContentService())
                .defaultAppStorage(unassignedPreferences.defaults),
            area: "Library · Skills", screen: "Library", state: "nothing-assigned",
            source: "Sources/AgentToolingApp/Sections/SkillsSection.swift")

        // Discover with nothing to show because every catalog failed.
        let brokenFixture = try await ShellRenderFixture(
            marketplaceProviders: [StubMarketplaceProvider(displayName: "Broken catalog", fails: true)])
        defer { brokenFixture.remove() }
        await brokenFixture.workspace.marketplace.refresh()
        try galleryShellSnapshot(
            renderShell(.marketplace, fixture: brokenFixture, size: GallerySize.standard),
            area: "Discover", screen: "Discover", state: "every-catalog-failed",
            source: "Sources/AgentToolingApp/MarketplaceView.swift")
    }
}
