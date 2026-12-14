import Foundation

/// One seat at the table, as the app draws it.
nonisolated struct TableSeat: Identifiable, Sendable, Equatable {
    let seat: Int
    var username: String
    var avatarUrl: String?
    var stack: Int
    /// `active`, `all_in`, `folded`, or `eliminated`.
    var status: String
    var connected = true
    var streetBet = 0
    var hasCards = false
    var finishPlace: Int?
    /// The seat's latest action in this betting round, e.g. "Raise to 120".
    var lastAction: String? {
        // A new label (or none) starts out as not timed out.
        didSet { lastActionTimedOut = false }
    }
    /// The last action was applied because the player's turn timed out.
    var lastActionTimedOut = false
    /// Hole cards shown at showdown or in an all-in run-out.
    var revealed: [String]?
    /// Hole cards the player chose to show after the hand (`cards.shown`):
    /// one or both, in the order dealt.
    var shownCards: [String]?
    var bestHand: String?
    /// Goes up each time the seat is paid winnings, so the view can flash
    /// the new chip count.
    var winningsFlash = 0
    /// Goes up each time the seat folds during play, so the view can animate
    /// the cards being thrown in. (A snapshot starts it over at 0.)
    var foldCount = 0

    var id: Int { seat }
    var isEliminated: Bool { status == "eliminated" }
}

