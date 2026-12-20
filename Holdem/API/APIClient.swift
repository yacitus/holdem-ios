import Foundation

/// Why the app's session ended without the user asking (spec §6).
nonisolated enum SessionEndReason: Sendable {
    /// `401 refresh_token_invalid`: the refresh token is unknown, expired, revoked, or reused.
    case refreshTokenInvalid
    /// `401 unauthenticated` on a signed-in request: the session was revoked.
    case revoked
}

/// Does every API request (spec §4). Adds the attestation token and access
/// token, renews them when needed, and retries once after
/// `attestation_invalid` or `token_expired`.
///
/// Being an actor means only one token refresh runs at a time: callers that
/// need one while it's in progress wait for the same result.
actor APIClient {
    let attestation: AttestationManager
    private let transport: HTTPTransport
    private let keychain: KeychainStore

    private var session: Session?
    private var refreshTask: Task<Session, Error>?
    private var sessionEndedHandler: (@Sendable (SessionEndReason) async -> Void)?

    /// Renew the access token if it expires within this many seconds.
    private let accessTokenMargin: TimeInterval = 30
    /// A refresh that got no response may be retried only within this window (API §3.1).
    private let refreshRetryWindow: TimeInterval = 30

    init(transport: HTTPTransport, attestation: AttestationManager, keychain: KeychainStore) {
        self.transport = transport
        self.attestation = attestation
        self.keychain = keychain
        self.session = keychain.load(Session.self, from: .session)
    }

    func setSessionEndedHandler(_ handler: @escaping @Sendable (SessionEndReason) async -> Void) {
        sessionEndedHandler = handler
    }

    var hasSession: Bool { session != nil }

    var currentSession: Session? { session }

    // MARK: - Accounts and authentication (API §4)

    func register(email: String, password: String, username: String) async throws -> AuthResponse {
        let endpoint = try Endpoint(.post, "/auth/register",
                                    body: RegisterRequest(email: email, password: password, username: username))
        let response = try await send(endpoint).decode(AuthResponse.self)
        try store(response.session)
        return response
    }

    func login(email: String, password: String) async throws -> AuthResponse {
        let endpoint = try Endpoint(.post, "/auth/login", body: LoginRequest(email: email, password: password))
        let response = try await send(endpoint).decode(AuthResponse.self)
        try store(response.session)
        return response
    }

    /// `POST /auth/logout`. Stored tokens are cleared whatever happens, so the
    /// app never stays half signed in (spec §3.4).
    func logout(allSessions: Bool) async throws {
        defer { clearSession() }
        guard session != nil else { return }
        let endpoint = try Endpoint(.post, "/auth/logout", body: LogoutRequest(allSessions: allSessions),
                                    auth: .required, idempotencyKey: UUID().uuidString)
        _ = try await send(endpoint)
    }

    func requestPasswordReset(email: String) async throws {
        _ = try await send(try Endpoint(.post, "/auth/password-reset", body: PasswordResetRequest(email: email)))
    }

    /// On `204` the server has revoked every session, so stored tokens are cleared.
    func confirmPasswordReset(token: String, newPassword: String) async throws {
        _ = try await send(try Endpoint(.post, "/auth/password-reset/confirm",
                                        body: PasswordResetConfirmRequest(token: token, newPassword: newPassword)))
        clearSession()
    }

    // MARK: - Sign in with Apple (API §4.4)

    /// `GET /auth/nonce`. Single use; a `422 username_required` answer doesn't use it up.
    func authNonce() async throws -> AuthNonce {
        try await send(Endpoint(.get, "/auth/nonce")).decode(AuthNonce.self)
    }

    /// `POST /auth/apple`. Leave `username` out on the first try; after
    /// `422 username_required`, send the same credential again with one.
    func signInWithApple(_ credential: AppleCredential, username: String? = nil) async throws -> AuthResponse {
        let body = ProviderSignInRequest(identityToken: credential.identityToken, nonce: credential.nonce,
                                         authorizationCode: credential.authorizationCode, username: username)
        let response = try await send(try Endpoint(.post, "/auth/apple", body: body)).decode(AuthResponse.self)
        try store(response.session)
        return response
    }

    // MARK: - Sign-in methods (API §5.6)

    func identities() async throws -> [Identity] {
        try await send(Endpoint(.get, "/me/identities", auth: .required)).decode(IdentityList.self).items
    }

    /// `POST /me/identities/apple`. The credential needs a fresh nonce.
    func linkApple(_ credential: AppleCredential) async throws -> Identity {
        let body = ProviderSignInRequest(identityToken: credential.identityToken, nonce: credential.nonce,
                                         authorizationCode: credential.authorizationCode, username: nil)
        let endpoint = try Endpoint(.post, "/me/identities/apple", body: body,
                                    auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(Identity.self)
    }

    /// `POST /me/identities/password`, for accounts created with Apple.
    func addPassword(email: String, password: String) async throws -> Identity {
        let endpoint = try Endpoint(.post, "/me/identities/password",
                                    body: AddPasswordRequest(email: email, password: password),
                                    auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(Identity.self)
    }

    /// `DELETE /me/identities/{provider}`. Unlinking Apple also revokes the
    /// user's Apple authorization on the server.
    func unlinkIdentity(provider: String) async throws {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let name = provider.addingPercentEncoding(withAllowedCharacters: allowed) ?? provider
        _ = try await send(Endpoint(.delete, "/me/identities/\(name)",
                                    auth: .required, idempotencyKey: UUID().uuidString))
    }

    // MARK: - Profile (API §5)

    /// `DELETE /me` (API §5.7). On `202` every session is revoked, so stored
    /// tokens are cleared.
    func deleteAccount() async throws {
        _ = try await send(Endpoint(.delete, "/me", auth: .required, idempotencyKey: UUID().uuidString))
        clearSession()
    }

    func me() async throws -> Profile {
        try await send(Endpoint(.get, "/me", auth: .required)).decode(Profile.self)
    }

    /// `PATCH /me`. Each call is a new user action, so it gets a new idempotency key.
    func updateUsername(_ username: String) async throws -> Profile {
        let endpoint = try Endpoint(.patch, "/me", body: UpdateProfileRequest(username: username),
                                    auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(Profile.self)
    }

    /// `GET /wallet`: the user's chips.
    func wallet() async throws -> Wallet {
        try await send(Endpoint(.get, "/wallet", auth: .required)).decode(Wallet.self)
    }

    /// `POST /wallet/daily-allotment/claim` with the device's time zone
    /// (API §6.2): call it on every launch and return to the foreground.
    func claimDailyAllotment() async throws -> DailyAllotmentResult {
        let endpoint = try Endpoint(.post, "/wallet/daily-allotment/claim",
                                    body: DailyAllotmentClaim(timeZone: TimeZone.current.identifier),
                                    auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(DailyAllotmentResult.self)
    }

    /// `PUT /me/avatar` with the image bytes. Returns the new avatar URL.
    func uploadAvatar(_ image: Data, contentType: String) async throws -> String {
        let endpoint = Endpoint(.put, "/me/avatar", rawBody: image, contentType: contentType,
                                auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(AvatarResponse.self).avatarUrl
    }

    // MARK: - Games (API §8)

    /// `POST /test-games` (staging only). Leave `seed` out for a random game.
    func createTestGame(seed: Int?) async throws -> TestGame {
        let endpoint = try Endpoint(.post, "/test-games", body: TestGameRequest(seed: seed),
                                    auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(TestGame.self)
    }

    // MARK: - Lobbies (API §8.8 for test games, §8.9 for regular ones; staging only)

    /// `GET …/lobbies`: the waiting lobbies, newest first.
    func lobbies(_ kind: LobbyKind) async throws -> [GameLobby] {
        try await send(Endpoint(.get, kind.path, auth: .required)).decode(GameLobbyList.self).items
    }

    /// `POST …/lobbies`: opens a lobby with the user as its host. A test
    /// lobby takes a seed (or `nil` for a random one).
    func openLobby(_ kind: LobbyKind, seed: Int? = nil) async throws -> GameLobby {
        let endpoint = kind == .test
            ? try Endpoint(.post, kind.path, body: TestGameRequest(seed: seed),
                           auth: .required, idempotencyKey: UUID().uuidString)
            : Endpoint(.post, kind.path, auth: .required, idempotencyKey: UUID().uuidString)
        return try await send(endpoint).decode(GameLobby.self)
    }

    /// `GET …/lobbies/{id}`, in any status.
    func lobby(_ kind: LobbyKind, id: String) async throws -> GameLobby {
        try await send(Endpoint(.get, "\(kind.path)/\(Self.pathSegment(id))", auth: .required))
            .decode(GameLobby.self)
    }

    /// `POST …/lobbies/{id}/join`. If the user is the fifth player, the game
    /// starts and the lobby comes back `started`.
    func joinLobby(_ kind: LobbyKind, id: String) async throws -> GameLobby {
        try await send(Endpoint(.post, "\(kind.path)/\(Self.pathSegment(id))/join",
                                auth: .required, idempotencyKey: UUID().uuidString))
            .decode(GameLobby.self)
    }

    /// `POST …/lobbies/{id}/leave`. If the host leaves, the lobby is cancelled.
    func leaveLobby(_ kind: LobbyKind, id: String) async throws {
        _ = try await send(Endpoint(.post, "\(kind.path)/\(Self.pathSegment(id))/leave",
                                    auth: .required, idempotencyKey: UUID().uuidString))
    }

    /// `POST …/lobbies/{id}/start` (the host only): starts the game now. In
    /// a test lobby bots take the empty seats; a regular one needs at least
    /// `minPlayers` (`409 not_enough_players`).
    func startLobby(_ kind: LobbyKind, id: String) async throws -> GameLobby {
        try await send(Endpoint(.post, "\(kind.path)/\(Self.pathSegment(id))/start",
                                auth: .required, idempotencyKey: UUID().uuidString))
            .decode(GameLobby.self)
    }

    /// `GET /games/active`: the game the user is seated in, or `nil` (`404 no_active_game`).
    func activeGame() async throws -> ActiveGame? {
        do {
            return try await send(Endpoint(.get, "/games/active", auth: .required)).decode(ActiveGame.self)
        } catch APIError.server(let error) where error.code == "no_active_game" {
            return nil
        }
    }

    /// `POST /games/{id}/forfeit`.
    func forfeit(gameId: String) async throws {
        _ = try await send(Endpoint(.post, "/games/\(Self.pathSegment(gameId))/forfeit",
                                    auth: .required, idempotencyKey: UUID().uuidString))
    }

    // MARK: - WebSocket credentials (API §10.1)

    /// An access token for opening the WebSocket.
    func socketAccessToken() async throws -> String {
        try await validAccessToken()
    }

    /// Refreshes the session now and returns the new access token, for
    /// `auth.expiring` and close code `4002`.
    func renewAccessToken() async throws -> String {
        try await refreshSession(replacing: session?.accessToken).accessToken
    }

    private static func pathSegment(_ value: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// `GET /users/{id}`, decoded loosely so the app can show exactly which fields came back.
    func publicProfile(userId: String) async throws -> [String: JSONValue] {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let id = userId.addingPercentEncoding(withAllowedCharacters: allowed) ?? userId
        return try await send(Endpoint(.get, "/users/\(id)", auth: .required)).decode([String: JSONValue].self)
    }

    /// `GET /me` with no `X-App-Attestation` header and no retries, to check
    /// that the server answers `401 attestation_required` (spec §3.5).
    func sendMeWithoutAttestation() async throws -> HTTPResult {
        try await transport.send(Endpoint(.get, "/me", auth: .required, attestation: .omitted),
                                 attestationToken: nil, accessToken: session?.accessToken)
    }

    // MARK: - Stored state

    func clearSession() {
        session = nil
        keychain.delete(.session)
    }

    /// Deletes tokens, the attestation key ID, and the attestation token (spec §3.6).
    func clearAllStoredState() async {
        clearSession()
        await attestation.clearAll()
    }

    private func store(_ newSession: Session) throws {
        session = newSession
        do {
            try keychain.save(newSession, to: .session)
        } catch {
            throw APIError.local("Couldn't save the session in the Keychain: \(error)")
        }
    }

    private func endSession(_ reason: SessionEndReason) async {
        clearSession()
        await sessionEndedHandler?(reason)
    }

    // MARK: - Request flow (spec §4)

    func send(_ endpoint: Endpoint) async throws -> HTTPResult {
        var renewedAttestation = false
        var refreshedToken = false
        var inProgressRetries = 0

        while true {
            // 1. An attestation token that doesn't expire in the next 60 seconds.
            let attestationToken = endpoint.attestation == .required ? try await attestation.validToken() : nil
            // 2. An access token that doesn't expire in the next 30 seconds.
            let accessToken = endpoint.auth == .required ? try await validAccessToken() : nil

            do {
                // 3. Send the request.
                return try await transport.send(endpoint, attestationToken: attestationToken, accessToken: accessToken)
            } catch APIError.server(let error) {
                switch error.code {
                case "attestation_invalid" where endpoint.attestation == .required && !renewedAttestation:
                    // 4. Get a new attestation token and retry once.
                    renewedAttestation = true
                    await attestation.discardToken(ifEqualTo: attestationToken)
                case "token_expired" where endpoint.auth == .required && !refreshedToken:
                    // 5. Refresh and retry once.
                    refreshedToken = true
                    _ = try await refreshSession(replacing: accessToken)
                case "unauthenticated" where endpoint.auth == .required:
                    await endSession(.revoked)
                    throw APIError.server(error)
                case "request_in_progress" where endpoint.idempotencyKey != nil && inProgressRetries < 3:
                    // Retry after Retry-After with the same idempotency key (spec §7).
                    inProgressRetries += 1
                    try await Task.sleep(for: .seconds(min(error.retryAfter ?? 1, 5)))
                default:
                    // 6. Anything else goes to the caller.
                    throw APIError.server(error)
                }
            }
        }
    }

    private func validAccessToken() async throws -> String {
        guard let current = session else { throw APIError.notSignedIn }
        if current.accessTokenExpiresAt.timeIntervalSinceNow > accessTokenMargin {
            return current.accessToken
        }
        return try await refreshSession(replacing: nil).accessToken
    }

    /// Refreshes the session, or waits for a refresh that's already running.
    ///
    /// - Parameter staleAccessToken: the access token the server rejected. If
    ///   another caller has already replaced it, there's no need to refresh again.
    private func refreshSession(replacing staleAccessToken: String?) async throws -> Session {
        if let refreshTask {
            return try await refreshTask.value
        }
        guard let current = session else { throw APIError.notSignedIn }
        if let staleAccessToken, current.accessToken != staleAccessToken,
           current.accessTokenExpiresAt.timeIntervalSinceNow > accessTokenMargin {
            return current
        }

        let task = Task { try await self.performRefresh(using: current.refreshToken) }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh(using refreshToken: String) async throws -> Session {
        let endpoint = try Endpoint(.post, "/auth/refresh", body: RefreshRequest(refreshToken: refreshToken))
        let started = Date()
        var retriedAfterNetworkFailure = false

        while true {
            do {
                // `send` handles attestation renewal. The server checks
                // attestation before the refresh token, so that retry doesn't
                // use up the refresh token.
                let response = try await send(endpoint).decode(AuthResponse.self)
                // Replace both tokens at once; the old refresh token no longer works.
                try store(response.session)
                return response.session
            } catch APIError.network(let description) {
                // No response: the server may have rotated the token and the
                // answer was lost. Sending the same token again is safe once,
                // within 30 seconds (API §3.1). Later, it would revoke the session.
                guard !retriedAfterNetworkFailure,
                      Date().timeIntervalSince(started) < refreshRetryWindow else {
                    throw APIError.network(description)
                }
                retriedAfterNetworkFailure = true
            } catch APIError.server(let error) where error.code == "refresh_token_invalid" {
                await endSession(.refreshTokenInvalid)
                throw APIError.server(error)
            }
        }
    }
}
