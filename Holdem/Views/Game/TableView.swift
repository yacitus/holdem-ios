import SwiftUI

/// The table: five seats around an oval, the app user at the bottom, and
/// the board and pot in the middle. A placeholder design.
struct TableView: View {
    let table: TableState

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // The seats sit on the table's edge.
            let radiusX = size.width * 0.36
            let radiusY = size.height * 0.40

            ZStack {
                Ellipse()
                    .fill(Color.green.opacity(0.75).gradient)
                    .overlay(Ellipse().strokeBorder(Color.brown, lineWidth: 10))
                    .frame(width: radiusX * 2, height: radiusY * 2)
                    .position(center)

                CenterView(table: table)
                    .frame(width: radiusX * 1.6)
                    .position(center)

                ForEach(table.seats) { seat in
                    let point = position(of: seat.seat, center: center, radiusX: radiusX, radiusY: radiusY, inset: 1)
                    let inner = position(of: seat.seat, center: center, radiusX: radiusX, radiusY: radiusY, inset: 0.62)

                    SeatView(seat: seat, table: table)
                        .position(point)

                    BetMarker(amount: seat.streetBet, isButton: table.buttonSeat == seat.seat)
                        .position(inner)
                }
            }
        }
    }

    /// Where a seat goes: the app user's seat at the bottom, then clockwise.
    private func position(of seat: Int, center: CGPoint, radiusX: CGFloat, radiusY: CGFloat,
                          inset: CGFloat) -> CGPoint {
        let count = max(table.seats.count, 5)
        let offset = ((seat - (table.yourSeat ?? 0)) % count + count) % count
        // With y pointing down, π/2 is the bottom, and a growing angle goes clockwise.
        let angle = Double.pi / 2 + Double(offset) * 2 * Double.pi / Double(count)
        return CGPoint(x: center.x + radiusX * inset * cos(angle), y: center.y + radiusY * inset * sin(angle))
    }
}

/// The pot, the board, and the result of the last hand.
private struct CenterView: View {
    let table: TableState

    var body: some View {
        VStack(spacing: 8) {
            if table.pot > 0 {
                Text("Pot \(table.pot)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
            }
            HStack(spacing: 4) {
                ForEach(Array(table.board.enumerated()), id: \.offset) { _, card in
                    CardView(card: card, width: 40)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(minHeight: 56)
            .animation(.easeOut(duration: 0.25), value: table.board)
            if let result = table.result {
                Text(result)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
            }
        }
    }
}

/// A player's avatar, name, stack, cards, and latest action.
private struct SeatView: View {
    let seat: TableSeat
    let table: TableState

    private var isYou: Bool { seat.seat == table.yourSeat }
    private var isTheirTurn: Bool { table.toAct?.seat == seat.seat }

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                AvatarView(url: seat.avatarUrl.map(Self.smallAvatar), size: 52)
                    .overlay(Circle().strokeBorder(isTheirTurn ? Color.yellow : Color.white, lineWidth: isTheirTurn ? 3 : 1))
                    .opacity(seat.isEliminated || seat.status == "folded" ? 0.4 : 1)
                    .grayscale(seat.connected ? 0 : 1)
                cards.offset(y: 16)
            }
            .padding(.bottom, 16)

            // A white label so the name and chips stand out on the felt.
            // The colors are fixed so it reads the same in dark mode.
            VStack(spacing: 0) {
                Text(isYou ? "You" : seat.username)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                Text(seat.isEliminated ? placeText : "\(seat.stack)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color(white: 0.3))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black.opacity(0.15), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            if let action = seat.lastAction {
                Text(action)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
                    .id(action)
            }
            if isTheirTurn, let deadline = table.toAct?.deadline {
                Countdown(deadline: deadline)
            }
        }
        .frame(width: 96)
        .animation(.spring(duration: 0.3), value: seat.lastAction)
        .accessibilityElement(children: .combine)
    }

    private var placeText: String {
        seat.finishPlace.map { "Out (\(Self.ordinal($0)))" } ?? "Out"
    }

    @ViewBuilder private var cards: some View {
        let shown: [String?]? = if isYou, let own = table.yourHoleCards, seat.status != "folded" {
            own
        } else if let revealed = seat.revealed {
            revealed
        } else if seat.hasCards {
            [nil, nil]
        } else {
            nil
        }
        if let shown {
            HStack(spacing: -10) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, card in
                    CardView(card: card, width: isYou ? 34 : 24)
                        .rotationEffect(.degrees(index == 0 ? -6 : 6))
                }
            }
        }
    }

    /// The 128 px avatar (API §5.1).
    static func smallAvatar(_ url: String) -> String {
        url.hasSuffix("_256.png") ? String(url.dropLast(8)) + "_128.png" : url
    }

    static func ordinal(_ place: Int) -> String {
        switch place {
        case 1: "1st"
        case 2: "2nd"
        case 3: "3rd"
        default: "\(place)th"
        }
    }
}

/// The chips a seat has bet this round, and the dealer button.
private struct BetMarker: View {
    let amount: Int
    let isButton: Bool

    var body: some View {
        HStack(spacing: 4) {
            if isButton {
                Text("D")
                    .font(.caption.weight(.heavy))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().strokeBorder(Color.black, lineWidth: 1))
                    .foregroundStyle(.black)
                    .accessibilityLabel("Dealer button")
            }
            if amount > 0 {
                Label("\(amount)", systemImage: "circle.circle.fill")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .labelStyle(.titleAndIcon)
            }
        }
    }
}

/// Seconds left until a deadline.
struct Countdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
            Text("\(seconds)s")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(seconds <= 5 ? .red : .secondary)
        }
    }
}
