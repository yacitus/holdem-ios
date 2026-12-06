import SwiftUI

/// The Game tab: start a test game against four bots (test games guide),
/// then play it at the table.
struct GameTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            if model.sessionState != .signedIn {
                ContentUnavailableView("Log in to play", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("Log in on the Account tab first."))
            } else if let game = model.game {
                GameScreen(game: game)
            } else {
                StartGameView()
            }
        }
    }
}

// MARK: - Starting a game

/// Starts a test game (`POST /v1/test-games`), or returns to the game the
/// user is already in.
private struct StartGameView: View {
    @Environment(AppModel.self) private var model
    @State private var seedText = ""
    @State private var runner = RequestRunner()
    @State private var activeRunner = RequestRunner()
    @State private var activeGame: ActiveGame?
    @AppStorage("recentTestGames") private var recentData = Data()

    private var seed: Int? { Int(seedText.trimmingCharacters(in: .whitespaces)) }
    private var seedIsValid: Bool {
        let text = seedText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || (seed.map { $0 >= 0 && $0 <= 9_007_199_254_740_991 } ?? false)
    }

    private var recent: [RecentTestGame] {
        (try? JSONDecoder().decode([RecentTestGame].self, from: recentData)) ?? []
    }

    var body: some View {
        Form {
            if let activeGame {
                Section {
                    Button("Return to your game") {
                        model.openGame(id: activeGame.gameId, yourSeat: activeGame.yourSeat,
                                       seed: recent.first { $0.gameId == activeGame.gameId }?.seed)
                    }
                    ActionButton(title: "Forfeit it", role: .destructive, isRunning: activeRunner.isRunning) {
                        Task { await forfeit(activeGame) }
                    }
                } footer: {
                    Text("You're still seated in a game. Finish or forfeit it before starting another.")
                }
            }

            Section {
                TextField("Random", text: $seedText)
                    .keyboardType(.numberPad)
                    .font(.body.monospacedDigit())
                if !seedIsValid {
                    FieldError(message: "Enter a whole number from 0 to 9007199254740991.")
                }
            } header: {
                Text("Seed (optional)")
            } footer: {
                Text("The same seed deals the same cards, as long as everyone plays the same way.")
            }

            if let error = runner.error {
                Section { StartErrorView(error: error, userId: model.profile?.id) }
            }

            Section {
                ActionButton(title: "Start game against 4 bots", isRunning: runner.isRunning) {
                    Task { await start() }
                }
                .disabled(!seedIsValid || activeGame != nil)
            } footer: {
                Text("Entry fee: 1,000 chips. Blinds start at 10/20 and double every 10 hands.")
            }

            if !recent.isEmpty {
                Section("Recent seeds") {
                    ForEach(recent) { game in
                        Button {
                            seedText = String(game.seed)
                        } label: {
                            LabeledContent {
                                Text(game.date.formatted(date: .abbreviated, time: .shortened))
                            } label: {
                                Text(String(game.seed)).font(.body.monospacedDigit())
                                Text(game.gameId).font(.caption.monospaced())
                            }
                        }
                        .contextMenu {
                            Button("Copy seed") { UIPasteboard.general.string = String(game.seed) }
                            Button("Copy game ID") { UIPasteboard.general.string = game.gameId }
                        }
                    }
                }
            }
        }
        .navigationTitle("Test game")
        .task { await checkActiveGame() }
        .refreshable { await checkActiveGame() }
    }

    private func checkActiveGame() async {
        activeGame = try? await model.client.activeGame()
    }

    private func start() async {
        await runner.run {
            do {
                let game = try await model.client.createTestGame(seed: seed)
                remember(game)
                model.openGame(id: game.gameId, yourSeat: game.seat, seed: game.seed)
            } catch APIError.server(let error) where ["in_active_game", "already_queued"].contains(error.code) {
                await checkActiveGame()
                throw APIError.server(error)
            }
        }
    }

    private func forfeit(_ game: ActiveGame) async {
        await activeRunner.run {
            try await model.client.forfeit(gameId: game.gameId)
            activeGame = nil
        }
    }

    /// The server never shows a game's seed again, so keep the last few.
    private func remember(_ game: TestGame) {
        var list = recent.filter { $0.gameId != game.gameId }
        list.insert(RecentTestGame(seed: game.seed, gameId: game.gameId, date: .now), at: 0)
        recentData = (try? JSONEncoder().encode(Array(list.prefix(10)))) ?? Data()
    }
}

private struct RecentTestGame: Codable, Identifiable {
    let seed: Int
    let gameId: String
    let date: Date
    var id: String { gameId }
}

/// Errors from `POST /v1/test-games`, explained (test games guide §7).
private struct StartErrorView: View {
    let error: APIError
    let userId: String?

