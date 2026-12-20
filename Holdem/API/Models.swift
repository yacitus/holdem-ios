import Foundation

/// Response of register, login, and refresh (API §4.3). Unknown fields are ignored.
nonisolated struct AuthResponse: Decodable, Sendable {
    let accessToken: String
    let accessTokenExpiresAt: Date
    let refreshToken: String
    let refreshTokenExpiresAt: Date
    let user: Profile
    /// Filled in by later phases; decoded and shown as returned (spec §6).
    let wallet: JSONValue?
    let activeGame: JSONValue?
    let activeQueueEntry: JSONValue?

    var session: Session {
        Session(accessToken: accessToken, accessTokenExpiresAt: accessTokenExpiresAt,
                refreshToken: refreshToken, refreshTokenExpiresAt: refreshTokenExpiresAt)
    }
}

/// The signed-in user's profile (API §5.1, §13).
nonisolated struct Profile: Decodable, Sendable, Equatable {
    let id: String
    let username: String
    let avatarUrl: String?
    let createdAt: Date?
    let stats: JSONValue?
}

/// Both tokens and their expiry times, stored together in one Keychain item (spec §6).
nonisolated struct Session: Codable, Sendable, Equatable {
    let accessToken: String
    let accessTokenExpiresAt: Date
    let refreshToken: String
    let refreshTokenExpiresAt: Date
}

// MARK: Request bodies

nonisolated struct RegisterRequest: Encodable, Sendable {
    let email: String
    let password: String
    let username: String
}

nonisolated struct LoginRequest: Encodable, Sendable {
    let email: String
    let password: String
}

nonisolated struct RefreshRequest: Encodable, Sendable {
    let refreshToken: String
}

nonisolated struct LogoutRequest: Encodable, Sendable {
    let allSessions: Bool
}

nonisolated struct PasswordResetRequest: Encodable, Sendable {
    let email: String
}

nonisolated struct PasswordResetConfirmRequest: Encodable, Sendable {
    let token: String
    let newPassword: String
}

nonisolated struct UpdateProfileRequest: Encodable, Sendable {
    let username: String
}

/// `GET /wallet` (API §6.1). `balance` can be negative after a refunded purchase.
nonisolated struct Wallet: Decodable, Sendable, Equatable {
    let balance: Int
    /// Chips held for a queue entry that hasn't started yet.
    let escrowed: Int
}

/// `POST /wallet/daily-allotment/claim` (API §6.2).
nonisolated struct DailyAllotmentClaim: Encodable, Sendable {
    let timeZone: String
}

/// Whether the daily allotment was paid now, and the balance either way.
nonisolated struct DailyAllotmentResult: Decodable, Sendable {
    let granted: Bool
    let amount: Int?
    /// e.g. `finish_a_game` when it's paid after the first game finished today.
    let reason: String?
    let balance: Int?
}

nonisolated struct AvatarResponse: Decodable, Sendable {
    let avatarUrl: String
}

// MARK: Games (API §8)

nonisolated struct TestGameRequest: Encodable, Sendable {
    let seed: Int?
}

/// `POST /test-games` response: the new game, the user's seat, and the seed used.
nonisolated struct TestGame: Decodable, Sendable {
    let gameId: String
    let seat: Int
    let seed: Int
}

/// The two kinds of lobby: test game lobbies (API §8.8: testers only, bots
/// fill the empty seats, a seed) and regular ones (API §8.9: anyone, 2 to 5
/// players, no bots). They share their shape and most of their rules.
nonisolated enum LobbyKind: String, Sendable, Hashable {
    case test
    case regular

    /// Where its endpoints are.
    var path: String { self == .test ? "/test-games/lobbies" : "/lobbies" }
    /// The socket event sent to everyone in it when it changes (API §10.5).
    var updatedEvent: String { self == .test ? "test_game_lobby.updated" : "lobby.updated" }
    /// The error for a lobby that started, filled up, or was cancelled.
    var closedError: String { self == .test ? "test_game_lobby_closed" : "lobby_closed" }
}

/// A lobby (`TestGameLobby`, API §8.8, or `Lobby`, §8.9).
nonisolated struct GameLobby: Decodable, Sendable, Identifiable, Hashable {
    struct Player: Decodable, Sendable, Hashable, Identifiable {
        let userId: String
        let username: String
        let avatarUrl: String?
        let joinedAt: Date?
        var id: String { userId }
    }

    let id: String
    /// `waiting`, `starting`, `started` (`gameId` is set), or `cancelled`.
    let status: String
    let hostUserId: String
    /// Only test lobbies have one.
    let seed: Int?
    /// Only regular lobbies: the fewest players the host can start with.
    let minPlayers: Int?
    /// Everyone in the lobby, the host included, in the order they joined.
    let players: [Player]
    let playersJoined: Int
    let seatsTotal: Int
    let gameId: String?
    /// When cancelled: `host_left`, `host_disconnected`, or `expired`.
    let cancelReason: String?
    let createdAt: Date?
    let expiresAt: Date?

    var host: Player? { players.first { $0.userId == hostUserId } }
}

nonisolated struct GameLobbyList: Decodable, Sendable {
    let items: [GameLobby]
}

/// `GET /games/active`.
nonisolated struct ActiveGame: Decodable, Sendable {
    let gameId: String
    let gameTypeId: String?
    let yourSeat: Int?
}

// MARK: Sign in with Apple (API §4.4)

/// `GET /auth/nonce`: single use, valid for 10 minutes.
nonisolated struct AuthNonce: Decodable, Sendable {
    let nonce: String
    let expiresAt: Date
}

/// What Sign in with Apple returned, plus the nonce it was run with. Kept so
/// the same request can be sent again after `422 username_required`.
nonisolated struct AppleCredential: Sendable {
    let identityToken: String
    let authorizationCode: String?
    let nonce: String
    /// Only present the first time the user signs in to this app with Apple.
    let email: String?
}

/// Body of `POST /auth/apple` and, without `username`, `POST /me/identities/apple`.
nonisolated struct ProviderSignInRequest: Encodable, Sendable {
    let identityToken: String
    let nonce: String
    let authorizationCode: String?
    let username: String?
}

// MARK: Sign-in methods (API §5.6)

/// One sign-in method linked to the account.
nonisolated struct Identity: Decodable, Sendable, Identifiable, Equatable {
    let provider: String
    let email: String?
    let linkedAt: Date?

    var id: String { provider }
}

nonisolated struct IdentityList: Decodable, Sendable {
    let items: [Identity]
}

nonisolated struct AddPasswordRequest: Encodable, Sendable {
    let email: String
    let password: String
}

// MARK: Attestation (API §4.1)

nonisolated struct AttestationChallenge: Decodable, Sendable {
    let challenge: String
    let expiresAt: Date
}

nonisolated struct AttestRequest: Encodable, Sendable {
    let platform = "ios"
    let challenge: String
    var keyId: String?
    var attestation: String?
    var assertion: String?
    var debugKey: String?
}

nonisolated struct AttestResponse: Decodable, Sendable {
    let attestationToken: String
    let expiresAt: Date
}
