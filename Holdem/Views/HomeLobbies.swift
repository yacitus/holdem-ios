import SwiftUI

/// The home screen's regular lobbies (API §8.9): a button to open one, and a
/// button to join each waiting lobby, with its host's avatar and name. Shown
/// only where the server has lobbies (staging); the list is reloaded every few
/// seconds while the home screen is showing, since only players in a lobby
/// get its events.
struct HomeLobbies: View {
    @Environment(AppModel.self) private var model
    /// Whether the home screen is showing (nothing pushed over it).
    let isShowing: Bool
    /// Shows a lobby the user opened or joined.
    let openLobby: (GameLobby) -> Void

    /// The waiting lobbies, or `nil` until loaded.
    @State private var lobbies: [GameLobby]?
    /// Lobbies aren't on this server (`404`): nothing is shown.
    @State private var unavailable = false
    @State private var openRunner = RequestRunner()
    @State private var joinRunner = RequestRunner()
    @State private var joiningId: String?

    /// How often the list is reloaded.
    static let refreshInterval: Duration = .seconds(5)

    /// A waiting lobby the user is already in (after a restart, say).
    private var yourLobby: GameLobby? {
        lobbies?.first { lobby in lobby.players.contains { $0.userId == model.profile?.id } }
    }

    var body: some View {
        VStack(spacing: 12) {
            if !unavailable {
                if let yourLobby {
                    goldButton("Return to your lobby", isRunning: false) { openLobby(yourLobby) }
                } else {
                    goldButton("Open Game Lobby", isRunning: openRunner.isRunning) {
                        Task { await open() }
                    }
                }
                if let error = openRunner.error ?? joinRunner.error {
                    Text(Self.message(for: error))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.8)))
                }
                let others = (lobbies ?? []).filter { $0.id != yourLobby?.id }
                if !others.isEmpty {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(others) { lobby in
                                joinButton(lobby)
                            }
                        }
                    }
                    .frame(maxHeight: 260)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .task(id: isShowing) {
            guard isShowing else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }

    private func goldButton(_ title: String, isRunning: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isRunning ? 0 : 1)
                if isRunning { ProgressView().tint(.black) }
            }
            .font(.title2.weight(.bold))
            .foregroundStyle(.black)
            .frame(maxWidth: 280, minHeight: 56)
            .background(Capsule().fill(Color(red: 1, green: 0.84, blue: 0.35)))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
        }
        .disabled(isRunning)
    }

    /// Joins the lobby: its host's avatar and name, and how many have joined.
    private func joinButton(_ lobby: GameLobby) -> some View {
        Button {
            Task { await join(lobby) }
        } label: {
            HStack(spacing: 12) {
                AvatarView(url: lobby.host?.avatarUrl, size: 44)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(lobby.host?.username ?? "Someone")
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(lobby.playersJoined) of \(lobby.seatsTotal) players")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 8)
                if joinRunner.isRunning && joiningId == lobby.id {
                    ProgressView().tint(.white)
                } else {
                    Text("Join")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color(red: 1, green: 0.84, blue: 0.35)))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(yourLobby != nil || joinRunner.isRunning || openRunner.isRunning)
        .opacity(yourLobby != nil ? 0.6 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Join \(lobby.host?.username ?? "a")'s lobby, \(lobby.playersJoined) of \(lobby.seatsTotal) players")
        .accessibilityAddTraits(.isButton)
    }

    private func load() async {
        #if DEBUG
        if HomePreview.isLaunched {
            lobbies = HomePreview.sampleLobbies
            return
        }
        #endif
        do {
            lobbies = try await model.client.lobbies(.regular)
            unavailable = false
        } catch APIError.server(let error) where error.code == "not_found" {
            unavailable = true
        } catch {
            // Keep the last list; the next reload may work.
        }
    }

    private func open() async {
        joinRunner.error = nil
        await openRunner.run {
            openLobby(try await model.client.openLobby(.regular))
        }
    }

    private func join(_ lobby: GameLobby) async {
        openRunner.error = nil
        joiningId = lobby.id
        defer { joiningId = nil }
        await joinRunner.run {
            do {
                openLobby(try await model.client.joinLobby(.regular, id: lobby.id))
            } catch APIError.server(let error) where error.code == LobbyKind.regular.closedError {
                // It started, filled up, or was cancelled: show the list as it is now.
                await load()
                throw APIError.server(error)
            }
        }
    }

    /// Plain words for the errors opening or joining a lobby can give.
    static func message(for error: APIError) -> String {
        guard let server = error.serverError else { return error.displayMessage }
        return switch server.code {
        case "insufficient_chips": "You need 1,000 chips to play."
        case "in_active_game": "You're still seated in a game. Finish or forfeit it first."
        case "already_queued": "You're waiting in a queue. Leave it first."
        case "in_lobby", "in_test_game_lobby": "You're already in a lobby."
        case "lobby_closed": "That lobby has started or closed."
        default: error.displayMessage
        }
    }
}
