import SwiftUI

// MARK: - Starting a game

/// Starts a test game against bots (`POST /v1/test-games`), opens or joins
/// a lobby to play other testers (API §8.8), or returns to the game the user
/// is already in.
struct StartGameView: View {
    @Environment(AppModel.self) private var model
    @State private var seedText = ""
    @State private var runner = RequestRunner()
    @State private var activeRunner = RequestRunner()
    @State private var activeGame: ActiveGame?
    /// The waiting lobbies, or `nil` until loaded.
    @State private var lobbies: [TestGameLobby]?
    /// Lobbies aren't on this server (`404`): the section is hidden.
    @State private var lobbiesUnavailable = false
    /// The account isn't on staging's tester list (`403`).
    @State private var notATester = false
    /// Shows a lobby the user opened or joined (on the home screen's
    /// navigation stack, `HomeView`).
    let openLobby: (TestGameLobby) -> Void
    @AppStorage(RecentTestGame.defaultsKey) private var recentData = Data()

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
                .disabled(!canStart)
            } footer: {
                Text("Entry fee: 1,000 chips. Blinds start at 10/20 and double every 90 seconds.")
            }

            if notATester {
                Section("Play with other testers") {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("This account isn't on staging's tester list, so it can't open or join lobbies. Send your user ID to whoever runs staging.",
                              systemImage: "person.badge.key")
                        if let userId = model.profile?.id {
                            ValueRow(label: "User ID", value: userId, copyable: true)
                        }
                    }
                }
            } else if !lobbiesUnavailable {
                TestLobbiesSection(lobbies: lobbies, seed: seed, canStart: canStart,
                                   onOpened: openLobby, reload: { await loadLobbies() })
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
        .appBackground()
        // Also on coming back from a lobby: the list may have changed.
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private var canStart: Bool {
        seedIsValid && activeGame == nil
            && !(lobbies?.contains { $0.players.contains { $0.userId == model.profile?.id } } ?? false)
    }

    private func refresh() async {
        async let active: Void = checkActiveGame()
        async let lobbies: Void = loadLobbies()
        _ = await (active, lobbies)
    }

    private func checkActiveGame() async {
        activeGame = try? await model.client.activeGame()
    }

    private func loadLobbies() async {
        do {
            lobbies = try await model.client.testGameLobbies()
            lobbiesUnavailable = false
            notATester = false
        } catch APIError.server(let error) where error.code == "forbidden" {
            notATester = true
        } catch APIError.server(let error) where error.code == "not_found" {
            lobbiesUnavailable = true
        } catch {
            // For example no network: keep what's shown.
            if lobbies == nil { lobbies = [] }
        }
    }

    private func start() async {
        await runner.run {
            do {
                let game = try await model.client.createTestGame(seed: seed)
                remember(game)
                model.openGame(id: game.gameId, yourSeat: game.seat, seed: game.seed)
            } catch APIError.server(let error)
                        where ["in_active_game", "already_queued", "in_test_game_lobby"].contains(error.code) {
                await refresh()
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
        remember(seed: game.seed, gameId: game.gameId)
    }

    private func remember(seed: Int, gameId: String) {
        RecentTestGame.remember(seed: seed, gameId: gameId)
    }
}

/// A test game's seed, kept because the server never shows it again.
struct RecentTestGame: Codable, Identifiable {
    let seed: Int
    let gameId: String
    let date: Date
    var id: String { gameId }

    /// Where they're kept (`StartGameView` reads it with `@AppStorage`).
    static let defaultsKey = "recentTestGames"

    /// Keeps the last ten, newest first.
    static func remember(seed: Int, gameId: String) {
        let defaults = UserDefaults.standard
        let recent = defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([RecentTestGame].self, from: $0) } ?? []
        var list = recent.filter { $0.gameId != gameId }
        list.insert(RecentTestGame(seed: seed, gameId: gameId, date: .now), at: 0)
        defaults.set(try? JSONEncoder().encode(Array(list.prefix(10))), forKey: defaultsKey)
    }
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
        case "in_test_game_lobby":
            NoticeBanner(text: "You're waiting in a lobby. Return to it, or leave it first.")
        case "service_unavailable":
            NoticeBanner(text: "No bots are free right now. Try again in a few seconds.", systemImage: "clock")
        default:
            ErrorBanner(error: error)
        }
    }
}

