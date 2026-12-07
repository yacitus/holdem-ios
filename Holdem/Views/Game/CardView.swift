import SwiftUI

/// A playing card in the API's format (`"As"`, `"Td"`, API §13), or face down.
struct CardView: View {
    /// `nil` draws the card face down.
    let card: String?
    var width: CGFloat = 36

    private var height: CGFloat { Self.height(forWidth: width) }

    static func height(forWidth width: CGFloat) -> CGFloat { width * 1.4 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: width * 0.12)
                .fill(card == nil ? AnyShapeStyle(Color.blue.gradient) : AnyShapeStyle(Color.white))
            RoundedRectangle(cornerRadius: width * 0.12)
                .strokeBorder(card == nil ? Color.white.opacity(0.8) : Color.gray.opacity(0.5), lineWidth: 1)
            if let card, let face = Self.face(card) {
                VStack(spacing: 0) {
                    Text(face.rank)
                        .font(.system(size: width * 0.45, weight: .bold, design: .rounded))
                    Text(face.suit)
                        .font(.system(size: width * 0.4))
                }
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
