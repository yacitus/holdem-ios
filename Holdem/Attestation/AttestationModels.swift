import Foundation

/// The App Attest key, stored in the Keychain.
nonisolated struct AttestationKeyState: Codable, Sendable, Equatable {
    /// Base64 key ID from `generateKey()`, sent to the server unchanged.
    var keyId: String
    var attested: Bool
    var attestedAt: Date?
    /// Assertions generated with this key since it was attested, which is the
    /// key's last counter value. `nil` if it isn't known.
    var assertionCount: Int?
}

/// The service attestation token from `POST /attest`.
nonisolated struct StoredAttestationToken: Codable, Sendable, Equatable {
    let token: String
    let expiresAt: Date

    /// The JWT payload's claims, decoded for display only. The app doesn't verify the token.
    var claims: [String: JSONValue] {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let value = try? JSONDecoder().decode([String: JSONValue].self, from: data) else { return [:] }
        return value
    }
}

nonisolated enum AttestationMode: String, Sendable {
    case appAttest = "App Attest"
    case debugKey = "Debug key"
    case unavailable = "Unavailable"
}

/// The outcome of the last `POST /attest`.
nonisolated struct AttestationResult: Sendable {
    let date: Date
    let error: APIError?

    var summary: String {
        guard let error else { return "Success" }
        if let server = error.serverError {
            return "\(server.status) \(server.code)" + (server.reason.map { ", reason \($0)" } ?? "")
        }
        return error.displayMessage
    }
}

/// A snapshot of everything the Attestation screen shows (spec §3.5).
nonisolated struct AttestationStatus: Sendable {
    let isSupported: Bool
    let mode: AttestationMode
    let key: AttestationKeyState?
    let token: StoredAttestationToken?
    let lastResult: AttestationResult?
    let captureNextAttestation: Bool
    let captureNextAssertion: Bool
}

/// A real App Attest attestation or assertion, with everything needed to
/// verify it again later in the server's tests (spec §8.2).
nonisolated struct AttestationFixture: Encodable, Sendable {
    enum Kind: String, Sendable {
        case attestation
        case assertion
    }

    struct ServerResult: Encodable, Sendable {
        let status: Int?
        let code: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(status, forKey: .status)
            try container.encode(code, forKey: .code)
        }

        private enum CodingKeys: String, CodingKey { case status, code }
    }

    let kind: Kind
    let capturedAt: Date
    let environment: String
    let appId: String
    let challenge: String
    let keyId: String
    /// The base64 attestation or assertion.
    let object: String
    let previousCounter: Int?
    var serverResult: ServerResult

    private enum CodingKeys: String, CodingKey {
        case kind, capturedAt, environment, appId, challenge, keyId, attestation, assertion, previousCounter, serverResult
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encode(capturedAt, forKey: .capturedAt)
        try container.encode(environment, forKey: .environment)
        try container.encode(appId, forKey: .appId)
        try container.encode(challenge, forKey: .challenge)
        try container.encode(keyId, forKey: .keyId)
        switch kind {
        case .attestation:
            try container.encode(object, forKey: .attestation)
        case .assertion:
            try container.encode(object, forKey: .assertion)
            try container.encodeIfPresent(previousCounter, forKey: .previousCounter)
        }
        try container.encode(serverResult, forKey: .serverResult)
    }
}