// MARK: - Playing

/// "Waiting for bot 1…" while it's someone else's turn, or "ALL IN!" once
/// the all-in players' cards are turned face up, centered under the status
/// bar. It keeps its height when empty, so the table doesn't move.
struct WaitingLine: View {
    let table: TableState
    /// False to leave it empty, e.g. while the cards are being dealt.
    var isShown = true

    private var text: String? {
        guard isShown, !table.hasEnded else { return nil }
        if table.isAllIn { return "ALL IN!" }
        guard table.yourSeatIfOut == nil, !table.isYourTurn, let toAct = table.toAct else { return nil }
        return "Waiting for \(table.name(of: toAct.seat))…"
    }

    var body: some View {
        Text(text ?? " ")
            .font(table.isAllIn ? .subheadline.weight(.heavy) : .subheadline)
            .foregroundStyle(table.isAllIn ? AnyShapeStyle(Color.yellow) : AnyShapeStyle(.secondary))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            .accessibilityHidden(text == nil)
    }
}

/// The table, the app user's actions, and the game's status.
struct GameScreen: View {
    @Environment(AppModel.self) private var model
    let game: GameSession
    @State private var confirmForfeit = false
    @State private var forfeitRunner = RequestRunner()
    /// The last deal shown dealt out (`TableView.shownDeal`).
    @State private var shownDeal: Int
    /// Bumped once newly dealt board cards are all face up, to show the
    /// preselect buttons again (`boardRevealing`).
    @State private var boardRevealedTick = 0

    init(game: GameSession) {
        self.game = game
        _shownDeal = State(initialValue: game.table.dealCount)
    }

    private var table: TableState { game.table }
    /// When the flop, turn, or river just dealt will be all face up.
    private var boardRevealEnds: Date? {
        table.boardDealtAt.map {
            $0.addingTimeInterval(DealtCardView.revealDuration(table.board.count - table.newBoardFrom))
        }
    }
    /// The flop, turn, or river is still being turned face up.
    private var boardRevealing: Bool {
        _ = boardRevealedTick
        return boardRevealEnds.map { Date.now < $0 } ?? false
    }
    /// Whose turn it is isn't shown until the hole cards have been dealt out.
    private var isDealing: Bool { table.dealCount > shownDeal }
    /// The turn, once it's shown, if it hasn't been tapped for yet.
    private var turnTapDue: String? {
        guard !isDealing, let id = game.turnToTap, table.toAct?.actionId == id else { return nil }
        return id
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            WaitingLine(table: table, isShown: game.forfeitResult == nil && !isDealing)
            TableView(table: table, shownDeal: $shownDeal,
                      showCards: ShowCardsControl(isShowing: game.isShowing, toggle: game.toggleShowing))
                .padding(.horizontal, 8)
            bottomPanel
                .padding()
                // Tall enough for the action bar, so the table doesn't change
                // size when it appears.
                .frame(minHeight: GameLayout.bottomPanelHeight)
        }
        .background { PokerRoomBackground() }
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
        .task(id: boardRevealEnds) {
            guard let ends = boardRevealEnds, ends > .now else { return }
            try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            boardRevealedTick += 1
        }
        .onChange(of: turnTapDue, initial: true) { _, due in
            guard due != nil else { return }
            if table.isYourTurn {
                Haptics.yourTurn()
            } else {
                Haptics.turnPassed()
            }
            game.turnToTap = nil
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
            BlindsStatus(table: table)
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
            } else if isDealing {
                EmptyView()
            } else if table.isYourTurn, let legal = table.legalActions {
                ActionBar(legal: legal, bigBlind: table.bigBlind, isSending: game.sendingAction) { action, amount in
                    game.act(action, amount: amount)
                }
            } else if let toCall = table.yourCallAmount, table.toAct != nil, !boardRevealing {
                // Not between betting rounds: not once a round is over, nor
                // until the next street's cards are face up.
                PreselectBar(toCall: toCall, selection: game.preselection) { game.preselection = $0 }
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
