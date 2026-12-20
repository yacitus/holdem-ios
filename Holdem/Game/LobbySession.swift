import Foundation
import Observation

/// A lobby the user is in (API §8.8, §8.9), kept up to date over the
/// WebSocket.
///
/// The server sends `test_game_lobby.updated` (or `lobby.updated`) to
/// everyone in a lobby when
/// someone joins or leaves, when it starts, and when it's cancelled. The
/// host's app must stay connected too: a lobby whose host has had no socket
/// for about a minute is cancelled. After each (re)connect, the lobby is
/// fetched again, in case an event was missed.
///
/// There's one socket per user (API §10.1), so stop this before opening the
/// game.
@MainActor
@Observable
final class LobbySession {
    let kind: LobbyKind
    private(set) var lobby: GameLobby
    /// Set while the socket is down and reconnecting, or once it has given up.
    private(set) var connectionProblem: String?

    private let client: APIClient
    private let urlSession = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var receiveLoop: Task<Void, Never>?
    private var attempt = 0
    private var closedByUs = false

    init(kind: LobbyKind, lobby: GameLobby, client: APIClient) {
        self.kind = kind
        self.lobby = lobby
        self.client = client
    }

    var isOpen: Bool { lobby.status == "waiting" || lobby.status == "starting" }

    /// Replaces the lobby with a newer copy, e.g. from a REST response.
    func update(_ lobby: GameLobby) {
        guard lobby.id == self.lobby.id else { return }
        self.lobby = lobby
        if !isOpen { stop() }
    }

    func start() {
        closedByUs = false
        guard task == nil, isOpen else { return }
        Task { await connect() }
    }

    /// Closes the socket for good.
    func stop() {
        closedByUs = true
        receiveLoop?.cancel()
        receiveLoop = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func connect() async {
        do {
            let accessToken = try await client.socketAccessToken()
            let attestationToken = try await client.attestation.validToken()
            guard !closedByUs else { return }

            var request = URLRequest(url: GameSession.socketURL())
            // Tokens go in the subprotocol list (API §10.1).
            request.setValue("poker.v1, bearer.\(accessToken), attest.\(attestationToken)",
                             forHTTPHeaderField: "Sec-WebSocket-Protocol")
            request.setValue(AppConfig.clientVersion, forHTTPHeaderField: "X-Client-Version")
            let task = urlSession.webSocketTask(with: request)
            self.task = task
            task.resume()
            receiveLoop = Task { [weak self] in await self?.receive(on: task, attestationToken: attestationToken) }
            // Events sent while the socket was down are lost: catch up.
            await refresh()
        } catch {
            await scheduleReconnect(after: error)
        }
    }

    /// Fetches the lobby over REST.
    func refresh() async {
        if let lobby = try? await client.lobby(kind, id: lobby.id) { update(lobby) }
    }

    private func receive(on task: URLSessionWebSocketTask, attestationToken: String) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                connectionProblem = nil
                attempt = 0
                switch message {
                case .string(let text): handle(Data(text.utf8))
                case .data(let data): handle(data)
                @unknown default: break
                }
            } catch {
                guard self.task === task, !closedByUs else { return }
                self.task = nil
                await socketClosed(code: task.closeCode.rawValue, attestationToken: attestationToken)
                return
            }
        }
    }

    private func handle(_ data: Data) {
        let decoder = JSONCoding.makeDecoder()
        guard let envelope = try? decoder.decode(ServerEnvelope.self, from: data) else { return }
        switch envelope.type {
        case kind.updatedEvent:
            if let lobby = try? decoder.decode(ServerPayload<GameLobby>.self, from: data).data {
                update(lobby)
            }
        case "auth.expiring":
            Task { await renewToken() }
        default:
            break
        }
    }

    /// Decides what to do after the socket closed (API §10.1 close codes).
    private func socketClosed(code: Int, attestationToken: String) async {
        switch code {
        case 4001:
            connectionProblem = "This account connected from somewhere else."
            return
        case 4026:
            connectionProblem = "Please update the app."
            return
        case 4002:
            do { _ = try await client.renewAccessToken() } catch {
                connectionProblem = "Your session has ended. Log in again."
                return
            }
        case 4003:
            await client.attestation.discardToken(ifEqualTo: attestationToken)
        default:
            break
        }
        await scheduleReconnect(after: nil)
    }

    /// Backs off 1 s, 2 s, 4 s, … up to 30 s, with jitter (API §10.3).
    private func scheduleReconnect(after error: Error?) async {
        guard !closedByUs else { return }
        if case .server(let server)? = error as? APIError,
           ["refresh_token_invalid", "unauthenticated"].contains(server.code) {
            connectionProblem = "Your session has ended. Log in again."
            return
        }
        connectionProblem = "Reconnecting…"
        let delay = min(30, pow(2, Double(attempt))) * Double.random(in: 0.8...1.2)
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        guard !closedByUs, task == nil else { return }
        await connect()
    }

    private func renewToken() async {
        guard let task, let token = try? await client.renewAccessToken() else { return }
        let message = ClientMessage(type: "auth.renew", requestId: UUID().uuidString,
                                    data: AuthRenewData(accessToken: token))
        guard let body = try? JSONCoding.makeEncoder().encode(message),
              let text = String(data: body, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }
}
