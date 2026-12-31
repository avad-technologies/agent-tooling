import AgentToolingCore

extension LaunchpadCopy.Kit {
    /// Agent Tooling's own mark, as one image.
    static let markLabel = "Agent Tooling"
    /// The supported clients, before checking this Mac.
    static let placesLabel = "Supports \(LaunchpadCopy.list(ClientKind.allCases.map(\.rawValue))). Installation has not been checked."
    /// The two lists under each app's tile before the read.
    static let readsLabel = "Reads"
    static let runsLabel = "Runs"
}
