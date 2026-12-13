import SwiftUI

/// The signed-in home screen, on the casino background: the avatar,
/// username, account menu button, and chips at the top right, and the way into a test
/// game near the bottom.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showingAccount = false
    @State private var path: [Route] = []

    /// The screens pushed from here. Their destinations are all declared on
    /// the stack's root, where SwiftUI looks for them.
    enum Route: Hashable {
        case testGame
        case lobby(TestGameLobby)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack {
                HStack {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 10) {
                        AvatarView(url: model.profile?.avatarUrl, size: 72)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 2))
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)

                        Text(model.profile?.username ?? "")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 3, y: 1)

                        Button {
                            showingAccount = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.black.opacity(0.45)))
                        }
                        .accessibilityLabel("Account")

                        ChipBalanceView(chips: model.chips)
                    }
                }
                Spacer()
                // In every build, TestFlight included. The test games guide (§1)
                // says to leave test games out of release builds, so take this
                // out or put it behind a flag before an App Store release.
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
            .padding()
            .appBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .testGame:
                    StartGameView { path.append(.lobby($0)) }
                case .lobby(let lobby):
                    TestLobbyView(lobby: lobby, client: model.client) { started in
                        path.removeAll { $0 == .lobby(lobby) }
                        if let gameId = started.gameId {
                            RecentTestGame.remember(seed: started.seed, gameId: gameId)
                            model.openGame(id: gameId, yourSeat: nil, seed: started.seed)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingAccount) {
            NavigationStack {
                ProfileView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingAccount = false }
                        }
                    }
            }
        }
        // Logging out from the account screen closes it.
        .onChange(of: model.sessionState) { _, state in
            if state != .signedIn { showingAccount = false }
        }
    }
}
