import SwiftUI

/// The table: five seats around an oval, the app user at the bottom, and
/// the board and pot in the middle. A placeholder design.
struct TableView: View {
    let table: TableState

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // The seats' avatars sit on the table's edge, with their cards and
            // labels hanging below. The table is as tall as it can be: its top
            // at the top of the space, its bottom leaving room for the app
            // user's cards and labels, which hang below the bottom edge.
            let below = SeatView.height - SeatView.avatarSize / 2
            let radiusY = max(80, (size.height - below - Self.topMargin) / 2)
            let center = CGPoint(x: size.width / 2, y: Self.topMargin + radiusY)
            let radiusX = size.width * 0.40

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
                    let spots = self.spots(for: seat.seat, center: center, radiusX: radiusX, radiusY: radiusY)

                    // Placed so the avatar's center is on the seat's spot.
                    SeatView(seat: seat, table: table)
                        .position(x: spots.seat.x,
                                  y: spots.seat.y - SeatView.avatarSize / 2 + SeatView.height / 2)

                    // A fixed-width box, so the chip icon stays at the same place
                    // next to the avatar whatever the amount's width.
                    BetMarker(amount: seat.streetBet)
                        .frame(width: BetMarker.maxWidth, alignment: spots.betAlignment)
                        .position(spots.bet)