/// The table as seen by the app user, built from a `GameState` snapshot and
/// kept up to date by applying events (API §10.5). It only changes in
/// `apply`, so it can be tested without a socket.
nonisolated struct TableState: Sendable, Equatable {
    struct Blinds: Sendable, Equatable {
        let small: Int
        let big: Int
    }

    let gameId: String
    var yourSeat: Int?
    var seats: [TableSeat] = []
    var status = "in_progress"
    /// The blinds of the hand being played (or the last one).
    var smallBlind = 0
    var bigBlind = 0
    /// When the blinds next double, for the countdown; `nil` when the
    /// game's levels are counted in hands.
    var nextBlindsAt: Date?
    /// The blinds for the next hand, once they've gone up
    /// (`blinds.increased`) and until that hand starts.
    var nextBlinds: Blinds?
    var handNumber: Int?
    var buttonSeat: Int?
    var smallBlindSeat: Int?
    var bigBlindSeat: Int?
    var board: [String] = []
    /// The board cards from this index on were just dealt by `street.dealt`,
    /// so they're shown face down and flipped. Earlier ones (and a board
    /// loaded from a snapshot) are shown face up straight away.
    var newBoardFrom = 0
    /// Every chip bet in this hand, including the current betting round.
    var pot = 0
    var yourHoleCards: [String]?
    /// Goes up each time hole cards are dealt (`cards.dealt`), so the table
    /// can animate the deal; `dealtSeats` are the seats dealt in. A snapshot
    /// of a hand already dealt sets it to 1.
    var dealCount = 0
    var dealtSeats: [Int] = []
    var toAct: ToAct?
    /// How long the current turn lasts, for drawing its timer.
    var turnLength = TableState.defaultTurnLength
    /// Filled in only while it's the app user's turn.
    var legalActions: LegalActions?
    /// Who won the hand just finished, one entry per player.
    var winners: [Winner] = []
    /// The chip counts after the pot is paid out, held back from the seats
    /// until `awardWinnings()` so the result can be shown first.
    var pendingStacks: [Int: Int] = [:]
    /// When the result was shown, and when the server starts the next hand
    /// (from `hand.ended`): the progress bar fills in between.
    var resultShownAt: Date?
    /// When the latest flop, turn, or river arrived (`street.dealt`), so the
    /// screen can wait for its cards to be turned face up.
    var boardDealtAt: Date?
    var nextHandStartsAt: Date?
    /// Everyone left, or all but one, is all-in, and their cards have been
    /// turned face up (`hands.revealed` with reason `all_in`). Until the
    /// hand ends.
    var isAllIn = false
    /// The hand is over (`hand.ended`, or a snapshot between hands) and the
    /// next hasn't started: the window for showing cards (API §11.8).
    var handIsOver = false
    /// After the game ends, until when cards from its last hand can be
    /// shown; `showWindowClosed` once that's passed.
    var showCardsUntil: Date?
    var showWindowClosed = false
    var standings: [Standing]?
    /// The last game event's `seq`.
    var lastSeq = 0

    init(gameId: String, yourSeat: Int?) {
        self.gameId = gameId
        self.yourSeat = yourSeat
    }

    struct Winner: Equatable, Sendable {
        let seat: Int
        let amount: Int
        /// e.g. "Straight, Ace High", or nil when everyone else folded.
        let hand: String?
    }

    /// How long before the next hand the chips start flying to the winners:
    /// time for the flight, then the new chip count's flashes, before the
    /// new hand begins.
    static let awardLead: TimeInterval = 2.6
    /// How long the chips take to fly from the pot to the winners, including
    /// the stagger between chips. The winnings are paid when they land.
    static let chipFlightDuration: TimeInterval = 1.1
    /// The server's pause between hands, if `hand.ended` doesn't say.
    static let defaultHandPause: TimeInterval = 5

    /// When the chips start flying to the winners: shortly before the next
    /// hand starts.
    var awardAt: Date? {
        guard let shown = resultShownAt, !pendingStacks.isEmpty else { return nil }
        if let next = nextHandStartsAt, next.timeIntervalSince(shown) > Self.awardLead {
            return next.addingTimeInterval(-Self.awardLead)
        }
        return shown.addingTimeInterval(Self.defaultHandPause - Self.awardLead)
    }

    /// Goes up each time the pot's chips fly to the winners, so the view can
    /// animate them.
    var chipFlight = 0

    /// Sends the pot's chips flying to the winners: the pot clears now, and
    /// `awardWinnings()` pays them when the chips land.
    mutating func startChipFlight() {
        guard !pendingStacks.isEmpty, pot > 0 else { return }
        chipFlight += 1
        pot = 0
    }

    /// The time to show cards after the game ended has passed.
    mutating func closeShowWindow() { showWindowClosed = true }

    /// Adds the winnings to the winners' chip counts (flashing them) and
    /// clears the pot. Does nothing if they've been paid already.
    mutating func awardWinnings() {
        guard !pendingStacks.isEmpty else { return }
        for (seat, stack) in pendingStacks { update(seat) { $0.stack = stack } }
        for winner in winners { update(winner.seat) { $0.winningsFlash += 1 } }
        pendingStacks = [:]
        pot = 0
    }

    var isYourTurn: Bool { toAct != nil && toAct?.seat == yourSeat && legalActions != nil }

    /// While the user is still in the hand and could act later in this
    /// betting round, what calling would cost them now (0 when they could
    /// check), for preselecting an action. `nil` once they've folded or are
    /// all-in, between hands, and in an all-in run-out.
    var yourCallAmount: Int? {
        guard handNumber != nil, !hasEnded, winners.isEmpty, !isAllIn,
              let you = yourSeat.flatMap(seat), you.hasCards, you.status == "active" else { return nil }
        let highest = seats.map(\.streetBet).max() ?? 0
        return min(max(0, highest - you.streetBet), you.stack)
    }
    var hasEnded: Bool { status == "ended" }

    /// The user can pick hole cards to show after the hand (API §11.8): they
    /// were dealt in, their cards weren't revealed, and they've folded or
    /// everyone else has. Until the next hand starts, or shortly after the
    /// game ends.
    var canShowCards: Bool {
        guard let yourSeat, let you = seat(yourSeat), yourHoleCards != nil, you.revealed == nil,
              !showWindowClosed, !(hasEnded && showCardsUntil == nil) else { return false }
        if handIsOver { return true }
        return you.status == "folded" || !seats.contains { $0.seat != yourSeat && $0.hasCards }
    }
    /// The app user's seat, once they've busted or forfeited.
    var yourSeatIfOut: TableSeat? {
        yourSeat.flatMap { seat($0) }.flatMap { $0.isEliminated ? $0 : nil }
    }

    /// The turn length when the app doesn't know it, e.g. after reconnecting
    /// in the middle of a turn: the server's 21 seconds.
    static let defaultTurnLength: TimeInterval = 21

    func seat(_ number: Int) -> TableSeat? { seats.first { $0.seat == number } }

    func name(of seat: Int) -> String {
        if seat == yourSeat { return "You" }
        return self.seat(seat)?.username ?? "Seat \(seat)"
    }

    // MARK: - Snapshot

    /// Replaces everything with a full `GameState` (`game.started` or `game.snapshot`).
    mutating func load(_ state: GameStateDTO, seq: Int?) {
        let old = self
        self = TableState(gameId: state.gameId, yourSeat: state.yourSeat ?? yourSeat)
        status = state.status
        smallBlind = state.blinds?.smallBlind ?? 0
        bigBlind = state.blinds?.bigBlind ?? 0
        nextBlindsAt = state.blinds?.nextIncreaseAt
        standings = state.standings
        lastSeq = state.seq ?? seq ?? old.lastSeq
        seats = state.seats.sorted { $0.seat < $1.seat }.map { dto in
            TableSeat(seat: dto.seat, username: dto.username ?? "Seat \(dto.seat)", avatarUrl: dto.avatarUrl,
                      stack: dto.stack, status: dto.status, connected: dto.connected ?? true,
                      streetBet: dto.streetBet ?? 0, hasCards: dto.hasCards ?? false, finishPlace: dto.finishPlace)
        }
        if state.gameTypeId == Self.testGameType { numberBots() }
        buttonSeat = state.buttonSeat
        if state.hand == nil, let last = state.lastHand {
            handNumber = last.handNumber
            yourHoleCards = last.yourHoleCards
            handIsOver = true
            for shown in last.shownCards ?? [] {
                update(shown.seat) { $0.shownCards = shown.cards }
            }
        }
        if let hand = state.hand {
            handNumber = hand.handNumber
            buttonSeat = hand.buttonSeat
            smallBlindSeat = hand.smallBlindSeat
            bigBlindSeat = hand.bigBlindSeat
            board = hand.board
            newBoardFrom = board.count
            // `pots` leaves out this betting round's bets, which are per seat.
            pot = hand.pots.reduce(0) { $0 + $1.amount } + seats.reduce(0) { $0 + $1.streetBet }
            yourHoleCards = hand.yourHoleCards
            toAct = hand.toAct
            legalActions = hand.toAct?.seat == yourSeat ? hand.yourLegalActions : nil
            // The snapshot has no actions, only statuses. A folded player
            // shows "Fold" all hand, so that much can be put back (bots often
            // fold before the game screen opens and fetches its first
            // snapshot). Others keep what this table already showed for the
            // same hand, as after a reconnect, if their bet hasn't changed
            // since.
            let sameHand = old.handNumber == hand.handNumber
            for index in seats.indices {
                let previous = sameHand ? old.seat(seats[index].seat) : nil
                if seats[index].status == "folded" {
                    seats[index].lastAction = "Fold"
                    seats[index].lastActionTimedOut = previous?.lastAction == "Fold" && previous?.lastActionTimedOut == true
                } else if let previous, previous.streetBet == seats[index].streetBet,
                          previous.status == seats[index].status {
                    seats[index].lastAction = previous.lastAction
                    seats[index].lastActionTimedOut = previous.lastActionTimedOut
                }
            }
            // Counts as the first deal, so a game screen opening on it deals
            // the cards out. (One already showing an earlier deal doesn't:
            // the count starts again lower.)
            let dealt = seats.filter(\.hasCards).map(\.seat)
            if !dealt.isEmpty {
                dealtSeats = dealt
                dealCount = 1
            }
        }
    }

    /// The game type of test games against bots (test games guide §3).
    static let testGameType = "gt_test_bots"

    /// In a test game the bots have random usernames like `bot_3fa9c2e1b07d`.
    /// Shows them as "bot 1", "bot 2", … instead, clockwise from the app
    /// user's left. Other testers who joined from a lobby (API §8.8) keep
    /// their usernames.
    private mutating func numberBots() {
        guard let yourSeat else { return }
        let count = seats.count
        let bots = seats.indices
            .filter { seats[$0].seat != yourSeat && Self.isBotUsername(seats[$0].username) }
            .sorted { ((seats[$0].seat - yourSeat) % count + count) % count < ((seats[$1].seat - yourSeat) % count + count) % count }
        for (number, index) in bots.enumerated() {
            seats[index].username = "bot \(number + 1)"
        }
    }

    /// Whether a username is a bot's: `bot_` and 12 lowercase hex digits.
    static func isBotUsername(_ username: String) -> Bool {
        username.wholeMatch(of: /bot_[0-9a-f]{12}/) != nil
    }

    // MARK: - Events

    /// Applies one game event. Returns `false` for event types the app doesn't use.
    @discardableResult
    mutating func apply(type: String, data: Data) throws -> Bool {
        func decode<T: Decodable>(_: T.Type) throws -> T {
            try JSONCoding.makeDecoder().decode(ServerPayload<T>.self, from: data).data
        }

        switch type {
        case "game.started", "game.snapshot":
            load(try decode(GameStateDTO.self), seq: nil)
        case "hand.started":
            handStarted(try decode(HandStartedEvent.self))
        case "blinds.posted":
            let event = try decode(BlindsPostedEvent.self)
            for post in event.posts {
                update(post.seat) {
                    $0.stack -= post.amount
                    $0.streetBet += post.amount
                    if $0.stack == 0 { $0.status = "all_in" }
                }
            }
            pot = event.pot
        case "cards.dealt":
            let event = try decode(CardsDealtEvent.self)
            if let cards = event.holeCards { yourHoleCards = cards }
            for seat in event.seatsDealt { update(seat) { $0.hasCards = true } }
            dealtSeats = event.seatsDealt
            dealCount += 1
        case "action.required":
            let event = try decode(ActionRequiredEvent.self)
            toAct = ToAct(seat: event.seat, actionId: event.actionId, deadline: event.deadline,
                          timeoutAction: event.timeoutAction)
            // The turn runs from when the server sent this to the deadline.
            let sent = (try? JSONCoding.makeDecoder().decode(ServerEnvelope.self, from: data))?.ts
            if let deadline = event.deadline, let sent, deadline > sent {
                turnLength = deadline.timeIntervalSince(sent)
            } else {
                turnLength = Self.defaultTurnLength
            }
            legalActions = event.seat == yourSeat ? event.legalActions : nil
        case "player.acted":
            playerActed(try decode(PlayerActedEvent.self))
        case "street.dealt":
            let event = try decode(StreetDealtEvent.self)
            newBoardFrom = board.count
            board = event.board
            boardDealtAt = .now
            toAct = nil
            legalActions = nil
            for index in seats.indices {
                seats[index].streetBet = 0
                if seats[index].status != "folded" { seats[index].lastAction = nil }
            }
        case "bet.returned":
            let event = try decode(BetReturnedEvent.self)
            update(event.seat) {
                $0.stack += event.amount
                $0.streetBet = max(0, $0.streetBet - event.amount)
            }
            pot = max(0, pot - event.amount)
        case "hands.revealed":
            let event = try decode(HandsRevealedEvent.self)
            if event.reason == "all_in" { isAllIn = true }
            for shown in event.hands {
                update(shown.seat) {
                    $0.revealed = shown.holeCards
                    $0.bestHand = shown.bestHand?.description
                }
            }
        case "pot.awarded":
            potAwarded(try decode(PotAwardedEvent.self))
        case "cards.shown":
            let event = try decode(CardsShownEvent.self)
            guard event.handNumber == handNumber else { break }
            update(event.seat) { $0.shownCards = event.cards }
        case "hand.ended":
            handIsOver = true
            isAllIn = false
            toAct = nil
            legalActions = nil
            nextHandStartsAt = try decode(HandEndedEvent.self).nextHandStartsAt
        case "blinds.increased":
            // The new blinds start with the next hand, and `hand.started` carries them.
            let event = try decode(BlindsIncreasedEvent.self)
            nextBlindsAt = event.nextIncreaseAt
            nextBlinds = Blinds(small: event.smallBlind, big: event.bigBlind)
        case "player.connection":
            let event = try decode(PlayerConnectionEvent.self)
            update(event.seat) { $0.connected = event.connected }
        case "player.eliminated":
            let event = try decode(PlayerEliminatedEvent.self)
            update(event.seat) {
                $0.status = "eliminated"
                $0.finishPlace = event.finishPlace
                $0.hasCards = false
                $0.lastAction = event.reason == "forfeited" ? "Left the game" : "Out"
            }
        case "game.ended":
            let event = try decode(GameEndedEvent.self)
            standings = event.standings
            showCardsUntil = event.showCardsUntil
            handIsOver = true
            status = "ended"
            toAct = nil
            legalActions = nil
        default:
            return false
        }
        return true
    }

    private mutating func handStarted(_ event: HandStartedEvent) {
        // Normally paid already, just before the hand starts.
        awardWinnings()
        winners = []
        handIsOver = false
        resultShownAt = nil
        boardDealtAt = nil
        nextHandStartsAt = nil
        handNumber = event.handNumber
        buttonSeat = event.buttonSeat
        smallBlindSeat = event.smallBlindSeat
        bigBlindSeat = event.bigBlindSeat
        smallBlind = event.smallBlind
        bigBlind = event.bigBlind
        nextBlinds = nil
        board = []
        newBoardFrom = 0
        pot = 0
        yourHoleCards = nil
        toAct = nil
        legalActions = nil
        for index in seats.indices {
            var seat = seats[index]
            if let stack = event.stacks[String(seat.seat)] { seat.stack = stack }
            seat.streetBet = 0
            seat.hasCards = false
            seat.lastAction = nil
            seat.revealed = nil
            seat.shownCards = nil
            seat.bestHand = nil
            if !seat.isEliminated { seat.status = "active" }
            seats[index] = seat
        }
    }

    private mutating func playerActed(_ event: PlayerActedEvent) {
        let previousBet = seat(event.seat)?.streetBet ?? 0
        update(event.seat) {
            $0.stack = event.stack
            $0.streetBet = event.streetBet
            if event.action == "fold" {
                $0.status = "folded"
                $0.hasCards = false
                $0.foldCount += 1
            } else if event.stack == 0 {
                $0.status = "all_in"
            }
            $0.lastAction = Self.describe(event, previousBet: previousBet)
            $0.lastActionTimedOut = event.auto == true
        }
        pot = event.pot
        toAct = nil
        legalActions = nil
    }

    private mutating func potAwarded(_ event: PotAwardedEvent) {
        // The chip counts change only when `awardWinnings()` pays them, after
        // the result has been shown. Until then the pot stays on the table.
        pendingStacks = Dictionary(uniqueKeysWithValues: event.stacks.compactMap { key, stack in
            Int(key).map { ($0, stack) }
        })
        for index in seats.indices { seats[index].streetBet = 0 }
        toAct = nil
        legalActions = nil
        resultShownAt = .now
        nextHandStartsAt = nil

        // One entry per winner. A player who wins more than one pot (the main
        // pot and a side pot) gets their total, not an entry for each pot.
        var winners: [Winner] = []
        for pot in event.pots {
            for winner in pot.winners {
                if let index = winners.firstIndex(where: { $0.seat == winner.seat }) {
                    let previous = winners[index]
                    winners[index] = Winner(seat: previous.seat, amount: previous.amount + winner.amount,
                                            hand: previous.hand)
                } else {
                    let hand = seat(winner.seat)?.bestHand ?? pot.winningHand.map(Self.handName)
                    winners.append(Winner(seat: winner.seat, amount: winner.amount, hand: hand))
                }
            }
        }
        self.winners = winners
    }

    /// "bot 4 wins 88", or "You win 88".
    func winText(_ winner: Winner) -> String {
        "\(name(of: winner.seat)) \(winner.seat == yourSeat ? "win" : "wins") \(winner.amount)"
    }

    private mutating func update(_ seat: Int, _ change: (inout TableSeat) -> Void) {
        guard let index = seats.firstIndex(where: { $0.seat == seat }) else { return }
        change(&seats[index])
    }

    static func describe(_ event: PlayerActedEvent, previousBet: Int) -> String {
        switch event.action {
        case "fold": "Fold"
        case "check": "Check"
        case "call": "Call \(event.streetBet - previousBet)"
        case "bet": "Bet \(event.streetBet)"
        case "raise": "Raise to \(event.streetBet)"
        case "all_in": "All-in \(event.streetBet)"
        default: event.action
        }
    }

    /// `two_pair` → "Two pair".
    static func handName(_ rank: String) -> String {
        let words = rank.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
