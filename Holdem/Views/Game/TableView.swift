import SwiftUI

/// The table: long and rounded, in perspective from the app user's seat at
/// the near end (`TableGeometry`), with five seats around its rim, and the
/// board and pot in the middle.
struct TableView: View {
    let table: TableState

    /// The last deal (`TableState.dealCount`) shown dealt out. While
    /// `table.dealCount` is higher, the hole cards are being dealt: each seat
    /// shows only the cards that have reached it, and whose turn it is isn't
    /// shown yet. The screen owns it, so it can hold back the action bar too;
    /// it should start at the table's `dealCount`, so cards already dealt
    /// when the table appears aren't dealt again.
    @Binding var shownDeal: Int
    /// The buttons beside the user's cards for showing them after the hand
    /// (API §11.8), when they can; nil leaves them out.
    var showCards: ShowCardsControl?
    /// The deal being animated, so cards from an earlier one don't count.
    @State private var activeDeal = 0
    /// The cards that have reached each seat during the deal.
    @State private var landed: [Int: Int] = [:]
    @State private var flying: [FlyingCard.Model] = []
    /// False while the user's cards are dealt face down, until they're turned over.
    @State private var yourCardsFaceUp = true

    /// The gap between cards leaving the dealer, and each card's flight.
    static let dealStagger: TimeInterval = 0.13
    static let dealFlight: TimeInterval = 0.35

    private var isDealing: Bool { table.dealCount > shownDeal }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // The seats' avatars sit on the table's rim, with their cards and
            // labels hanging below. The table is as big as it can be: its top
            // near the top of the space (room for the far seats' avatars), its
            // bottom leaving room for the app user's cards and labels, which
            // hang below the near end. It's wider than the space, so the rim
            // runs off the sides toward the bottom and the narrower far end
            // still has room for the seats there.
            let below = SeatView.height(isYou: true) - SeatView.avatarSize(isYou: true) / 2
            let tableWidth = max(100, size.width * Self.widthFactor)
            let tableRect = CGRect(x: (size.width - tableWidth) / 2, y: Self.topMargin,
                                   width: tableWidth,
                                   height: max(100, size.height - below - Self.topMargin))
            let table3D = TableGeometry(rect: tableRect)
            let center = table3D.boardCenter