    var body: some View {
        switch error.code {
        case "forbidden":
            VStack(alignment: .leading, spacing: 8) {
                Label("This account isn't on staging's tester list. Send your user ID to whoever runs staging.",
                      systemImage: "person.badge.key")
                if let userId {
                    ValueRow(label: "User ID", value: userId, copyable: true)
                }
            }
        case "not_found":
            // Production, or staging with no testers listed (an empty `TEST_GAME_USERS`).
            VStack(alignment: .leading, spacing: 8) {
                Label("Test games aren't available on this server. On staging, that means no testers are listed yet: send your user ID to whoever runs staging.",
                      systemImage: "xmark.octagon")
                if let userId {
                    ValueRow(label: "User ID", value: userId, copyable: true)
                }
            }
        case "insufficient_chips":
            NoticeBanner(text: "You need 1,000 chips to start a test game.", systemImage: "dollarsign.circle")
        case "in_active_game":
            NoticeBanner(text: "You're still in a game. Return to it or forfeit it first.")
        case "service_unavailable":
            NoticeBanner(text: "No bots are free right now. Try again in a few seconds.", systemImage: "clock")
        default:
            ErrorBanner(error: error)
        }
    }
}

// MARK: - Playing

/// The table, the app user's actions, and the game's status.
private struct GameScreen: View {
    @Environment(AppModel.self) private var model
    let game: GameSession
    @State private var confirmForfeit = false
    @State private var forfeitRunner = RequestRunner()

    private var table: TableState { game.table }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            TableView(table: table)
                .padding(.horizontal, 8)
            bottomPanel
                .padding()
                // Tall enough for the action bar, so the table doesn't change
                // size when it appears.
                .frame(minHeight: GameLayout.bottomPanelHeight)
        }
        .navigationTitle("Hold 'em")
        .navigationBarTitleDisplayMode(.inline)
        // The table gets the whole screen; the tabs come back when the user
        // leaves it (Done after the game, or after forfeiting).
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Once the user is out, the game goes on without them; let them leave.
                if table.hasEnded || game.forfeitResult != nil || table.yourSeatIfOut != nil {
                    Button("Done") { model.leaveGame() }
                } else {
                    Button("Forfeit", role: .destructive) { confirmForfeit = true }
                }
            }
        }
        .confirmationDialog("Forfeit this game?", isPresented: $confirmForfeit, titleVisibility: .visible) {
            Button("Forfeit", role: .destructive) {
                Task { await forfeitRunner.run { try await game.forfeit() } }
            }
        } message: {
            Text("You'll take the lowest place still open, and your chips at the table are lost.")
        }
    }

    private var statusBar: some View {
        HStack {
            if let seed = game.seed {
                Button {
                    UIPasteboard.general.string = String(seed)
                } label: {
                    Text("TEST · seed \(String(seed))")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.25)))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Copies the seed")
            }
            Spacer()
            if let hand = table.handNumber {
                Text("Hand \(hand) · Blinds \(table.smallBlind)/\(table.bigBlind)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var bottomPanel: some View {
        VStack(spacing: 8) {
            switch game.connection {
            case .connecting where table.seats.isEmpty:
                ProgressView("Joining the table…")
            case .reconnecting:
                Label("Reconnecting…", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
            case .stopped(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            default:
                EmptyView()
            }

            if let error = game.actionError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if let error = forfeitRunner.error {
                ErrorBanner(error: error)
            }

            if let result = game.forfeitResult {
                Text(forfeitText(result)).font(.headline)
            } else if table.hasEnded {
                standings
            } else if let you = table.yourSeatIfOut {
                Text(outText(you)).font(.headline)
            } else if table.isYourTurn, let legal = table.legalActions {
                ActionBar(legal: legal, bigBlind: table.bigBlind, isSending: game.sendingAction) { action, amount in
                    game.act(action, amount: amount)
                }
            } else if let toAct = table.toAct {
                Text("Waiting for \(table.name(of: toAct.seat))…")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var standings: some View {
        VStack(spacing: 4) {
            Text("Game over").font(.headline)
            ForEach(table.standings ?? [], id: \.seat) { standing in
                HStack {
                    Text("\(standing.place).")
                    Text(table.name(of: standing.seat))
                    Spacer()
                    if let payout = standing.payout, payout > 0 { Text("+\(payout)").monospacedDigit() }
                }
                .font(.subheadline)
                .fontWeight(standing.seat == table.yourSeat ? .bold : .regular)
            }
        }
    }

    private func outText(_ you: TableSeat) -> String {
        guard let place = you.finishPlace else { return "You're out of the game." }
        return "You're out, in place \(place). Tap Done to leave the table."
    }

    private func forfeitText(_ result: ForfeitAck) -> String {
        guard let place = result.finishPlace else { return "You left the game." }
        var text = "You left the game in place \(place)."
        if let payout = result.payout, payout > 0 { text += " Payout: \(payout) chips." }
        return text
    }
}

/// Sizes shared by the Game tab and its sample tables (Previews/TablePreviews.swift).
enum GameLayout {
    /// The space below the table: the action bar's height (a slider row, plus
    /// buttons with up to two lines of text) and padding.
    static let bottomPanelHeight: CGFloat = 124
}
