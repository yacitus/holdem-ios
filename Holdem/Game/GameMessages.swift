import Foundation

// Messages of the real-time API (API §10) and the `GameState` (API §13).
// Unknown fields and event types are ignored (API §2).

// MARK: - Envelope

/// The parts of every server message needed to route it.
nonisolated struct ServerEnvelope: Decodable, Sendable {
    struct ErrorBody: Decodable, Sendable {
        let code: String
        let message: String?
    }

    let type: String
    let gameId: String?
    let seq: Int?
    let requestId: String?
    let error: ErrorBody?
    /// When the server sent the message.
    let ts: Date?
}

/// Decodes a message's `data` as `T`.
nonisolated struct ServerPayload<T: Decodable>: Decodable {
    let data: T
}

/// A client message: `{ "type", "requestId", "data" }`.
nonisolated struct ClientMessage<T: Encodable>: Encodable {
    let type: String
    let requestId: String
    let data: T
}

nonisolated struct ResyncData: Encodable, Sendable {
    let gameId: String
    let lastSeq: Int
}

nonisolated struct ActionData: Encodable, Sendable {
    let gameId: String
    let handNumber: Int
    let actionId: String
    let action: String
    let amount: Int?
}

/// Shows some of the player's hole cards after a hand (API §11.8).
nonisolated struct ShowCardsData: Encodable, Sendable {
    let gameId: String
    let handNumber: Int
    let cards: [String]
}

nonisolated struct GameIdData: Encodable, Sendable {
    let gameId: String
}

nonisolated struct AuthRenewData: Encodable, Sendable {
    let accessToken: String
}

// MARK: - GameState (API §13)

nonisolated struct GameStateDTO: Decodable, Sendable {
    struct Blinds: Decodable, Sendable {
        let level: Int?
        let smallBlind: Int
        let bigBlind: Int
        /// When the blinds next double; `nil` for levels counted in hands.
        let nextIncreaseAt: Date?
    }

    struct Seat: Decodable, Sendable {
        let seat: Int
        let userId: String?
        let username: String?
        let avatarUrl: String?
        let stack: Int
        let status: String
        let connected: Bool?
        let finishPlace: Int?
        let streetBet: Int?
        let hasCards: Bool?
    }

    struct Pot: Decodable, Sendable {
        let amount: Int
    }

    struct Hand: Decodable, Sendable {
        let handNumber: Int
        let buttonSeat: Int
        let smallBlindSeat: Int?
        let bigBlindSeat: Int?
        let street: String?
        let board: [String]
        let pots: [Pot]
        let yourHoleCards: [String]?
        let toAct: ToAct?
        let yourLegalActions: LegalActions?
    }

    struct LastHand: Decodable, Sendable {
        let handNumber: Int
        let yourHoleCards: [String]?
        let shownCards: [CardsShownEvent.Shown]?
    }

    let gameId: String
    let gameTypeId: String?
    let status: String
    let seq: Int?
    let blinds: Blinds?
    let seats: [Seat]
    let yourSeat: Int?
    let hand: Hand?
    /// Between hands (and after the game ends): the hand just played, for
    /// showing cards after it (API §11.8).
    let lastHand: LastHand?
    let standings: [Standing]?
    /// Only in `game.started`: the first hand's button.
    let buttonSeat: Int?
}

nonisolated struct ToAct: Decodable, Sendable, Equatable {
    let seat: Int
    let actionId: String
    let deadline: Date?
    let timeoutAction: String?
}

/// What the player whose turn it is may do.
nonisolated struct LegalActions: Decodable, Sendable, Equatable {
    struct Option: Decodable, Sendable, Equatable {
        let action: String
        let amount: Int?
        let min: Int?
        let max: Int?
    }

    let toCall: Int
    let actions: [Option]

    func option(_ name: String) -> Option? { actions.first { $0.action == name } }
}

nonisolated struct Standing: Decodable, Sendable, Equatable {
    let place: Int
    let userId: String?
    let seat: Int
    let payout: Int?
}

// MARK: - Event data (API §10.5)

nonisolated struct HandStartedEvent: Decodable, Sendable {
    let handNumber: Int
    let buttonSeat: Int
    let smallBlindSeat: Int?
    let bigBlindSeat: Int?
    let smallBlind: Int
    let bigBlind: Int
    let stacks: [String: Int]
}

nonisolated struct BlindsPostedEvent: Decodable, Sendable {
    struct Post: Decodable, Sendable {
        let seat: Int
        let type: String
        let amount: Int
        let allIn: Bool?
    }

    let posts: [Post]
    let pot: Int
}

nonisolated struct CardsDealtEvent: Decodable, Sendable {
    let holeCards: [String]?
    let seatsDealt: [Int]
}

nonisolated struct ActionRequiredEvent: Decodable, Sendable {
    let seat: Int
    let actionId: String
    let deadline: Date?
    let timeoutAction: String?
    let legalActions: LegalActions?
}

nonisolated struct PlayerActedEvent: Decodable, Sendable {
    let seat: Int
    let action: String
    let amount: Int?
    let streetBet: Int
    let stack: Int
    let pot: Int
    let auto: Bool?
}

nonisolated struct StreetDealtEvent: Decodable, Sendable {
    let street: String
    let board: [String]
}

nonisolated struct BetReturnedEvent: Decodable, Sendable {
    let seat: Int
    let amount: Int
}

nonisolated struct HandsRevealedEvent: Decodable, Sendable {
    struct Shown: Decodable, Sendable {
        struct BestHand: Decodable, Sendable {
            let description: String?
        }

        let seat: Int
        let holeCards: [String]
        let bestHand: BestHand?
    }

    /// `showdown`, or `all_in` when no more betting is possible and the rest
    /// of the board is about to be dealt.
    let reason: String?
    let hands: [Shown]
}

nonisolated struct PotAwardedEvent: Decodable, Sendable {
    struct Pot: Decodable, Sendable {
        struct Winner: Decodable, Sendable {
            let seat: Int
            let amount: Int
        }

        let amount: Int
        let winners: [Winner]
        let winningHand: String?
    }

    let pots: [Pot]
    let stacks: [String: Int]
}

nonisolated struct HandEndedEvent: Decodable, Sendable {
    let handNumber: Int
    let nextHandStartsAt: Date?
}

nonisolated struct BlindsIncreasedEvent: Decodable, Sendable {
    let level: Int?
    let smallBlind: Int
    let bigBlind: Int
    let nextIncreaseAt: Date?
}

nonisolated struct PlayerConnectionEvent: Decodable, Sendable {
    let seat: Int
    let connected: Bool
}

nonisolated struct PlayerEliminatedEvent: Decodable, Sendable {
    let seat: Int
    let finishPlace: Int?
    let reason: String?
}

nonisolated struct GameEndedEvent: Decodable, Sendable {
    let standings: [Standing]
    /// Until when players can show their cards from the last hand.
    let showCardsUntil: Date?
}

/// A player showed cards after the hand (API §11.8). `cards` is all they've
/// shown from it so far, in the order dealt.
nonisolated struct CardsShownEvent: Decodable, Sendable {
    struct Shown: Decodable, Sendable {
        let seat: Int
        let cards: [String]
    }

    let handNumber: Int
    let seat: Int
    let cards: [String]
}

nonisolated struct ForfeitAck: Decodable, Sendable {
    let finishPlace: Int?
    let payout: Int?
}
