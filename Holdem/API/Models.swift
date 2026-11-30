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
