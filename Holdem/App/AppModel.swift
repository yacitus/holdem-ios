import Foundation
import Observation

/// App-wide state for the UI: whether the user is signed in, the game being
/// played, and the shared services every screen uses.
@Observable
final class AppModel {
    enum SessionState {
        /// Confirming stored tokens with `GET /me` at launch.
        case checking
        case signedOut
        case signedIn
    }

    /// A password reset token from a `pokerserver://password-reset?token=…` link.
    struct ResetLink: Identifiable {
        let id = UUID()
        let token: String
    }

    var resetLink: ResetLink?
    private(set) var sessionState: SessionState = .checking
    var profile: Profile?
    /// Shown on the login screen, for example "Your session has ended. Log in again."
    var signedOutNotice: String?
    /// An error from confirming the stored session at launch.
    var launchError: APIError?
    /// The game on screen, if one is being played.
    private(set) var game: GameSession?
    /// The user's chips (the wallet's balance), shown on the home screen.
    /// `nil` until it's been loaded.
    private(set) var chips: Int?

    let requestLog = RequestLog()
    let fixtures = FixtureStore()
    let client: APIClient
    let attestation: AttestationManager

    init() {
        let keychain = KeychainStore(service: AppConfig.keychainService)
        let requestLog = self.requestLog
        let fixtures = self.fixtures
        let transport = HTTPTransport { entry in await requestLog.append(entry) }
        let attestation = AttestationManager(transport: transport, keychain: keychain) { fixture in
            await fixtures.save(fixture)
        }
        self.attestation = attestation
        self.client = APIClient(transport: transport, attestation: attestation, keychain: keychain)
    }

    /// At launch: if tokens are stored, confirm the session with `GET /me`
    /// (refreshing first if needed), then show the profile.
    func start() async {
        #if DEBUG
        // The home screen's sample sets up its own state.
        if HomePreview.isLaunched { return }
        #endif
        await client.setSessionEndedHandler { [weak self] reason in
            await self?.sessionEnded(reason)
        }
        guard await client.hasSession else {
            sessionState = .signedOut
            return
        }
        do {
            profile = try await client.me()
            sessionState = .signedIn
            await refreshChips()
        } catch {
            if await client.hasSession {
                // For example no network: stay signed in and let the profile retry.
                launchError = APIError.from(error)
                sessionState = .signedIn
            }
        }
    }

    func didAuthenticate(_ response: AuthResponse) {
        profile = response.user
        signedOutNotice = nil
        launchError = nil
        sessionState = .signedIn
        Task { await refreshChips() }
    }

    func signedOut(notice: String? = nil) {
        leaveGame()
        profile = nil
        chips = nil
        signedOutNotice = notice
        sessionState = .signedOut
    }

    private func sessionEnded(_ reason: SessionEndReason) {
        signedOut(notice: "Your session has ended. Log in again.")
    }

    /// Handles `pokerserver://password-reset?token=…`.
    func handle(url: URL) {
        guard url.scheme == "pokerserver", url.host() == "password-reset" else { return }
        let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "token" }?.value ?? ""
        resetLink = ResetLink(token: token)
    }

    // MARK: - Game

    /// Opens the table for a game and connects to it.
    func openGame(id: String, yourSeat: Int?, seed: Int?) {
        if game?.gameId == id { return }
        leaveGame()
        let session = GameSession(gameId: id, yourSeat: yourSeat, seed: seed, client: client)
        game = session
        session.start()
    }

    /// Closes the table. The game itself goes on until it ends or the user forfeits.
    func leaveGame() {
        guard let game else { return }
        game.stop()
        self.game = nil
        // Winnings, and the daily allotment for a finished game (paid
        // shortly after), change the balance: check now and again shortly.
        Task {
            await refreshChips()
            try? await Task.sleep(for: .seconds(4))
            await refreshChips()
        }
    }

    // MARK: - Chips

    /// Updates `chips`. Claims the daily allotment first (API §6.2: on every
    /// launch and return to the foreground), which also returns the balance.
    func refreshChips() async {
        guard sessionState == .signedIn else { return }
        if let result = try? await client.claimDailyAllotment(), let balance = result.balance {
            chips = balance
        } else if let wallet = try? await client.wallet() {
            chips = wallet.balance
        }
    }

    /// The app came back to the foreground.
    func becameActive() {
        Task { await refreshChips() }
    }

    #if DEBUG
    /// For the home screen's sample (`-homePreview`): signed in, without the server.
    func showSampleHome(username: String, chips: Int) {
        profile = Profile(id: "usr_sample", username: username, avatarUrl: nil, createdAt: nil, stats: nil)
        self.chips = chips
        sessionState = .signedIn
    }

    /// Changes the balance shown, to try its animations.
    func setSampleChips(_ chips: Int) { self.chips = chips }
    #endif
}
