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

    enum Tab: Hashable {
        case account, game
    }

    /// A password reset token from a `pokerserver://password-reset?token=…` link.
    struct ResetLink: Identifiable {
        let id = UUID()
        let token: String
    }

    var selectedTab: Tab = .account
    var resetLink: ResetLink?
    private(set) var sessionState: SessionState = .checking
    var profile: Profile?
    /// Shown on the login screen, for example "Your session has ended. Log in again."
    var signedOutNotice: String?
    /// An error from confirming the stored session at launch.
    var launchError: APIError?
    /// The game on screen in the Game tab.
    private(set) var game: GameSession?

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
    }

    func signedOut(notice: String? = nil) {
        leaveGame()
        profile = nil
        signedOutNotice = notice
        sessionState = .signedOut
        selectedTab = .account
    }

    private func sessionEnded(_ reason: SessionEndReason) {
        signedOut(notice: "Your session has ended. Log in again.")
    }

    /// Handles `pokerserver://password-reset?token=…`.
    func handle(url: URL) {
        guard url.scheme == "pokerserver", url.host() == "password-reset" else { return }
        let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "token" }?.value ?? ""
        selectedTab = .account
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
        game?.stop()
        game = nil
    }
}
