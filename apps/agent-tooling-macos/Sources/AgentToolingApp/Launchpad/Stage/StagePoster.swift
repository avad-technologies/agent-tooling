import AgentToolingCore
import SwiftUI

/// The poster Before you start and Welcome open on: no well, the stage ground
/// itself, with Agent Tooling's mark above one place per coding client.
///
/// Neutral symbols identify the supported apps without showing badges or
/// claiming a detection. The next screen keeps the same column for each.
struct StagePoster: View {
    /// Slide the mark's knobs in, and fade the places in after them.
    var animates = false
    @Environment(\.stageMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    var body: some View {
        let moving = animates && motion.resolved(reduceMotion: reduceMotion).animatesDetails
        ZStack(alignment: .top) {
            AgentToolingMark(size: Size.heroMark, animatesKnobs: animates)
                .offset(y: StageLayout.Poster.markTop)
            HStack(spacing: StageLayout.Well.columnGap) {
                ForEach(Array(ClientKind.allCases.enumerated()), id: \.element) { index, client in
                    VStack(spacing: Space.sm) {
                        StageAgentTile(client: client, state: .place)
                        Text(client.rawValue).font(AgentFont.captionMedium).foregroundStyle(.secondary)
                    }
                    .frame(width: StageLayout.Well.column)
                    .opacity(moving && !arrived ? 0 : 1)
                    .animation(
                        AgentMotion.selection.delay(
                            AgentMotion.knobDelays[0] + AgentMotion.revealStagger * Double(index)),
                        value: arrived)
                }
            }
            .padding(.top, StageLayout.Poster.placesTop)
            .padding(.horizontal, StageLayout.Well.columnInset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LaunchpadCopy.Kit.placesLabel)
            .accessibilityAddTraits(.isImage)
        }
        .frame(maxWidth: .infinity)
        .frame(height: StageLayout.Poster.height, alignment: .top)
        .onAppear { arrived = true }
    }
}