            ZStack {
                PerspectiveTable(geometry: table3D, size: size)

                // The board stays put, just below the middle, whatever's
                // above it (the pot) or below it (the results): they grow
                // away from it rather than pushing it toward the far seats.
                CenterView(table: table)
                    .frame(width: size.width * 0.85, height: 0,
                           alignment: Alignment(horizontal: .center, vertical: .boardRow))
                    .position(x: center.x, y: center.y + CenterView.boardDrop)

                ForEach(table.seats) { seat in
                    let spots = self.spots(for: seat.seat, table3D: table3D, width: size.width)
                    let isYou = seat.seat == table.yourSeat

                    // Placed so the avatar's center is on the seat's spot.
                    SeatView(seat: seat, table: table,
                             dealtCards: isDealing ? landed[seat.seat] ?? 0 : nil,
                             yourCardsFaceUp: yourCardsFaceUp,
                             showsTurn: !isDealing,
                             showCards: isYou && table.canShowCards ? showCards : nil)
                        .position(x: spots.seat.x,
                                  y: spots.seat.y - SeatView.avatarSize(isYou: isYou) / 2 + SeatView.height(isYou: isYou) / 2)

                    // A fixed-width box, so the chip icon stays at the same place
                    // next to the avatar whatever the amount's width.
                    BetMarker(amount: seat.streetBet)
                        .frame(width: BetMarker.maxWidth, alignment: spots.betAlignment)
                        .position(spots.bet)

                    ForEach(Array(markers(for: seat.seat).enumerated()), id: \.element) { index, marker in
                        PositionMarker(kind: marker)
                            .position(x: spots.markers.x + CGFloat(index) * spots.markerStep.width,
                                      y: spots.markers.y + CGFloat(index) * spots.markerStep.height)
                    }
                }

                // Cards players chose to show after the hand, spun face up
                // from their hand onto the felt beside (or, for the app
                // user, above) the avatar.
                ForEach(table.seats.filter { !($0.shownCards ?? []).isEmpty }) { seat in
                    let spots = self.spots(for: seat.seat, table3D: table3D, width: size.width)
                    let isYou = seat.seat == table.yourSeat
                    let spot = shownCardsSpot(spots, isYou: isYou, center: center)
                    let hand = CGPoint(x: spots.seat.x, y: spots.seat.y + SeatView.cardsCenterOffset(isYou: isYou))
                    // One card goes next to the avatar (or in the middle, above the user's).
                    let alignment: Alignment = isYou ? .center : spots.seat.x < center.x ? .leading : .trailing
                    ShownCardsView(cards: seat.shownCards ?? [], from: CGSize(width: hand.x - spot.x, height: hand.y - spot.y),
                                   alignment: alignment)
                        .position(spot)
                }

                // The pot's chips flying to the winners' chip counts.
                ChipFlight(trigger: table.chipFlight, from: center,
                           targets: table.winners.map { winner in
                               let seat = spots(for: winner.seat, table3D: table3D, width: size.width).seat
                               return CGPoint(x: seat.x,
                                              y: seat.y + SeatView.chipCountOffset(isYou: winner.seat == table.yourSeat))
                           })

                // Opponents' folded cards, thrown in toward the middle. (The
                // app user keeps theirs until the next hand.)
                ForEach(table.seats.filter { $0.seat != table.yourSeat }) { seat in
                    let spots = self.spots(for: seat.seat, table3D: table3D, width: size.width)
                    ThrownInCards(foldCount: seat.foldCount,
                                  from: CGPoint(x: spots.seat.x, y: spots.seat.y + SeatView.cardsCenterOffset(isYou: false)),
                                  to: center)
                }

                // Hole cards on their way from the dealer.
                ForEach(flying) { card in
                    FlyingCard(model: card, from: center) {
                        guard card.deal == activeDeal else { return }
                        landed[card.seat, default: 0] += 1
                        flying.removeAll { $0.id == card.id }
                    }
                }
            }
            .task(id: table.dealCount) {
                await deal(table3D: table3D, width: size.width)
            }
        }
    }

    /// Deals the hole cards face down, one at a time clockwise from the seat
    /// after the button, twice around; then turns the user's two face up.
    private func deal(table3D: TableGeometry, width: CGFloat) async {
        let deal = table.dealCount
        guard deal > shownDeal else {
            // A snapshot (which starts the count again), or nothing new.
            shownDeal = deal
            return
        }
        activeDeal = deal
        landed = [:]
        flying = []
        yourCardsFaceUp = false

        // Seat numbers go clockwise.
        let count = max(table.seats.count, 5)
        let button = table.buttonSeat ?? -1
        let order = table.dealtSeats.sorted {
            (($0 - button - 1) % count + count) % count < (($1 - button - 1) % count + count) % count
        }
        for (round, seat) in [0, 1].flatMap({ round in order.map { (round, $0) } }) {
            let isYou = seat == table.yourSeat
            let cardWidth = isYou ? SeatView.yourCardWidth : SeatView.opponentCardWidth
            let spot = spots(for: seat, table3D: table3D, width: width).seat
            // Where the card sits in the seat's fanned pair.
            let side: CGFloat = round == 0 ? -1 : 1
            let target = CGPoint(x: spot.x + side * (cardWidth - SeatView.cardSpacingOverlap) / 2,
                                 y: spot.y + SeatView.cardsCenterOffset(isYou: isYou))
            flying.append(FlyingCard.Model(id: round * 100 + seat, deal: deal, seat: seat,
                                           to: target, width: cardWidth, angle: side * 6))
            try? await Task.sleep(for: .seconds(Self.dealStagger))
            if Task.isCancelled { return }
        }
        try? await Task.sleep(for: .seconds(Self.dealFlight))
        if Task.isCancelled { return }
        yourCardsFaceUp = true
        try? await Task.sleep(for: .seconds(FlipCardView.flipDuration))
        if Task.isCancelled { return }
        shownDeal = deal
        landed = [:]
        flying = []
    }

    /// Room above the table for the far seats' avatars.
    private static let topMargin: CGFloat = 30
    /// How much wider than the space the table's outer rim is.
    private static let widthFactor: CGFloat = 1.3

    /// Where each seat sits around the table's rim (`TableGeometry.rimPoint`),
    /// starting with the app user's at the near end and going clockwise: two
    /// along each side, the far ones up in the far corners, leaving the
    /// middle clear for all five board cards. (Seats are kept clear of the
    /// screen's edges, past which the table runs; the far ones get closer,
    /// since the frame is wider than what's drawn in it.)
    private static let seatAngles: [Double] = [270, 205, 152, 28, 335]

    /// How far the far seats sit outward from the rim, in points.
    private let farSeatNudge: CGFloat = 22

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
        /// From one marker to the next.
        var markerStep: CGSize
    }

    /// The seat goes on the rail: the app user's at the bottom, then the
    /// others clockwise. Its bet and position markers go on the felt next to
    /// it, at fixed offsets in points from the avatar's center, so they stay
    /// beside their player and clear of everything else whatever the table's
    /// size. (Below each avatar hang its cards, to about 42 points down, then
    /// the name label, action label, and countdown, to about 112.)
    ///
    /// - The app user (bottom): the bet just above the avatar; the markers
    ///   to the left of it, beside the cards, stacking downward.
    /// - Everyone else (along the sides): the bet beside the avatar, at
    ///   avatar height, toward the middle; the markers toward the middle,
    ///   beside the cards, stacking downward.
    private func spots(for seat: Int, table3D: TableGeometry, width: CGFloat) -> Spots {
        let count = max(table.seats.count, 5)
        let slot = ((seat - (table.yourSeat ?? 0)) % count + count) % count
        let degrees = count == Self.seatAngles.count
            ? Self.seatAngles[slot]
            : 270 - Double(slot) * 360 / Double(count)
        var rimPoint = table3D.rimPoint(degrees: degrees)
        let isFar = count == Self.seatAngles.count && (slot == 2 || slot == 3)
        let margin = isFar ? SeatView.width / 2 - 10 : SeatView.width / 2 + 2
        if isFar {
            // Out past the rim a little, toward the screen's edge.
            rimPoint.x += rimPoint.x < width / 2 ? -farSeatNudge : farSeatNudge
        }
        let point = CGPoint(x: min(max(rimPoint.x, margin), width - margin),
                            y: rimPoint.y)
        let center = table3D.boardCenter
        // Room for the dealer button (the biggest marker) plus a gap.
        let step = PositionMarker.dealerSize + 2

        func offset(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: point.x + x, y: point.y + y) }

        if slot == 0 {
            // The app user's avatar is bigger (radius 33).
            return Spots(seat: point, bet: offset(0, -48), betAlignment: .center,
                         markers: offset(-54, 0), markerStep: CGSize(width: 0, height: step))
        }
        // 1 if the middle of the table is to the seat's right, -1 if to its left.
        let inward: CGFloat = point.x < center.x ? 1 : -1
        // The avatar's radius is 26; the bet's box starts 2 points past it.
        let betEdge: CGFloat = 28
        return Spots(seat: point,
                     bet: offset(inward * (betEdge + BetMarker.maxWidth / 2), 0),
                     betAlignment: inward > 0 ? .leading : .trailing,
                     markers: offset(inward * 47, 26),
                     markerStep: CGSize(width: 0, height: step))
    }

    /// Where a seat's shown cards (`ShownCardsView`) lie: above the app
    /// user's avatar; beside anyone else's, toward the middle, where their
    /// bet goes during the hand.
    private func shownCardsSpot(_ spots: Spots, isYou: Bool, center: CGPoint) -> CGPoint {
        if isYou { return CGPoint(x: spots.seat.x, y: spots.seat.y - 60) }
        let inward: CGFloat = spots.seat.x < center.x ? 1 : -1
        // Past the avatar's edge (radius 26) with a gap, and a little up,
        // clear of the position markers below.
        return CGPoint(x: spots.seat.x + inward * (30 + ShownCardsView.width / 2), y: spots.seat.y - 6)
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

extension VerticalAlignment {
    /// The middle of the board's row of cards.
    fileprivate enum BoardRow: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    fileprivate static let boardRow = VerticalAlignment(BoardRow.self)
}

/// The pot, the board, and the result of the last hand.
private struct CenterView: View {
    let table: TableState

    /// How far below the table's board center the board's row sits: where it
    /// would be centered with the pot above it and nothing below, less a
    /// little to leave room for two results below it (a split pot).
    static let boardDrop: CGFloat = 8

    var body: some View {
        VStack(spacing: 8) {
            if table.pot > 0 {
                // Plain digits, like the chip counts and bets.
                Text(verbatim: "Pot \(table.pot)")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white))
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            }
            HStack(spacing: 4) {
                ForEach(Array(table.board.enumerated()), id: \.offset) { index, card in
                    // Newly dealt cards arrive face down and flip over one by
                    // one; the flop's three a moment apart.
                    let order = index - table.newBoardFrom
                    DealtCardView(card: card, width: 38,
                                  flipDelay: order >= 0 ? .seconds(DealtCardView.flipDelay(order)) : nil)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(minHeight: 56)
            .alignmentGuide(.boardRow) { $0[VerticalAlignment.center] }
            .animation(.easeOut(duration: 0.25), value: table.board)
            if !table.winners.isEmpty {
                VStack(spacing: 6) {
                    ForEach(table.winners, id: \.seat) { winner in
                        // The winner and amount, and the hand on its own
                        // line, stand out on white (the box can reach the
                        // leather near the user).
                        VStack(spacing: 0) {
                            Text(table.winText(winner))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                            if let hand = winner.hand {
                                Text("(\(hand))")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    }
                }
                .multilineTextAlignment(.center)
            }
        }
    }
}

/// A board card that's dealt face down and then flipped face up, turning
/// about its vertical axis: the back turns edge-on, then the face turns in.
struct DealtCardView: View {
    /// When the `order`th newly dealt card starts to flip (the flop's three
    /// a moment apart), and how long the flip takes.
    static func flipDelay(_ order: Int) -> TimeInterval { 0.35 + 0.35 * Double(order) }
    static let flipDuration: TimeInterval = 0.36

    /// How long `count` newly dealt cards take to all be face up.
    static func revealDuration(_ count: Int) -> TimeInterval {
        count > 0 ? flipDelay(count - 1) + flipDuration : 0
    }

    let card: String
    let width: CGFloat
    @State private var faceUp: Bool
    @State private var angle: Double = 0
    private let flipDelay: Duration?

    /// - Parameter flipDelay: when to flip after appearing, or nil to show it
    ///   face up straight away.
    init(card: String, width: CGFloat, flipDelay: Duration?) {
        self.card = card
        self.width = width
        self.flipDelay = flipDelay
        _faceUp = State(initialValue: flipDelay == nil)
    }

    var body: some View {
        CardView(card: faceUp ? card : nil, width: width, centersSuit: true)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .task {
                guard let flipDelay, !faceUp else { return }
                try? await Task.sleep(for: flipDelay)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: Self.flipDuration / 2)) { angle = 90 }
                try? await Task.sleep(for: .seconds(Self.flipDuration / 2))
                faceUp = true
                angle = -90
                withAnimation(.easeOut(duration: Self.flipDuration / 2)) { angle = 0 }
            }
    }
}

/// An opponent's two face-down cards flying from their seat to the middle
/// of the table, spinning and fading, each time `foldCount` goes up.
private struct ThrownInCards: View {
    let foldCount: Int
    let from: CGPoint
    let to: CGPoint
    @State private var progress: CGFloat = 0
    @State private var visible = false

    var body: some View {
        HStack(spacing: -10) {
            CardView(card: nil, width: SeatView.opponentCardWidth).rotationEffect(.degrees(-6))
            CardView(card: nil, width: SeatView.opponentCardWidth).rotationEffect(.degrees(6))
        }
        .rotationEffect(.degrees(Double(progress) * 540))
        .scaleEffect(1 - 0.4 * progress)
        .opacity(visible ? 1 - 0.8 * Double(progress) : 0)
        .position(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: foldCount) { old, new in
            // Only a fold during play, not a snapshot resetting the count.
            guard new > old else { return }
            progress = 0
            visible = true
            withAnimation(.easeIn(duration: 0.9)) {
                progress = 1
            } completion: {
                visible = false
            }
        }
    }
}

/// A hole card flying face down from the dealer (the middle of the table)
/// to a seat, turning and growing to the seat's card size on the way.
private struct FlyingCard: View {
    struct Model: Identifiable {
        let id: Int
        /// The deal (`TableState.dealCount`) it belongs to.
        let deal: Int
        let seat: Int
        let to: CGPoint
        let width: CGFloat
        /// Its tilt when it lands, to match the seat's fanned cards.
        let angle: Double
    }

    let model: Model
    let from: CGPoint
    let onLanded: () -> Void
    @State private var arrived = false

    var body: some View {
        CardView(card: nil, width: model.width)
            .scaleEffect(arrived ? 1 : 0.6)
            .rotationEffect(.degrees(arrived ? model.angle : model.angle - 180))
            .position(arrived ? model.to : from)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeOut(duration: TableView.dealFlight)) {
                    arrived = true
                } completion: {
                    onLanded()
                }
            }
    }
}

