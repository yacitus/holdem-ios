import SwiftUI

// MARK: - Lobbies (API §8.8, §8.9; test games guide §9)

/// The "Play with other testers" part of the test game screen: open a lobby
/// with the seed above it, or join one of the waiting lobbies.
struct TestLobbiesSection: View {
    @Environment(AppModel.self) private var model
    /// The waiting lobbies, or `nil` until loaded.
    let lobbies: [GameLobby]?
    let seed: Int?
    let canStart: Bool
    let onOpened: (GameLobby) -> Void
    let reload: () async -> Void

    @State private var openRunner = RequestRunner()
    @State private var joinRunner = RequestRunner()
    @State private var joiningId: String?

    private var userId: String? { model.profile?.id }
    /// A waiting lobby the user is already in (after a restart, say).
    private var yourLobby: GameLobby? {
        lobbies?.first { lobby in lobby.players.contains { $0.userId == userId } }
    }

    var body: some View {
        Section {
            if let yourLobby {
                Button("Return to your lobby") { onOpened(yourLobby) }
            } else {
                ActionButton(title: "Open a lobby", isRunning: openRunner.isRunning) {
                    Task { await open() }
                }
                .disabled(!canStart)
            }
            if let error = openRunner.error {
                ErrorBanner(error: error)
            }
        } header: {
            Text("Play with other testers")
        } footer: {
            Text("Others join your lobby. The game starts when 5 have joined, or when you start it; bots take any empty seats. Uses the seed above.")
        }

        Section {
            if let lobbies {
                let others = lobbies.filter { $0.id != yourLobby?.id }
                if others.isEmpty {
                    Text("None right now. Pull down to refresh.").foregroundStyle(.secondary)
                }
                ForEach(others) { lobby in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lobby.host?.username ?? "Someone")
                            Text("\(lobby.playersJoined) of \(lobby.seatsTotal) players")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if joinRunner.isRunning && joiningId == lobby.id {
                            ProgressView()
                        } else {
                            Button("Join") { Task { await join(lobby) } }
                                .buttonStyle(.borderedProminent)
                                .disabled(!canStart || yourLobby != nil || joinRunner.isRunning)
                        }
                    }
                }
            } else {
                ProgressView()
            }
            if let error = joinRunner.error {
                ErrorBanner(error: error)
            }
        } header: {
            Text("Waiting lobbies")
        }
    }

    private func open() async {
        await openRunner.run {
            onOpened(try await model.client.openLobby(.test, seed: seed))
        }
    }

    private func join(_ lobby: GameLobby) async {
        joiningId = lobby.id
        defer { joiningId = nil }
        await joinRunner.run {
            do {
                onOpened(try await model.client.joinLobby(.test, id: lobby.id))
            } catch APIError.server(let error) where error.code == "test_game_lobby_closed" {
                // It started or was cancelled: show the list as it is now.
                await reload()
                throw APIError.server(error)
            }
        }
    }
}

