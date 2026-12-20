import UIKit

/// Taps the user feels as the game moves on. (iPads and the Simulator have
/// no haptics, so nothing happens there.)
@MainActor
enum Haptics {
    private static let firm = UIImpactFeedbackGenerator(style: .heavy)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    /// The taps still playing, so the next ones wait for them to finish.
    private static var playing: Task<Void, Never>?

    /// The turn passed to another player: one slight tap.
    static func turnPassed() { tap(1, with: light, intensity: 0.6) }

    /// It's the user's turn: five taps.
    static func yourTurn() { tap(5) }

    /// A hand starts: three taps.
    static func handStarted() { tap(3) }

    /// A hand ends: five taps.
    static func handEnded() { tap(5) }

    /// A value being picked by sliding moved to the next step: a tick.
    static func selection() { selectionGenerator.selectionChanged() }

    /// Plays `count` taps in a row, after any still playing.
    private static func tap(_ count: Int, with generator: UIImpactFeedbackGenerator = firm,
                            intensity: CGFloat = 1) {
        generator.prepare()
        let previous = playing
        playing = Task {
            await previous?.value
            for index in 0..<count {
                if index > 0 { try? await Task.sleep(for: .milliseconds(150)) }
                generator.impactOccurred(intensity: intensity)
            }
            // A gap before the next set, so they don't run together.
            try? await Task.sleep(for: .milliseconds(300))
        }
    }
}
