import SwiftUI

/// The Laps tab: every agent session as a lap, measured and private.
struct IslandLapsPage: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            IslandPageTemplate(
                icon: "flag.checkered",
                iconTint: DroppyUI.mint,
                title: "Laps",
                subtitle: "",
                card: { LapsView(now: context.date) }
            )
            .orb(.idle)
            .tag("Measured", tint: Color(hex: "#9DB6FF"))
        }
    }
}