/// A lobby the user is in, of either kind: who has joined, and (for the
/// host) starting the game now. Goes to the table when the game starts.
struct LobbyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var session: LobbySession
    @State private var startRunner = RequestRunner()
    @State private var leaveRunner = RequestRunner()
    /// Called once the game has started, with the lobby.
    let onStarted: (GameLobby) -> Void

    init(kind: LobbyKind, lobby: GameLobby, client: APIClient, onStarted: @escaping (GameLobby) -> Void) {
        _session = State(initialValue: LobbySession(kind: kind, lobby: lobby, client: client))
        self.onStarted = onStarted
    }

    private var kind: LobbyKind { session.kind }
    private var lobby: GameLobby { session.lobby }
    /// The host can start a regular lobby's game once this many have joined;
    /// a test lobby's at any time (bots fill in).
    private var minPlayers: Int { kind == .regular ? lobby.minPlayers ?? 2 : 1 }
    private var canStartNow: Bool { lobby.status == "waiting" && lobby.playersJoined >= minPlayers }
    private var isHost: Bool { lobby.hostUserId == model.profile?.id }
    private var missing: Int { max(0, lobby.seatsTotal - lobby.playersJoined) }

    var body: some View {
        Form {
            Section {
                ForEach(lobby.players) { player in
                    HStack(spacing: 12) {
                        AvatarView(url: player.avatarUrl, size: 40)
                        Text(player.username)
                        Spacer()
                        if player.userId == lobby.hostUserId {
                            Text("host").foregroundStyle(.secondary)
                        }
                        if player.userId == model.profile?.id {
                            Text("you").foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("\(lobby.playersJoined) of \(lobby.seatsTotal) players")
            } footer: {
                Text(statusText)
            }

            if let problem = session.connectionProblem, session.isOpen {
                Section { NoticeBanner(text: problem, systemImage: "wifi.exclamationmark") }
            }

            if session.isOpen {
                if isHost {
                    Section {
                        ActionButton(title: kind == .test ? "Start now with bots" : "Start the game",
                                     isRunning: startRunner.isRunning) {
                            Task { await startNow() }
                        }
                        .disabled(!canStartNow)
                        if let error = startRunner.error {
                            ErrorBanner(error: error)
                        }
                    } footer: {
                        Text("Keep the app open: if it's closed or in the background for about a minute, the lobby is cancelled.")
                    }
                }
                Section {
                    ActionButton(title: isHost ? "Cancel the lobby" : "Leave", role: .destructive,
                                 isRunning: leaveRunner.isRunning) {
                        Task { await leave() }
                    }
                    if let error = leaveRunner.error {
                        ErrorBanner(error: error)
                    }
                }
            } else if lobby.status == "cancelled" {
                Section {
                    NoticeBanner(text: cancelledText, systemImage: "xmark.circle")
                    Button(kind == .test ? "Back to test games" : "Back") { dismiss() }
                }
            }
        }
        .navigationTitle(lobby.seed.map { "Lobby · seed \(String($0))" } ?? "Game lobby")
        .navigationBarTitleDisplayMode(.inline)
        .appBackground()
        // Leaving takes a tap on Leave, so it isn't done by accident.
        .navigationBarBackButtonHidden(session.isOpen)
        .task { session.start() }
        .onDisappear { session.stop() }
        .onChange(of: lobby, initial: true) { _, lobby in
            if lobby.status == "started", lobby.gameId != nil {
                session.stop()
                onStarted(lobby)
            }
        }
    }

    private var statusText: String {
        switch lobby.status {
        case "starting":
            return "Starting the game…"
        case "started":
            return "The game has started."
        case "cancelled":
            return cancelledText
        default:
            let players = "\(missing) more player\(missing == 1 ? "" : "s")"
            if kind == .regular {
                let needed = max(0, minPlayers - lobby.playersJoined)
                if isHost {
                    return needed > 0
                        ? "Waiting for players. You can start the game once \(needed) more \(needed == 1 ? "has" : "have") joined; it starts by itself with 5."
                        : "Start the game now, or wait: it starts by itself when \(players) join."
                }
                return "Waiting for the host to start, or for \(players)."
            }
            if isHost {
                return lobby.playersJoined == 1
                    ? "Waiting for \(missing) other players. You can also start now: bots take the empty seats."
                    : "Starts when \(players) join, or when you start it."
            }
            return "Waiting for the host to start, or for \(players)."
        }
    }

    private var cancelledText: String {
        switch lobby.cancelReason {
        case "host_left": "The host left, so the lobby was cancelled."
        case "host_disconnected": "The host's app disconnected, so the lobby was cancelled."
        case "expired": "The lobby expired: lobbies last 30 minutes."
        default: "The lobby was cancelled."
        }
    }

    private func startNow() async {
        await startRunner.run {
            session.update(try await model.client.startLobby(kind, id: lobby.id))
        }
    }

    private func leave() async {
        await leaveRunner.run {
            do {
                try await model.client.leaveLobby(kind, id: lobby.id)
            } catch APIError.server(let error) where ["not_found", kind.closedError].contains(error.code) {
                // Already out of it; show what happened to it.
                await session.refresh()
                if !session.isOpen { return }
            }
            session.stop()
            dismiss()
        }
    }
}
