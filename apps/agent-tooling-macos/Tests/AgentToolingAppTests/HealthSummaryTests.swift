import Testing

@testable import AgentToolingApp
@testable import AgentToolingCore

@MainActor
struct HealthSummaryTests {
    @Test func unavailableClientsAreNeverReportedAsConnected() {
        let unavailable = ConnectionHealthClientResult(client: .codex, entries: [], unavailableReason: "Tool not found.")
        #expect(WorkspaceHealthSession.statusSummary(for: [unavailable]) == "1 app could not be checked")
        #expect(
            WorkspaceHealthSession.statusSummary(for: [result([.connected]), unavailable])
                == "1 connected · 1 app could not be checked")
        #expect(
            WorkspaceHealthSession.statusSummary(for: [result([], unavailable: true), unavailable])
                == "2 apps could not be checked")
    }

    @Test func emptyListingsAndNoManagedClientsAreDistinct() {
        #expect(WorkspaceHealthSession.statusSummary(for: []) == "no managed apps to check")
        #expect(WorkspaceHealthSession.statusSummary(for: [result([])]) == "no connections found")
    }

    @Test func onlyACompleteConnectedReportGetsTheSuccessClaim() {
        #expect(WorkspaceHealthSession.statusSummary(for: [result([.connected, .connected])]) == "everything is connected")
        #expect(WorkspaceHealthSession.statusSummary(for: [result([.disabled])]) == "1 disabled")
        #expect(WorkspaceHealthSession.statusSummary(for: [result([.notConfigured])]) == "1 not configured")
        #expect(
            WorkspaceHealthSession.statusSummary(for: [result([.connected, .disabled, .notConfigured])])
                == "1 connected · 1 disabled · 1 not configured")
    }

    @Test(arguments: [
        ConnectionHealthStatus.needsAuthentication, .failed(detail: "Unavailable"), .pendingApproval,
        .unknown(rawText: "Not reported"),
    ])
    func aConnectionThatIsNotVerifiedStillNeedsAttention(_ status: ConnectionHealthStatus) {
        #expect(WorkspaceHealthSession.statusSummary(for: [result([status])]) == "1 needs attention")
        #expect(
            WorkspaceHealthSession.statusSummary(for: [result([status, status])]) == "2 need attention")
    }

    private func result(_ statuses: [ConnectionHealthStatus], unavailable: Bool = false) -> ConnectionHealthClientResult {
        .init(
            client: .claude,
            entries: statuses.enumerated().map { index, status in
                .init(
                    client: .claude, name: "connection-\(index)", displayName: "Connection \(index)", source: .user,
                    status: status, summary: "", rawLine: "")
            },
            unavailableReason: unavailable ? "Tool not found." : nil)
    }
}