/// One of the user's hole cards, turned face up about its vertical axis
/// when `faceUp` becomes true: the back turns edge-on, then the face turns in.
private struct FlipCardView: View {
    let card: String?
    let faceUp: Bool
    let width: CGFloat
    var centersSuit = false
    @State private var showingFace: Bool
    @State private var angle: Double = 0

    static let flipDuration: TimeInterval = 0.36

    init(card: String?, faceUp: Bool, width: CGFloat, centersSuit: Bool = false) {
        self.card = card
        self.faceUp = faceUp
        self.width = width
        self.centersSuit = centersSuit
        _showingFace = State(initialValue: faceUp)
    }

    var body: some View {
        CardView(card: showingFace ? card : nil, width: width, centersSuit: centersSuit)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .onChange(of: faceUp) { _, up in
                guard up else {
                    showingFace = false
                    return
                }
                Task {
                    let half = Self.flipDuration / 2
                    withAnimation(.easeIn(duration: half)) { angle = 90 }
                    try? await Task.sleep(for: .seconds(half))
                    showingFace = true
                    angle = -90
                    withAnimation(.easeOut(duration: half)) { angle = 0 }
                }
            }
    }
}

/// The pot's chips flying from the middle of the table to each winner's
/// avatar, a few at a time, each time `trigger` goes up.
private struct ChipFlight: View {
    let trigger: Int
    let from: CGPoint
    let targets: [CGPoint]

