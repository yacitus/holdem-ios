import CryptoKit
import DeviceCheck
import Foundation

/// Gets and renews the service attestation token (spec §5, API §3.2 and §4.1).
///
/// Being an actor means only one renewal runs at a time: callers that need a
/// token while one is being fetched wait for the same result.
actor AttestationManager {
    typealias FixtureSink = @Sendable (AttestationFixture) async -> Void

    private let transport: HTTPTransport
    private let keychain: KeychainStore
    private let debugKey: String?
    private let fixtureSink: FixtureSink

    private var key: AttestationKeyState?
    private var token: StoredAttestationToken?
    private var renewal: Task<StoredAttestationToken, Error>?
    private var lastResult: AttestationResult?
    private var captureNextAttestation = false
    private var captureNextAssertion = false

    /// Renew the token if it expires within this many seconds.
    private let tokenMargin: TimeInterval = 60
    /// Server reasons that mean the stored key is no good and a new one should be attested.
    private let replaceKeyReasons: Set<String> = ["unknown_key", "revoked_key", "key_already_attested"]

    init(transport: HTTPTransport, keychain: KeychainStore, debugKey: String? = AppConfig.debugKey,
         fixtureSink: @escaping FixtureSink = { _ in }) {
        self.transport = transport
        self.keychain = keychain
        self.debugKey = debugKey
        self.fixtureSink = fixtureSink
        self.key = keychain.load(AttestationKeyState.self, from: .attestationKey)
        self.token = keychain.load(StoredAttestationToken.self, from: .attestationToken)
    }

    private var service: DCAppAttestService { DCAppAttestService.shared }

    private var mode: AttestationMode {
        if service.isSupported { return .appAttest }
        return debugKey == nil ? .unavailable : .debugKey
    }

    // MARK: - Public API

    func status() -> AttestationStatus {
        AttestationStatus(isSupported: service.isSupported, mode: mode, key: key, token: token,
                          lastResult: lastResult,
                          captureNextAttestation: captureNextAttestation,
                          captureNextAssertion: captureNextAssertion)
    }

    /// A token that doesn't expire in the next 60 seconds, renewing it first if needed.
    func validToken() async throws -> String {
        if let token, token.expiresAt.timeIntervalSinceNow > tokenMargin {
            return token.token
        }
        return try await renew().token
    }

    /// **Get token now**: attests a new key if none is attested, otherwise renews with an assertion.
    @discardableResult
    func renew() async throws -> StoredAttestationToken {
        if let renewal {
            return try await renewal.value
        }
        let task = Task { try await self.obtainTokenRecordingResult() }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    /// **Force new key**: discards the stored key ID and attests a new key.
    @discardableResult
    func forceNewKey() async throws -> StoredAttestationToken {
        if let renewal { _ = try? await renewal.value }
        discardKey()
        discardToken()
        return try await renew()
    }

    /// **Clear token**, or after `401 attestation_invalid`. With `ifEqualTo`,
    /// the token is only discarded if it's still the one that was rejected.
    func discardToken(ifEqualTo rejected: String? = nil) {
        if let rejected, token?.token != rejected { return }
        token = nil
        keychain.delete(.attestationToken)
    }

    func clearAll() {
        discardKey()
        discardToken()
        lastResult = nil
    }

    func setCapture(_ kind: AttestationFixture.Kind, enabled: Bool) {
        #if DEBUG
        switch kind {
        case .attestation: captureNextAttestation = enabled
        case .assertion: captureNextAssertion = enabled
        }
        #endif
    }

    // MARK: - Flow

    private func obtainTokenRecordingResult() async throws -> StoredAttestationToken {
        do {
            let newToken = try await obtainToken()
            lastResult = AttestationResult(date: Date(), error: nil)
            return newToken
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let apiError = APIError.from(error)
            lastResult = AttestationResult(date: Date(), error: apiError)
            throw apiError
        }
    }

    private func obtainToken() async throws -> StoredAttestationToken {
        guard service.isSupported else {
            if let debugKey { return try await obtainTokenWithDebugKey(debugKey) }
            throw APIError.deviceUnsupported
        }

        var challengeRetries = 1
        var keyReplacements = 1
        var serverUnavailableRetries = 3

        while true {
            let challenge = try await fetchChallenge()
            let clientDataHash = Data(SHA256.hash(data: Data(challenge.utf8)))
            do {
                if let key, key.attested {
                    return try await renewWithAssertion(key: key, challenge: challenge, clientDataHash: clientDataHash)
                } else {
                    return try await attestKey(challenge: challenge, clientDataHash: clientDataHash)
                }
            } catch let error as DCError {
                switch error.code {
                case .invalidKey where keyReplacements > 0:
                    keyReplacements -= 1
                    discardKey()
                case .serverUnavailable where serverUnavailableRetries > 0:
                    serverUnavailableRetries -= 1
                    try await Task.sleep(for: .seconds(30))
                case .featureUnsupported:
                    if let debugKey { return try await obtainTokenWithDebugKey(debugKey) }
                    throw APIError.deviceUnsupported
                default:
                    throw APIError.from(error)
                }
            } catch APIError.server(let error) {
                if error.code == "challenge_invalid", challengeRetries > 0 {
                    challengeRetries -= 1
                } else if error.code == "attestation_invalid", let reason = error.reason,
                          replaceKeyReasons.contains(reason), keyReplacements > 0 {
                    keyReplacements -= 1
                    discardKey()
                } else {
                    throw APIError.server(error)
                }
            }
        }
    }

    private func fetchChallenge() async throws -> String {
        let result = try await transport.send(Endpoint(.get, "/attest/challenge", attestation: .exempt),
                                              attestationToken: nil, accessToken: nil)
        return try result.decode(AttestationChallenge.self).challenge
    }

    /// First time: generate a key if there isn't one, attest it, and send the attestation.
    private func attestKey(challenge: String, clientDataHash: Data) async throws -> StoredAttestationToken {
        let keyId: String
        if let key, !key.attested {
            // A key generated earlier whose attestation didn't succeed. If
            // Apple won't attest it again, it throws `invalidKey` and the
            // caller replaces it.
            keyId = key.keyId
        } else {
            keyId = try await service.generateKey()
            saveKey(AttestationKeyState(keyId: keyId, attested: false, attestedAt: nil, assertionCount: nil))
        }

        let attestation = try await service.attestKey(keyId, clientDataHash: clientDataHash).base64EncodedString()
        let body = AttestRequest(challenge: challenge, keyId: keyId, attestation: attestation)

        var fixture: AttestationFixture?
        if captureNextAttestation {
            captureNextAttestation = false
            fixture = makeFixture(.attestation, challenge: challenge, keyId: keyId, object: attestation, previousCounter: nil)
        }

        let response = try await postAttest(body, fixture: fixture)
        saveKey(AttestationKeyState(keyId: keyId, attested: true, attestedAt: Date(), assertionCount: 0))
        return saveToken(response)
    }

    /// Renewal: sign the challenge with the attested key.
    private func renewWithAssertion(key: AttestationKeyState, challenge: String,
                                    clientDataHash: Data) async throws -> StoredAttestationToken {
        let previousCounter = key.assertionCount
        let assertion = try await service.generateAssertion(key.keyId, clientDataHash: clientDataHash).base64EncodedString()
        var updated = key
        updated.assertionCount = previousCounter.map { $0 + 1 }
        saveKey(updated)

        var fixture: AttestationFixture?
        if captureNextAssertion {
            captureNextAssertion = false
            fixture = makeFixture(.assertion, challenge: challenge, keyId: key.keyId, object: assertion,
                                  previousCounter: previousCounter)
        }

        let body = AttestRequest(challenge: challenge, keyId: key.keyId, assertion: assertion)
        return saveToken(try await postAttest(body, fixture: fixture))
    }

    /// Simulator: the debug key stands in for App Attest (spec §5.2).
    private func obtainTokenWithDebugKey(_ debugKey: String) async throws -> StoredAttestationToken {
        var challengeRetries = 1
        while true {
            let challenge = try await fetchChallenge()
            do {
                return saveToken(try await postAttest(AttestRequest(challenge: challenge, debugKey: debugKey), fixture: nil))
            } catch APIError.server(let error) where error.code == "challenge_invalid" && challengeRetries > 0 {
                challengeRetries -= 1
            }
        }
    }

    private func postAttest(_ body: AttestRequest, fixture: AttestationFixture?) async throws -> AttestResponse {
        do {
            let result = try await transport.send(try Endpoint(.post, "/attest", body: body, attestation: .exempt),
                                                  attestationToken: nil, accessToken: nil)
            if var fixture {
                fixture.serverResult = .init(status: result.status, code: nil)
                await fixtureSink(fixture)
            }
            return try result.decode(AttestResponse.self)
        } catch {
            if var fixture {
                let server = (error as? APIError)?.serverError
                fixture.serverResult = .init(status: server?.status, code: server?.code)
                await fixtureSink(fixture)
            }
            throw error
        }
    }

    private func makeFixture(_ kind: AttestationFixture.Kind, challenge: String, keyId: String, object: String,
                             previousCounter: Int?) -> AttestationFixture {
        AttestationFixture(kind: kind, capturedAt: Date(), environment: AppConfig.appAttestEnvironment,
                           appId: AppConfig.appId, challenge: challenge, keyId: keyId, object: object,
                           previousCounter: previousCounter, serverResult: .init(status: nil, code: nil))
    }

    // MARK: - Storage

    private func saveKey(_ newKey: AttestationKeyState) {
        key = newKey
        try? keychain.save(newKey, to: .attestationKey)
    }

    private func discardKey() {
        key = nil
        keychain.delete(.attestationKey)
    }

    private func saveToken(_ response: AttestResponse) -> StoredAttestationToken {
        let newToken = StoredAttestationToken(token: response.attestationToken, expiresAt: response.expiresAt)
        token = newToken
        try? keychain.save(newToken, to: .attestationToken)
        return newToken
    }
}
