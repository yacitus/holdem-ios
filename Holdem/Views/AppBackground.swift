import SwiftUI

/// The blurred casino behind every screen except the game table
/// (drawn by `scripts/draw-background.swift`).
struct AppBackground: View {
    var body: some View {
        Image("CasinoBackground")
            .resizable()
            .scaledToFill()
            // Slightly darker, so text and controls on top read well.
            .overlay(Color.black.opacity(0.15))
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The blurred poker room behind the game table (drawn by
/// `scripts/draw-poker-room.swift`).
struct PokerRoomBackground: View {
    var body: some View {
        Image("PokerRoomBackground")
            .resizable()
            .scaledToFill()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// Puts the screen on the casino background: a form's or list's own
    /// background is hidden, so the image shows behind its rows.
    func appBackground() -> some View {
        scrollContentBackground(.hidden)
            .background { AppBackground() }
    }
}