    static let chipsPerWinner = 6
    /// Each chip's flight, and the gap between chips leaving.
    static let flight: TimeInterval = 0.75
    static let stagger: TimeInterval = 0.06

    /// Per chip: 0 in the pot, 1 at the winner.
    @State private var progress: [CGFloat] = []
    @State private var flying: [CGPoint] = []

    var body: some View {
        ZStack {
            ForEach(Array(progress.indices), id: \.self) { index in
                let target = flying[index / Self.chipsPerWinner]
                // A little spread, so the chips don't stack exactly.
                let spread = Self.spread(index % Self.chipsPerWinner)
                let start = CGPoint(x: from.x + spread.x, y: from.y + spread.y)
                let p = progress[index]
                // Fully visible the whole way; they're removed once all have landed.
                ChipView()
                    .position(x: start.x + (target.x - start.x) * p, y: start.y + (target.y - start.y) * p)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { old, new in
            guard new > old, !targets.isEmpty else { return }
            Task { await fly() }
        }
    }

    private func fly() async {
        flying = targets
        progress = Array(repeating: 0, count: targets.count * Self.chipsPerWinner)
        // Let the chips appear in the pot before they move.
        try? await Task.sleep(for: .milliseconds(30))
        for index in progress.indices {
            let order = Double(index % Self.chipsPerWinner)
            withAnimation(.easeInOut(duration: Self.flight).delay(order * Self.stagger)) {
                progress[index] = 1
            }
        }
        let total = Self.flight + Self.stagger * Double(Self.chipsPerWinner)
        try? await Task.sleep(for: .seconds(total + 0.1))
        progress = []
        flying = []
    }

    private static func spread(_ i: Int) -> CGPoint {
        let offsets: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: -10, y: 4), CGPoint(x: 10, y: -3),
            CGPoint(x: -4, y: -8), CGPoint(x: 6, y: 8), CGPoint(x: -12, y: -4),
        ]
        return offsets[i % offsets.count]
    }
}

