import SwiftUI

/// A playing card in the API's format (`"As"`, `"Td"`, API §13), or face down.
struct CardView: View {
    /// `nil` draws the card face down.
    let card: String?
    var width: CGFloat = 36
    /// Puts the suit in the middle of the card, for cards whose left side
    /// is never covered (the board's, and the user's right-hand card),
    /// rather than under the rank on the left.
    var centersSuit = false

    private var height: CGFloat { Self.height(forWidth: width) }

    static func height(forWidth width: CGFloat) -> CGFloat { width * 1.4 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: width * 0.12)
                .fill(card == nil ? AnyShapeStyle(Color.blue.gradient) : AnyShapeStyle(Color.white))
            RoundedRectangle(cornerRadius: width * 0.12)
                .strokeBorder(card == nil ? Color.white.opacity(0.8) : Color.gray.opacity(0.5), lineWidth: 1)
            if let card, let face = Self.face(card) {
                // The rank in the top-left corner and a big suit under it,
                // both on the left, where they still show when another card
                // overlaps this one from the right; or the suit in the
                // middle, for cards that nothing overlaps.
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: -width * 0.14) {
                        Text(face.rank)
                            .font(.system(size: width * 0.5, weight: .bold, design: .rounded))
                            .tracking(face.rank.count > 1 ? -width * 0.06 : 0)
                            .lineLimit(1)
                        Text(face.suit)
                            .font(.system(size: width * 0.8))
                            .opacity(centersSuit ? 0 : 1)
                    }
                    .padding(.leading, width * 0.07)
                    if centersSuit {
                        Text(face.suit)
                            .font(.system(size: width * 0.8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .offset(y: width * 0.1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(face.isRed ? Color.red : Color.black)
            }
        }
        .frame(width: width, height: height)
        .accessibilityLabel(card.flatMap(Self.spokenName) ?? "Face-down card")
    }

    static func face(_ card: String) -> (rank: String, suit: String, isRed: Bool)? {
        guard card.count == 2, let rank = card.first, let suit = card.last else { return nil }
        let rankText = rank == "T" ? "10" : String(rank)
        switch suit {
        case "s": return (rankText, "♠", false)
        case "c": return (rankText, "♣", false)
        case "h": return (rankText, "♥", true)
        case "d": return (rankText, "♦", true)
        default: return nil
        }
    }

    static func spokenName(_ card: String) -> String? {
        guard card.count == 2, let rank = card.first, let suit = card.last else { return nil }
        let ranks: [Character: String] = ["A": "Ace", "K": "King", "Q": "Queen", "J": "Jack", "T": "10"]
        let suits: [Character: String] = ["s": "spades", "c": "clubs", "h": "hearts", "d": "diamonds"]
        guard let suitName = suits[suit] else { return nil }
        return "\(ranks[rank] ?? String(rank)) of \(suitName)"
    }
}
