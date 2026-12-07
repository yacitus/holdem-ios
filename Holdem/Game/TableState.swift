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
    var bestHand: String?

    var id: Int { seat }
    var isEliminated: Bool { status == "eliminated" }
}

/// The table as seen by the app user, built from a `GameState` snapshot and
/// kept up to date by applying events (API §10.5). It only changes in
/// `apply`, so it can be tested without a socket.
nonisolated struct TableState: Sendable, Equatable {
    let gameId: String
    var yourSeat: Int?
    var seats: [TableSeat] = []
    var status = "in_progress"
    var smallBlind = 0
    var bigBlind = 0
    var handNumber: Int?
    var buttonSeat: Int?
    var smallBlindSeat: Int?
    var bigBlindSeat: Int?
    var board: [String] = []
    /// Every chip bet in this hand, including the current betting round.
    var pot = 0
    var yourHoleCards: [String]?
    var toAct: ToAct?
    /// How long the current turn lasts, for drawing its timer.
    var turnLength = TableState.defaultTurnLength
    /// Filled in only while it's the app user's turn.
    var legalActions: LegalActions?
    /// What happened at the end of the hand, e.g. "Bot 3 wins 400 (Two Pair)".
    var result: String?
    var standings: [Standing]?
    /// The last game event's `seq`.
    var lastSeq = 0

    init(gameId: String, yourSeat: Int?) {
        self.gameId = gameId
        self.yourSeat = yourSeat
    }

    var isYourTurn: Bool { toAct != nil && toAct?.seat == yourSeat && legalActions != nil }
    var hasEnded: Bool { status == "ended" }
    /// The app user's seat, once they've busted or forfeited.
    var yourSeatIfOut: TableSeat? {
        yourSeat.flatMap { seat($0) }.flatMap { $0.isEliminated ? $0 : nil }
    }

    /// The turn length when the app doesn't know it, e.g. after reconnecting
    /// in the middle of a turn: the server's 30 seconds.
    static let defaultTurnLength: TimeInterval = 30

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
        standings = state.standings
        lastSeq = state.seq ?? seq ?? old.lastSeq
        seats = state.seats.sorted { $0.seat < $1.seat }.map { dto in
            TableSeat(seat: dto.seat, username: dto.username ?? "Seat \(dto.seat)", avatarUrl: dto.avatarUrl,
                      stack: dto.stack, status: dto.status, connected: dto.connected ?? true,
                      streetBet: dto.streetBet ?? 0, hasCards: dto.hasCards ?? false, finishPlace: dto.finishPlace)
        }
        if state.gameTypeId == Self.testGameType { numberBots() }
        buttonSeat = state.buttonSeat
        if let hand = state.hand {
            handNumber = hand.handNumber
            buttonSeat = hand.buttonSeat
            smallBlindSeat = hand.smallBlindSeat
            bigBlindSeat = hand.bigBlindSeat
            board = hand.board
            // `pots` leaves out this betting round's bets, which are per seat.
            pot = hand.pots.reduce(0) { $0 + $1.amount } + seats.reduce(0) { $0 + $1.streetBet }
            yourHoleCards = hand.yourHoleCards
            toAct = hand.toAct
            legalActions = hand.toAct?.seat == yourSeat ? hand.yourLegalActions : nil
        }
    }

    /// The game type of test games against bots (test games guide §3).
    static let testGameType = "gt_test_bots"

    /// In a test game every other seat is a bot, with a random username like
    /// `bot_3fa9c2e1b07d`. Shows them as "bot 1" to "bot 4" instead,
    /// clockwise from the app user's left.
    private mutating func numberBots() {
        guard let yourSeat else { return }
        let count = seats.count
        let others = seats.indices
            .filter { seats[$0].seat != yourSeat }
            .sorted { ((seats[$0].seat - yourSeat) % count + count) % count < ((seats[$1].seat - yourSeat) % count + count) % count }
        for (number, index) in others.enumerated() {
            seats[index].username = "bot \(number + 1)"
        }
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
            board = event.board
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
            for shown in try decode(HandsRevealedEvent.self).hands {
                update(shown.seat) {
                    $0.revealed = shown.holeCards
                    $0.bestHand = shown.bestHand?.description
                }
            }
        case "pot.awarded":
            potAwarded(try decode(PotAwardedEvent.self))
        case "hand.ended":
            toAct = nil
            legalActions = nil
        case "blinds.increased":
            // The new blinds start with the next hand, and `hand.started` carries them.
            break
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
            standings = try decode(GameEndedEvent.self).standings
            status = "ended"
            toAct = nil
            legalActions = nil
        default:
            return false
        }
        return true
    }

    private mutating func handStarted(_ event: HandStartedEvent) {
        handNumber = event.handNumber
        buttonSeat = event.buttonSeat
        smallBlindSeat = event.smallBlindSeat
        bigBlindSeat = event.bigBlindSeat
        smallBlind = event.smallBlind
        bigBlind = event.bigBlind
        board = []
        pot = 0
        yourHoleCards = nil
        toAct = nil
        legalActions = nil
        result = nil
        for index in seats.indices {
            var seat = seats[index]
            if let stack = event.stacks[String(seat.seat)] { seat.stack = stack }
            seat.streetBet = 0
            seat.hasCards = false
            seat.lastAction = nil
            seat.revealed = nil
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
        for (key, stack) in event.stacks {
            if let seat = Int(key) { update(seat) { $0.stack = stack } }
        }
        for index in seats.indices { seats[index].streetBet = 0 }
        pot = 0
        toAct = nil
        legalActions = nil

        // One line per winner. A player who wins more than one pot (the main
        // pot and a side pot) gets their total, not a line for each pot.
        var winners: [(seat: Int, amount: Int, hand: String?)] = []
        for pot in event.pots {
            for winner in pot.winners {
                if let index = winners.firstIndex(where: { $0.seat == winner.seat }) {
                    winners[index].amount += winner.amount
                } else {
                    let hand = seat(winner.seat)?.bestHand ?? pot.winningHand.map(Self.handName)
                    winners.append((winner.seat, winner.amount, hand))
                }
            }
        }
        result = winners.map { winner in
            let verb = winner.seat == yourSeat ? "win" : "wins"
            var line = "\(name(of: winner.seat)) \(verb) \(winner.amount)"
            if let hand = winner.hand { line += "\n(\(hand))" }
            return line
        }.joined(separator: "\n")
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