/// A poker chip: a gold disc with a white dashed edge.
struct ChipView: View {
    var body: some View {
        Circle()
            .fill(Color(red: 0.95, green: 0.7, blue: 0.1))
            .overlay(Circle().strokeBorder(Color.white, style: StrokeStyle(lineWidth: 2.5, dash: [3, 3])))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 0.5))
            .frame(width: 16, height: 16)
            .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
    }
}

/// A player's avatar, name, stack, cards, and latest action.
private struct SeatView: View {
    let seat: TableSeat
    let table: TableState
    /// While the hole cards are being dealt, how many have reached this seat.
    var dealtCards: Int?
    /// False while the user's own cards are still face down from the deal.
    var yourCardsFaceUp = true
    /// False while the hole cards are being dealt, to hold back the turn timer.
    var showsTurn = true
    /// The user's buttons for showing their cards, beside them.
    var showCards: ShowCardsControl?

    /// The app user's avatar and cards are a little bigger than everyone else's.
    static func avatarSize(isYou: Bool) -> CGFloat { isYou ? 66 : 52 }
    static let width: CGFloat = 96
    /// Room for everything: the avatar and cards, name label, and action
    /// label. It's fixed, and the content is top-aligned, so the avatar
    /// doesn't move when the labels below it change.
    static func height(isYou: Bool) -> CGFloat { isYou ? 176 : 150 }
    /// How far below the avatar's center the seat's cards are centered.
    static func cardsCenterOffset(isYou: Bool) -> CGFloat {
        let height = CardView.height(forWidth: isYou ? yourCardWidth : opponentCardWidth)
        return avatarSize(isYou: isYou) / 2 - cardsOverlap + height / 2
    }
    /// How much the two cards overlap.
    static let cardSpacingOverlap: CGFloat = 10
    static let opponentCardWidth: CGFloat = 24
    static let yourCardWidth: CGFloat = 42

