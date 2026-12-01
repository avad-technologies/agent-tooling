import Foundation
import SQLite3
import Testing

@testable import AgentToolingApp

@MainActor
struct SettingsGeneralFailureTests {
    @Test func aFailedManualUpdateCheckIsVisibleInTheUpdatesCard() async throws {
        let fixture = try await ShellRenderFixture(readsLibrary: false)
        defer { fixture.remove() }
        // The device is still open, but its disposable library can no longer
        // be read. A manual check must explain why it compared nothing.
        var database: OpaquePointer?
        let status = sqlite3_open(fixture.store.databaseURL.path, &database)
        defer { sqlite3_close(database) }
        try #require(status == SQLITE_OK)
        try #require(sqlite3_exec(database, "DROP TABLE workspace_head", nil, nil, nil) == SQLITE_OK)
        await fixture.workspace.updates.check()
        let failure = try #require(fixture.workspace.updates.errorMessage)

        let elements = accessibilitySnapshot(SettingsGeneralView(workspace: fixture.workspace).updatesCard)
        let text = elements.flatMap { [$0.label, $0.value].compactMap { $0 } }.joined(separator: "\n")
        #expect(text.contains(failure))
    }
}
