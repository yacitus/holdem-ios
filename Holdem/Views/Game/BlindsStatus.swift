import SwiftUI

/// The hand number and blinds, for the game screen's status bar, with the
/// time left before the blinds double underneath. The blinds flash when they
/// go up.
struct BlindsStatus: View {
    let table: TableState
    /// Bumped when the blinds go up, to flash them.
    @State private var flashes = 0

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let hand = table.handNumber {
                HStack(spacing: 0) {
                    Text("Hand \(hand) · ")
                    blinds
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            countdown
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .onChange(of: table.bigBlind) { old, new in
            if old > 0 && new > old { flashes += 1 }
        }
    }

    /// "Blinds 10/20", flashing three times in yellow when they go up.
    private var blinds: some View {
        Text("Blinds \(table.smallBlind)/\(table.bigBlind)")
            .phaseAnimator([false, true, false, true, false, true], trigger: flashes) { content, lit in
                content
                    .foregroundStyle(lit ? Color.black : Color.secondary)
                    .background(Capsule().fill(Color.yellow.opacity(lit ? 1 : 0)).padding(.horizontal, -4))
                    .scaleEffect(lit ? 1.15 : 1, anchor: .trailing)
            } animation: { _ in
                .easeInOut(duration: 0.3)
            }
            .accessibilityLabel("Blinds \(table.smallBlind) and \(table.bigBlind)")
    }

    @ViewBuilder private var countdown: some View {
        if let next = table.nextBlinds {
            Text("\(next.small)/\(next.big) from the next hand")
        } else if let at = table.nextBlindsAt, !table.hasEnded {
            // Counts down by itself, and stops at 0:00 until `blinds.increased`.
            HStack(spacing: 3) {
                Text("Blinds double in")
                Text(timerInterval: Date.now...max(at, .now), countsDown: true)
            }
        }
    }
}