    /// How far below the avatar's center the chip count (the second line of
    /// the name label) is centered: past the cards, the label's padding,
    /// and the name.
    static func chipCountOffset(isYou: Bool) -> CGFloat {
        let cardsDrop = CardView.height(forWidth: isYou ? yourCardWidth : opponentCardWidth) - cardsOverlap
        let captionLine: CGFloat = 15
        return avatarSize(isYou: isYou) / 2 + cardsDrop + 2 + 3 + captionLine + captionLine / 2
    }
    /// How far the cards hang overlapping the avatar's bottom edge.
    static let cardsOverlap: CGFloat = 8

    private var cardWidth: CGFloat { isYou ? Self.yourCardWidth : Self.opponentCardWidth }
    /// How far below the avatar's bottom the cards are moved, so only
    /// `cardsOverlap` points of them cover it.
    private var cardsDrop: CGFloat { CardView.height(forWidth: cardWidth) - Self.cardsOverlap }

    @State private var flashOn = false

    private var isYou: Bool { seat.seat == table.yourSeat }
    private var isTheirTurn: Bool { showsTurn && table.toAct?.seat == seat.seat }

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                // Faded when out of the hand, gray when disconnected (bots have
                // no connection of their own). Only the picture: the turn timer
                // and ring on top keep their colors.
                AvatarView(url: seat.avatarUrl.map(Self.smallAvatar), size: Self.avatarSize(isYou: isYou))
                    .opacity(seat.isEliminated || seat.status == "folded" ? 0.4 : 1)
                    .grayscale(seat.connected ? 0 : 1)
                    .overlay {
                        if isTheirTurn, let deadline = table.toAct?.deadline {
                            TurnTimer(deadline: deadline, length: table.turnLength)
                        }
                    }
                    .overlay(Circle().strokeBorder(isTheirTurn ? Color.yellow : Color.white, lineWidth: isTheirTurn ? 3 : 1))
                // The cards overlap only the bottom edge of the avatar.
                cards.offset(y: cardsDrop)
            }
            .padding(.bottom, cardsDrop)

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
                    // Flashes three times when the seat is paid winnings.
                    .padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.yellow.opacity(flashOn ? 1 : 0)))
                    .scaleEffect(flashOn ? 1.25 : 1)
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
                    // Red when the server acted for the player because their turn ran out.
                    .background(Capsule().fill(seat.lastActionTimedOut ? Color.red : Color.black.opacity(0.75)))
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
                    .id(action)
            }
        }
        .frame(width: Self.width, height: Self.height(isYou: isYou), alignment: .top)
        .animation(.spring(duration: 0.3), value: seat.lastAction)
        .onChange(of: seat.winningsFlash) { _, _ in
            Task { await flash() }
        }
        .accessibilityElement(children: .combine)
    }

    /// Three flashes of the chip count, about 1.2 seconds in all.
    private func flash() async {
        for _ in 0..<3 {
            withAnimation(.easeOut(duration: 0.12)) { flashOn = true }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.easeIn(duration: 0.12)) { flashOn = false }
            try? await Task.sleep(for: .milliseconds(200))
        }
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
            // Less any shown after the hand, which lie on the felt.
            Array(repeating: nil, count: max(0, 2 - (seat.shownCards?.count ?? 0)))
        } else {
            nil
        }
        if let shown {
            HStack(spacing: -Self.cardSpacingOverlap) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, card in
                    Group {
                        if isYou, table.yourHoleCards != nil {
                            // The right-hand card's suit goes in the middle,
                            // since nothing covers that card.
                            FlipCardView(card: card, faceUp: yourCardsFaceUp, width: cardWidth,
                                         centersSuit: index == 1)
                        } else {
                            CardView(card: card, width: cardWidth, centersSuit: isYou && index == 1)
                        }
                    }
                    .rotationEffect(.degrees(index == 0 ? -6 : 6))
                    // During the deal, only the cards that have arrived; and
                    // not the user's cards they've shown, which lie on the felt.
                    .opacity(index < (dealtCards ?? 2) && !(isYou && card.map { seat.shownCards?.contains($0) == true } == true) ? 1 : 0)
                }
            }
            // Dimmed once folded, like the avatar.
            .opacity(seat.status == "folded" ? 0.6 : 1)
            .overlay {
                if let showCards, let own = table.yourHoleCards, own.count == 2 {
                    // A button out to each side: the left one shows the left
                    // card, the right one the right card.
                    HStack {
                        ShowCardButton(card: own[0], isLeft: true, control: showCards)
                        Spacer()
                        ShowCardButton(card: own[1], isLeft: false, control: showCards)
                    }
                    .frame(width: 2 * cardWidth - Self.cardSpacingOverlap + 2 * (ShowCardButton.size + 8))
                    .transition(.opacity)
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

/// Cards a player showed after the hand, side by side on the felt. Each spins
/// face up from the player's hand (`from`, relative to here) as it appears.
private struct ShownCardsView: View {
    let cards: [String]
    let from: CGSize
    /// Where one card sits in the room for two.
    let alignment: Alignment

    static let cardWidth: CGFloat = 28
    static let spacing: CGFloat = 3
    /// Two cards' width.
    static let width: CGFloat = 2 * cardWidth + spacing

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(cards, id: \.self) { card in
                SpinningCard(card: card, from: from)
            }
        }
        .frame(width: Self.width, alignment: alignment)
    }
}