                    ForEach(Array(markers(for: seat.seat).enumerated()), id: \.element) { index, marker in
                        PositionMarker(kind: marker)
                            .position(x: spots.markers.x,
                                      y: spots.markers.y + CGFloat(index) * spots.markerStep)
                    }
                }
            }
        }
    }

    private static let topMargin: CGFloat = 4

    /// Where each seat sits around the table, in degrees, starting with the app
    /// user's at the bottom and going clockwise (with y pointing down, 90° is
    /// the bottom). The side seats are lower than an even spacing (162° and
    /// 18°) would put them, so they sit beside the bottom of the board rather
    /// than next to the cards.
    private static let seatAngles: [Double] = [90, 150, 234, 306, 30]

    /// Where a seat's things go on the table.
    struct Spots {
        /// The avatar's center, on the rail.
        var seat: CGPoint
        /// The center of the bet's box (`BetMarker.maxWidth` wide).
        var bet: CGPoint
        /// Which side of its box the bet keeps to: the side nearest the avatar.
        var betAlignment: Alignment
        /// The center of the first position marker (dealer button, then blind).
        var markers: CGPoint
        /// From one marker to the next: down, or up for the app user's seat.
        var markerStep: CGFloat
    }

    /// The seat goes on the rail: the app user's at the bottom, then the
    /// others clockwise. Its bet and position markers go on the felt next to
    /// it, at fixed offsets in points from the avatar's center, so they stay
    /// beside their player and clear of everything else whatever the table's
    /// size. (Below each avatar hang its cards, to about 42 points down, then
    /// the name label, action label, and countdown, to about 112.)
    ///
    /// - The app user (bottom): the bet just above the avatar; the markers up
    ///   and to the left of it, stacking upward.
    /// - Everyone else: the bet beside the avatar on the side toward the
    ///   middle, at avatar height; the markers below the bet, beside the cards,
    ///   stacking downward.
    private func spots(for seat: Int, center: CGPoint, radiusX: CGFloat, radiusY: CGFloat) -> Spots {
        let count = max(table.seats.count, 5)
        let slot = ((seat - (table.yourSeat ?? 0)) % count + count) % count
        let degrees = count == Self.seatAngles.count
            ? Self.seatAngles[slot]
            : 90 + Double(slot) * 360 / Double(count)
        let angle = degrees * Double.pi / 180
        let point = CGPoint(x: center.x + radiusX * cos(angle), y: center.y + radiusY * sin(angle))
        let step = PositionMarker.size + 4

        func offset(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: point.x + x, y: point.y + y) }

        if slot == 0 {
            return Spots(seat: point, bet: offset(0, -40), betAlignment: .center,
                         markers: offset(-47, -44), markerStep: -step)
        }
        // 1 if the middle of the table is to the seat's right, -1 if to its left.
        let inward: CGFloat = point.x < center.x ? 1 : -1
        // The avatar's radius is 26; the bet's box starts 2 points past it.
        let betEdge: CGFloat = 28
        return Spots(seat: point,
                     bet: offset(inward * (betEdge + BetMarker.maxWidth / 2), 0),
                     betAlignment: inward > 0 ? .leading : .trailing,
                     markers: offset(inward * 47, 24), markerStep: step)
    }

    /// The seat's position markers, in stacking order. Heads-up, the button
    /// also posts the small blind, so a seat can have two.
    private func markers(for seat: Int) -> [PositionMarker.Kind] {
        var kinds: [PositionMarker.Kind] = []
        if table.buttonSeat == seat { kinds.append(.dealer) }
        if table.smallBlindSeat == seat { kinds.append(.smallBlind) }
        if table.bigBlindSeat == seat { kinds.append(.bigBlind) }
        return kinds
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

    static let avatarSize: CGFloat = 52
    /// Room for everything: the avatar and cards, name label, action label,
    /// and countdown. It's fixed, and the content is top-aligned, so the
    /// avatar doesn't move when the labels below it change.
    static let height: CGFloat = 144

    private var isYou: Bool { seat.seat == table.yourSeat }
    private var isTheirTurn: Bool { table.toAct?.seat == seat.seat }

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                AvatarView(url: seat.avatarUrl.map(Self.smallAvatar), size: Self.avatarSize)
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
        .frame(width: 96, height: Self.height, alignment: .top)
        .animation(.spring(duration: 0.3), value: seat.lastAction)
        .accessibilityElement(children: .combine)
    }

    private var placeText: String {
        seat.finishPlace.map { "Out (\(Self.ordinal($0)))" } ?? "Out"
    }

    @ViewBuilder private var cards: some View {
        // The app user's own cards stay face up until the next hand starts,
        // even after they fold (`yourHoleCards` is cleared by `hand.started`).
        let shown: [String?]? = if isYou, let own = table.yourHoleCards {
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
            // Dimmed once folded, like the avatar.
            .opacity(seat.status == "folded" ? 0.6 : 1)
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

/// The chips a seat has bet this round.
private struct BetMarker: View {
    /// Wide enough for the largest possible bet: four digits, since a test
    /// game has 5,000 chips in all.
    static let maxWidth: CGFloat = 44
    let amount: Int

    var body: some View {
        if amount > 0 {
            // Plain digits, like the stacks (no thousands separator), and a
            // small chip with little spacing, to keep it narrow.
            HStack(spacing: 2) {
                Image(systemName: "circle.circle.fill")
                    .font(.system(size: 9, weight: .semibold))
                Text(verbatim: String(amount))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// The dealer button, or a small or big blind marker.
private struct PositionMarker: View {
    enum Kind: Hashable {
        case dealer, smallBlind, bigBlind
    }

    static let size: CGFloat = 22
    let kind: Kind

    var body: some View {
        Text(label)
            .font(.system(size: kind == .dealer ? 12 : 9, weight: .heavy))
            .frame(width: Self.size, height: Self.size)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(Color.black.opacity(kind == .dealer ? 1 : 0.4), lineWidth: 1))
            .foregroundStyle(kind == .dealer ? Color.black : Color.white)
            .accessibilityLabel(accessibilityText)
    }

    private var label: String {
        switch kind {
        case .dealer: "D"
        case .smallBlind: "SB"
        case .bigBlind: "BB"
        }
    }

    private var fill: Color {
        switch kind {
        case .dealer: .white
        case .smallBlind: .blue
        case .bigBlind: .orange
        }
    }

    private var accessibilityText: String {
        switch kind {
        case .dealer: "Dealer button"
        case .smallBlind: "Small blind"
        case .bigBlind: "Big blind"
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
