import SwiftUI

/// The signed-in home screen, on the casino background: the avatar and
/// username (which open the account screen) at the top left, the chips at
/// the top right, the lobbies in the middle, and, for testers, the way into
/// a test game near the bottom.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Route] = []
    /// Whether the user can play test games: only accounts on staging's
    /// tester list can (API §8.7, §8.8). Hidden until known.
    @State private var isTester = false

    /// The screens pushed from here. Their destinations are all declared on
    /// the stack's root, where SwiftUI looks for them.
    enum Route: Hashable {
        case account
        case testGame
        case lobby(LobbyKind, GameLobby)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack {
                HStack(alignment: .top) {
                    // The avatar, username, and a wide V under them all
                    // open the account screen.
                    NavigationLink(value: Route.account) {
                        VStack(spacing: 4) {
                            AvatarView(url: model.profile?.avatarUrl, size: 72)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 2))
                                .shadow(color: .black.opacity(0.5), radius: 4, y: 2)

                            Text(model.profile?.username ?? "")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .shadow(color: .black.opacity(0.6), radius: 3, y: 1)

                            WideV()
                                .stroke(.white.opacity(0.85),
                                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                                .frame(width: 64, height: 12)
                                .padding(.vertical, 4)
                                .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.profile?.username ?? "Account")
                    .accessibilityHint("Opens your account")
                    .accessibilityAddTraits(.isButton)

                    Spacer(minLength: 12)

                    ChipBalanceView(chips: model.chips)
                }
                Spacer()
                // Regular lobbies (staging only, for now).
                HomeLobbies(isShowing: path.isEmpty) { path.append(.lobby(.regular, $0)) }
                Spacer()
                // Only for testers, and only where the server has test games
                // (staging), in every build, TestFlight included.
                if isTester {
                    NavigationLink(value: Route.testGame) {
                        Text("Test game")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: 280, minHeight: 56)
                            .background(Capsule().fill(Color(red: 1, green: 0.84, blue: 0.35)))
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    }
                    .padding(.bottom, 40)
                }
            }
            // Asked again whenever the home screen shows, and for another account.
            .task(id: "\(path.isEmpty) \(model.profile?.id ?? "")") {
                guard path.isEmpty else { return }
                await checkTester()
            }
            .padding()
            .appBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .account:
                    ProfileView()
                case .testGame:
                    StartGameView { path.append(.lobby(.test, $0)) }
                case .lobby(let kind, let lobby):
                    LobbyView(kind: kind, lobby: lobby, client: model.client) { started in
                        path.removeAll { $0 == .lobby(kind, lobby) }
                        if let gameId = started.gameId {
                            if let seed = started.seed {
                                RecentTestGame.remember(seed: seed, gameId: gameId)
                            }
                            model.openGame(id: gameId, yourSeat: nil, seed: started.seed)
                        }
                    }
                }
            }
        }
        // Logging out from the account screen closes it.
        .onChange(of: model.sessionState) { _, state in
            if state != .signedIn { path.removeAll() }
        }
    }

    /// Lists the test game lobbies, which only testers may do: `403` for
    /// anyone else, `404` where the server has no test games. Any other
    /// failure (the network, say) leaves the button as it was.
    private func checkTester() async {
        #if DEBUG
        if HomePreview.isLaunched {
            isTester = true
            return
        }
        #endif
        do {
            _ = try await model.client.lobbies(.test)
            isTester = true
        } catch let error as APIError where ["forbidden", "not_found"].contains(error.code) {
            isTester = false
        } catch {}
    }
}

/// A wide, shallow V: the hint that the avatar and username open a menu.
nonisolated private struct WideV: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