/// One shown card: it flies from the hand, spinning around once and flipping
/// over from its back to its face as it lands.
private struct SpinningCard: View {
    let card: String
    let from: CGSize
    @State private var progress: Double = 0

    static let duration: TimeInterval = 0.7

    var body: some View {
        Color.clear
            .frame(width: ShownCardsView.cardWidth, height: CardView.height(forWidth: ShownCardsView.cardWidth))
            .modifier(Spin(card: card, from: from, progress: progress))
            .onAppear {
                withAnimation(.easeOut(duration: Self.duration)) { progress = 1 }
            }
    }

    /// Where the card is along the way: 0 in the hand, face down; 1 on the
    /// felt, face up.
    private struct Spin: ViewModifier, Animatable {
        let card: String
        let from: CGSize
        var progress: Double

        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        func body(content: Content) -> some View {
            let rest = 1 - progress
            // Its back until it's turned edge-on, then its face.
            CardView(card: progress >= 0.5 ? card : nil, width: ShownCardsView.cardWidth, centersSuit: true)
                .rotation3DEffect(.degrees(180 * rest), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                .rotationEffect(.degrees(-360 * rest))
                .offset(x: from.width * rest, y: from.height * rest)
        }
    }
}

/// What the buttons for showing the user's cards after the hand need: whether
/// each card is picked (or shown), and how to pick or unpick it.
struct ShowCardsControl {
    let isShowing: (String) -> Bool
    let toggle: (String) -> Void
}

/// A small round button beside one of the user's cards: an eye, to turn the
/// card face up for the table after the hand. Filled in yellow while it's on.
private struct ShowCardButton: View {
    let card: String
    let isLeft: Bool
    let control: ShowCardsControl

