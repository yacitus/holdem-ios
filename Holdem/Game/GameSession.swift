import Foundation
import Observation

/// One game the user is seated in, played over the WebSocket (API §10).
///
/// Connects, sends `resync` (with `lastSeq: 0` the first time, which gets a
/// `game.snapshot`), applies events to `table`, and reconnects with backoff
/// when the socket drops, resyncing from the last `seq` it received.
@MainActor
@Observable
final class GameSession {
    enum ConnectionState: Equatable {
        case connecting
        case connected
        case reconnecting
        /// The socket won't reconnect by itself, for example because another
        /// device took over (`4001`).
        case stopped(String)
    }

    let gameId: String
    /// The seed, for test games (shown on the table so screenshots carry it).
    let seed: Int?
    private(set) var table: TableState
    private(set) var connection: ConnectionState = .connecting
    /// The last error from the server for one of our messages, e.g. `stale_action`.
    var actionError: String?
    /// Set while an action we sent hasn't been answered yet.
    private(set) var sendingAction = false
    /// The turn (its `actionId`) still to be tapped for. The game screen
    /// taps once the hole cards have been dealt out on screen
    /// (`Haptics.yourTurn` or `turnPassed`), and clears it.
    var turnToTap: String?
    /// The action the user has picked in advance, while waiting for their
    /// turn (`PreselectBar`). Taken when the turn comes if it still applies;
    /// dropped when it no longer can.
    var preselection: Preselection?

    enum Preselection: Equatable {
        case fold
        case check
        /// Calling exactly this much: a raise after it was picked unpicks it.
        case call(Int)
    }
    /// The hole cards the user has picked to show after the hand (API §11.8),
    /// with the buttons beside their cards. Picked during the hand, they're
    /// sent when it ends; picked after, right away. Until the next hand.
    private(set) var cardsToShow: Set<String> = []
    /// Those already sent: shown to the table, so they can't be unpicked.
    private(set) var cardsSentToShow: Set<String> = []
    private var showWindowTask: Task<Void, Never>?

    /// Set once the user has forfeited, with what the server said.
    private(set) var forfeitResult: ForfeitAck?

    private let client: APIClient
    private let urlSession = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var receiveLoop: Task<Void, Never>?
    private var attempt = 0
    private var closedByUs = false
    private var pending: [String: String] = [:]  // requestId → message type
    /// A `resync` is waiting for its `ack`; events after a gap are dropped until then.
    private var resyncInFlight = false

    // All-in run-outs. When no more betting is possible, the server deals the
    // rest of the board and awards the pot all at once. The app shows it in
    // steps instead: each street a moment after the one before, then the
    // result. Nobody can act until the next hand starts, and after a run-out
    // the server's pause between hands is 1.5 seconds longer for each street
    // dealt in it (API §11.4: up to 9.5 seconds), matching
    // `runOutStreetPause`, so the steps, the result, and the chips' flight
    // to the winners fit. If the next hand starts first anyway, whatever is
    // still held back is shown at once.
    /// Between the revealed hands and each street dealt after them.
    static let runOutStreetPause: Duration = .seconds(1.5)
    /// Between the river and the result.
    static let runOutResultPause: Duration = .seconds(1)
    /// Set from `hands.revealed` with reason `all_in` until the hand ends.
    private var inRunOut = false
    /// Game events received during a run-out and not shown yet, in order.
    private var heldEvents: [(type: String, data: Data)] = []
    private var heldEventsTask: Task<Void, Never>?
    /// Pays the hand's winnings at `table.awardAt`.
    private var awardTask: Task<Void, Never>?

    init(gameId: String, yourSeat: Int?, seed: Int?, client: APIClient) {
        self.gameId = gameId
        self.seed = seed
        self.client = client
        self.table = TableState(gameId: gameId, yourSeat: yourSeat)
    }

    // MARK: - Connection

    func start() {
        closedByUs = false
        guard task == nil else { return }
        Task { await connect() }
    }