    static let size: CGFloat = 30

    var body: some View {
        let on = control.isShowing(card)
        Button {
            control.toggle(card)
        } label: {
            Image(systemName: on ? "eye.fill" : "eye")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: Self.size, height: Self.size)
                .background(Circle().fill(on ? Color.yellow : Color.black.opacity(0.55)))
                .overlay(Circle().strokeBorder(on ? Color.yellow : Color.white.opacity(0.8), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(isLeft ? "Show left card" : "Show right card")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint("Shows this card to the table after the hand")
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

    /// The blinds' size; the dealer button is a little bigger.
    static let size: CGFloat = 22
    static let dealerSize: CGFloat = 26
    let kind: Kind

    private var diameter: CGFloat { kind == .dealer ? Self.dealerSize : Self.size }

    var body: some View {
        Text(label)
            .font(.system(size: kind == .dealer ? 14 : 9, weight: .heavy))
            .frame(width: diameter, height: diameter)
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

/// A turn's time running out: a translucent wedge over the avatar that
/// starts at 12 o'clock and grows clockwise until the deadline. The whole
/// wedge is one color: green for the first third of the turn, then yellow,
/// then red for the last third.
private struct TurnTimer: View {
    let deadline: Date
    /// The turn's full length, in seconds.
    let length: TimeInterval

    /// Bright, so they stand out on any avatar and on the felt.
    private static let colors: [Color] = [
        Color(red: 0.1, green: 0.95, blue: 0.3),
        Color(red: 1, green: 0.85, blue: 0),
        Color(red: 1, green: 0.2, blue: 0.15),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let remaining = deadline.timeIntervalSince(context.date)
            // A reconnect can leave more time than the assumed length.
            let total = max(length, remaining, 1)
            let elapsed = min(max(1 - remaining / total, 0), 1)
            let third = min(Int(elapsed * 3), 2)
            Wedge(from: 0, to: elapsed)
                .fill(Self.colors[third].opacity(0.8))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A slice of a circle, from one fraction of a full turn to another,
/// measured clockwise from 12 o'clock.
nonisolated private struct Wedge: Shape {
    var from: Double
    var to: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: center)
        // With y pointing down, increasing angles go clockwise on screen.
        path.addArc(center: center, radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(-90 + from * 360), endAngle: .degrees(-90 + to * 360),
                    clockwise: false)
        path.closeSubpath()
        return path
    }
}