    /// Closes the socket for good, e.g. when leaving the table or signing out.
    func stop() {
        closedByUs = true
        heldEventsTask?.cancel()
        heldEventsTask = nil
        heldEvents = []
        awardTask?.cancel()
        awardTask = nil
        receiveLoop?.cancel()
        receiveLoop = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func connect() async {
        connection = attempt == 0 ? .connecting : .reconnecting
        do {
            let accessToken = try await client.socketAccessToken()
            let attestationToken = try await client.attestation.validToken()
            guard !closedByUs else { return }

            var request = URLRequest(url: Self.socketURL())
            // Tokens go in the subprotocol list (API §10.1).
            request.setValue("poker.v1, bearer.\(accessToken), attest.\(attestationToken)",
                             forHTTPHeaderField: "Sec-WebSocket-Protocol")
            request.setValue(AppConfig.clientVersion, forHTTPHeaderField: "X-Client-Version")
            let task = urlSession.webSocketTask(with: request)
            self.task = task
            task.resume()

            receiveLoop = Task { [weak self] in await self?.receive(on: task, attestationToken: attestationToken) }
            resync(from: table.lastSeq)
        } catch {
            await scheduleReconnect(after: error)
        }
    }

    private func receive(on task: URLSessionWebSocketTask, attestationToken: String) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                if connection != .connected {
                    connection = .connected
                    attempt = 0
                }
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

    /// Decides what to do after the socket closed (API §10.1 close codes).
    private func socketClosed(code: Int, attestationToken: String) async {
        switch code {
        case 4001:
            connection = .stopped("This game was opened on another device.")
            return
        case 4026:
            connection = .stopped("Please update the app.")
            return
        case 4002:
            // Expired or revoked token: refresh, then reconnect. If the
            // session was revoked, the refresh fails and the app signs out.
            do { _ = try await client.renewAccessToken() } catch {
                connection = .stopped("Your session has ended. Log in again.")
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
            connection = .stopped("Your session has ended. Log in again.")
            return
        }
        connection = .reconnecting
        let delay = min(30, pow(2, Double(attempt))) * Double.random(in: 0.8...1.2)
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        guard !closedByUs, task == nil else { return }
        await connect()
    }

    static func socketURL() -> URL {
        var components = URLComponents(url: AppConfig.baseURL, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        let path = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = path + "/ws"
        return components.url!
    }

    // MARK: - Incoming messages

    private func handle(_ data: Data) {
        guard let envelope = try? JSONCoding.makeDecoder().decode(ServerEnvelope.self, from: data) else { return }

        switch envelope.type {
        case "ack":
            ack(envelope, data: data)
            return
        case "error":
            replyError(envelope)
            return
        case "auth.expiring":
            Task { await renewToken() }
            return
        default:
            break
        }

        if envelope.type == "game.snapshot" { resyncInFlight = false }

        // Game events for another game (or account-level events) don't change the table.
        if let id = envelope.gameId, id != gameId { return }
        if envelope.gameId == nil && envelope.type != "player.connection" { return }

        if let seq = envelope.seq, envelope.type != "game.snapshot" {
            // Replayed events we already have.
            if seq <= table.lastSeq { return }
            // A gap: ask for what's missing.
            if table.lastSeq > 0 && seq > table.lastSeq + 1 {
                if !resyncInFlight { resync(from: table.lastSeq) }
                return
            }
        }

        if let seq = envelope.seq, envelope.type != "game.snapshot" { table.lastSeq = max(table.lastSeq, seq) }

        // Anything that moves the game on (or replaces the table) means the
        // run-out is over: show whatever is still held back first.
        if ["hand.started", "game.started", "game.snapshot", "action.required"].contains(envelope.type) {
            showHeldEvents()
        }
        if inRunOut, envelope.seq != nil {
            heldEvents.append((envelope.type, data))
            if heldEventsTask == nil {
                heldEventsTask = Task { [weak self] in await self?.releaseHeldEvents() }
            }
            return
        }

        apply(type: envelope.type, data: data)
        if envelope.type == "hands.revealed",
           (try? JSONCoding.makeDecoder().decode(ServerPayload<HandsRevealedEvent>.self, from: data))?.data.reason == "all_in" {
            inRunOut = true
        }
    }

    #if DEBUG
    /// Handles a server message as if it came from the socket, for tests.
    func receiveForTesting(_ text: String) { handle(Data(text.utf8)) }
    #endif

    /// Applies one game event to the table.
    private func apply(type: String, data: Data) {
        do {
            let previousTurn = table.toAct?.actionId
            try table.apply(type: type, data: data)
            tapForEvent(type, previousTurn: previousTurn)
            if type == "action.required" || type == "player.acted" { sendingAction = false }
            updatePreselection(after: type)
            updateCardsToShow(after: type)
            // An error about an earlier action (e.g. "That turn is over.") only
            // matters until the user's next turn or the end of the hand.
            if type == "hand.ended" || (type == "action.required" && table.isYourTurn) {
                actionError = nil
            }
            if type == "hand.ended" { inRunOut = false }
            if type == "pot.awarded" || type == "hand.ended" { scheduleAward() }
        } catch {
            // A message the app can't read: get a fresh snapshot instead of guessing.
            resync(from: 0)
        }
    }

    /// Takes the preselected action when the user's turn comes, if it still
    /// applies (otherwise the action bar shows as usual), and drops one that
    /// no longer can: a check after someone bets, or a call after the amount
    /// to call goes up.
    private func updatePreselection(after type: String) {
        if type == "hand.started" { preselection = nil }
        guard let picked = preselection else { return }
        if type == "action.required", table.isYourTurn, let legal = table.legalActions {
            preselection = nil
            let action: String? = switch picked {
            // Folding when the user could check for free would waste the hand.
            case .fold: legal.toCall > 0 && legal.option("fold") != nil ? "fold" : nil
            case .check: legal.option("check") != nil ? "check" : nil
            case .call(let amount):
                legal.option("call").map { ($0.amount ?? legal.toCall) == amount } == true ? "call" : nil
            }
            if let action {
                // Acted straight away: no taps for this turn.
                turnToTap = nil
                act(action)
            }
            return
        }
        guard let toCall = table.yourCallAmount else {
            preselection = nil
            return
        }
        switch picked {
        case .check where toCall > 0: preselection = nil
        case .call(let amount) where amount != toCall: preselection = nil
        default: break
        }
    }

    /// Starts each hand with no cards picked to show, and sends those picked
    /// during a hand once it's over.
    private func updateCardsToShow(after type: String) {
        switch type {
        case "hand.started", "game.started", "game.snapshot":
            if type == "hand.started" || !table.handIsOver {
                cardsToShow = []
                cardsSentToShow = []
            }
        case "hand.ended", "game.ended":
            sendCardsToShow()
            if type == "game.ended", let until = table.showCardsUntil {
                showWindowTask?.cancel()
                showWindowTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    self?.table.closeShowWindow()
                }
            }
        default:
            break
        }
    }

    /// Picks a hole card to show after the hand, or unpicks it if it hasn't
    /// been shown yet.
    func toggleShowing(_ card: String) {
        guard table.canShowCards, !cardsSentToShow.contains(card),
              table.yourSeat.flatMap({ table.seat($0)?.shownCards })?.contains(card) != true else { return }
        if cardsToShow.contains(card) {
            cardsToShow.remove(card)
        } else {
            cardsToShow.insert(card)
            if table.handIsOver { sendCardsToShow() }
        }
    }

    /// Whether a hole card is picked to show, or already shown.
    func isShowing(_ card: String) -> Bool {
        cardsToShow.contains(card)
            || table.yourSeat.flatMap({ table.seat($0)?.shownCards })?.contains(card) == true
    }

    private func sendCardsToShow() {
        guard table.canShowCards, let hand = table.handNumber, let own = table.yourHoleCards else { return }
        // In the order dealt.
        let cards = own.filter { cardsToShow.contains($0) && !cardsSentToShow.contains($0) }
        guard !cards.isEmpty else { return }
        cardsSentToShow.formUnion(cards)
        send("show_cards", ShowCardsData(gameId: gameId, handNumber: hand, cards: cards))
    }

    /// Taps for the start (three) and end (five) of each hand while the user
    /// is still playing. Turns are left to the game screen (`turnToTap`),
    /// which waits for the deal: five for the user's, and while they're
    /// still playing, one for anyone else's. A turn whose deadline has
    /// passed, such as one replayed after a reconnect, doesn't tap.
    private func tapForEvent(_ type: String, previousTurn: String?) {
        switch type {
        case "action.required":
            guard let toAct = table.toAct, toAct.actionId != previousTurn,
                  toAct.deadline.map({ $0 > .now }) ?? true else { return }
            if table.isYourTurn || table.yourSeatIfOut == nil {
                turnToTap = toAct.actionId
            }
        case "hand.started" where table.yourSeatIfOut == nil:
            Haptics.handStarted()
        case "hand.ended" where table.yourSeatIfOut == nil:
            Haptics.handEnded()
        default:
            break
        }
    }

    /// Pays the winnings shortly before the next hand, once the result has
    /// been shown: the chips fly to the winners, then their counts update. (`hand.ended` says when the next
    /// hand starts, so it reschedules.)
    private func scheduleAward() {
        awardTask?.cancel()
        guard let at = table.awardAt else { return }
        awardTask = Task { [weak self] in
            let delay = at.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            // The chips fly from the pot to the winners; pay when they land.
            self?.table.startChipFlight()
            try? await Task.sleep(for: .seconds(TableState.chipFlightDuration))
            guard !Task.isCancelled else { return }
            self?.table.awardWinnings()
        }
    }

    /// Shows the events held back during a run-out, pausing before each
    /// street and before the result.
    private func releaseHeldEvents() async {
        while let next = heldEvents.first {
            let pause: Duration? = switch next.type {
            case "street.dealt": Self.runOutStreetPause
            case "pot.awarded": Self.runOutResultPause
            default: nil
            }
            if let pause {
                try? await Task.sleep(for: pause)
                if Task.isCancelled { return }
            }
            // `showHeldEvents()` may have shown everything during the pause.
            guard !heldEvents.isEmpty else { break }
            let event = heldEvents.removeFirst()
            apply(type: event.type, data: event.data)
        }
        heldEventsTask = nil
    }

    /// Shows everything held back right away, and ends the run-out.
    private func showHeldEvents() {
        heldEventsTask?.cancel()
        heldEventsTask = nil
        let events = heldEvents
        heldEvents = []
        for event in events { apply(type: event.type, data: event.data) }
        inRunOut = false
    }

    private func ack(_ envelope: ServerEnvelope, data: Data) {
        guard let id = envelope.requestId, let type = pending.removeValue(forKey: id) else { return }
        if type == "resync" { resyncInFlight = false }
        if type == "forfeit" {
            forfeitResult = (try? JSONCoding.makeDecoder().decode(ServerPayload<ForfeitAck>.self, from: data))?.data
                ?? ForfeitAck(finishPlace: nil, payout: nil)
        }
    }

    private func replyError(_ envelope: ServerEnvelope) {
        let type = envelope.requestId.flatMap { pending.removeValue(forKey: $0) }
        if type == "action" { sendingAction = false }
        if type == "resync" { resyncInFlight = false }
        let code = envelope.error?.code ?? "error"
        // Too late to show cards (the next hand started): nothing to tell.
        if type == "show_cards", code == "show_window_closed" { return }
        actionError = envelope.error?.message ?? code
        // The table may be out of date (e.g. `stale_action`): resync.
        if ["stale_action", "not_your_turn"].contains(code), !resyncInFlight {
            resync(from: table.lastSeq)
        }
    }

    private func renewToken() async {
        guard let token = try? await client.renewAccessToken() else { return }
        send("auth.renew", AuthRenewData(accessToken: token))
    }

    // MARK: - Outgoing messages

    /// Takes a betting action. `amount` is the street total, for `bet` and `raise`.
    func act(_ action: String, amount: Int? = nil) {
        guard let toAct = table.toAct, table.isYourTurn, let hand = table.handNumber, !sendingAction else { return }
        actionError = nil
        sendingAction = true
        send("action", ActionData(gameId: gameId, handNumber: hand, actionId: toAct.actionId,
                                  action: action, amount: amount))
    }

    /// Leaves the game on purpose (API §11.7): over the socket if it's
    /// connected, otherwise with `POST /games/{id}/forfeit`.
    func forfeit() async throws {
        if task != nil, connection == .connected {
            send("forfeit", GameIdData(gameId: gameId))
        } else {
            try await client.forfeit(gameId: gameId)
            forfeitResult = ForfeitAck(finishPlace: nil, payout: nil)
        }
    }

    private func resync(from lastSeq: Int) {
        resyncInFlight = true
        send("resync", ResyncData(gameId: gameId, lastSeq: lastSeq))
    }

    private func send<T: Encodable>(_ type: String, _ data: T) {
        guard let task else { return }
        let requestId = UUID().uuidString
        pending[requestId] = type
        guard let body = try? JSONCoding.makeEncoder().encode(ClientMessage(type: type, requestId: requestId, data: data)),
              let text = String(data: body, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }
}
