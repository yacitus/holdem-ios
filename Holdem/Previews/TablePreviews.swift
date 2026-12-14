#if DEBUG
import SwiftUI

// Sample tables for checking the table's layout without a live game. Debug
// builds only: Release (and TestFlight) builds don't contain this file's code.
//
// Each scenario is built by applying server events (API §10.5) to a
// `TableState`, so it also exercises the event handling.
//
// - In Xcode: the #Previews at the bottom show in the canvas.
// - In the Simulator: launch with `-tablePreview <scenario>`, optionally with
//   `-button <seat>` to move the dealer button, e.g.
//   `xcrun simctl launch booted online.holdemclose.app -tablePreview showdown -button 2`

enum TablePreview {
    enum Scenario: String, CaseIterable {
        /// Pre-flop, with bets out and the user to act (the action bar shows).
        case preflop
        /// The flop, with a bot to act.
        case flop
        /// The river: all five cards out, with bets on it and a bot to act.
        case river
        /// A showdown: the board, revealed cards, and the result.
        case showdown
        /// A showdown where two players split the pot, so two results show
        /// and the board sits at its highest.
        case split
        /// Everyone else folded to the user's raise: the hand is over, one
        /// bot has shown one of its cards and another both, and the user has
        /// shown their left card (the buttons beside their cards).
        case shown
        /// The user has been eliminated while the game goes on.
        case out
        /// Two players left: the button (`-button`) also posts the small
        /// blind, so it has two markers. The other player is the user, or
        /// seat 0 if the user has the button.
        case headsup
        /// Every seat has a four-digit bet, the widest a bet can be.
        case bigbets
        /// The user has folded, and the hand goes on to the flop without them.
        case folded
        /// The flop; then, after the table opens, the bots fold one by one, to
        /// show their cards being thrown in.
        case fold
        /// Pre-flop: the user and a bot all-in, the others folded, and their
        /// cards turned face up before the rest of the board is dealt.
        case allin
        /// Pre-flop with the blinds about to double; then the countdown runs
        /// out, the hand ends, and the next one starts with the blinds
        /// flashing at 20/40.
        case blinds
        /// A new hand; then, after the table opens, the hole cards are dealt
        /// around the table and the user's turned face up.
        case deal
        /// An empty table, as when a game opens; then the snapshot of its
        /// first hand arrives, and its cards are dealt around the table.
        case opening
    }

    /// The scenario from the launch arguments, if the app was launched with `-tablePreview`.
    static var launchScenario: (Scenario, button: Int)? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-tablePreview") else { return nil }
        let scenario = args.dropFirst(index + 1).first.flatMap(Scenario.init(rawValue:)) ?? .preflop
        let button = args.firstIndex(of: "-button").flatMap { Int(args.dropFirst($0 + 1).first ?? "") } ?? 4
        return (scenario, button)
    }

    static func table(_ scenario: Scenario, button: Int = 4) -> TableState {
        var table = TableState(gameId: "gme_preview", yourSeat: 2)
        let nextBlindsText = JSONCoding.formatDate(.now.addingTimeInterval(scenario == .blinds ? 3 : 72))
        let sb = (button + 1) % 5, bb = (button + 2) % 5
        // The bots show as not connected, as in real snapshots: they have no
        // WebSocket of their own.
        var events = [
            #"{"type":"game.snapshot","gameId":"gme_preview","data":{"gameId":"gme_preview","gameTypeId":"gt_test_bots","status":"in_progress","seq":1,"blinds":{"level":1,"smallBlind":10,"bigBlind":20,"nextIncreaseAt":"\#(nextBlindsText)"},"seats":[{"seat":0,"username":"bot_00000000000a","stack":1000,"status":"active","connected":false},{"seat":1,"username":"bot_00000000000b","stack":1000,"status":"active","connected":false},{"seat":2,"username":"You","stack":1000,"status":"active"},{"seat":3,"username":"bot_00000000000c","stack":1000,"status":"active","connected":false},{"seat":4,"username":"bot_00000000000d","stack":1000,"status":"active","connected":false}],"yourSeat":2,"hand":null,"standings":null}}"#,
            #"{"type":"hand.started","seq":2,"data":{"handNumber":1,"buttonSeat":\#(button),"smallBlindSeat":\#(sb),"bigBlindSeat":\#(bb),"smallBlind":10,"bigBlind":20,"stacks":{"0":1000,"1":1000,"2":1000,"3":1000,"4":1000}}}"#,
            #"{"type":"blinds.posted","seq":3,"data":{"posts":[{"seat":\#(sb),"type":"small_blind","amount":10},{"seat":\#(bb),"type":"big_blind","amount":20}],"pot":30}}"#,
            #"{"type":"cards.dealt","seq":4,"data":{"holeCards":["As","Kd"],"seatsDealt":[0,1,2,3,4]}}"#,
        ]
        // Who acts depends on the button, so the bets go to "the other seats".
        let others = (1...4).map { (button + 2 + $0) % 5 }.filter { $0 != 2 }
        let deadline = Date.now.addingTimeInterval(14)
        let deadlineText = JSONCoding.formatDate(deadline)

        if scenario == .headsup {
            let other = button == 2 ? 0 : 2
            events = [
                headsUpSnapshot(players: [button, other]),
                #"{"type":"hand.started","seq":2,"data":{"handNumber":31,"buttonSeat":\#(button),"smallBlindSeat":\#(button),"bigBlindSeat":\#(other),"smallBlind":40,"bigBlind":80,"stacks":{"\#(button)":2500,"\#(other)":2500}}}"#,
                #"{"type":"blinds.posted","seq":3,"data":{"posts":[{"seat":\#(button),"type":"small_blind","amount":40},{"seat":\#(other),"type":"big_blind","amount":80}],"pot":120}}"#,
                #"{"type":"cards.dealt","seq":4,"data":{"holeCards":["Qh","Qc"],"seatsDealt":[\#(min(button, other)),\#(max(button, other))]}}"#,
            ]
        }

        switch scenario {
        case .headsup:
            break
        case .opening:
            // Nothing yet: the snapshot comes later (`followUps`).
            return table
        case .deal:
            // Just the hand's start; the cards come later (`followUps`).
            events.removeLast()
        case .fold:
            // The flop's events; the folds come later (`followUps`).
            return Self.table(.flop, button: button)
        case .bigbets:
            // Not a real hand (the stacks don't add up), just the widest bets.
            for (offset, seat) in ([2] + others).enumerated() {
                events.append(acted(seat, offset == 0 ? "bet" : "raise", bet: 1000 + offset * 100, stack: 0, pot: 5000))
            }
        case .preflop, .blinds:
            events += [
                acted(others[0], "raise", bet: 60, stack: 940, pot: 90),
                // A timed-out fold, to show its red label.
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 90, timedOut: true),
                #"{"type":"action.required","seq":100,"data":{"seat":2,"actionId":"act_1_2","deadline":"\#(deadlineText)","timeoutAction":"fold","legalActions":{"toCall":60,"actions":[{"action":"fold"},{"action":"call","amount":60},{"action":"raise","min":100,"max":1000},{"action":"all_in","amount":1000}]}}}"#,
            ]
        case .allin:
            events += [
                acted(others[0], "all_in", bet: 1000, stack: 0, pot: 1030),
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 1030),
                acted(2, "all_in", bet: 1000, stack: 0, pot: 2030),
                acted(others[2], "fold", bet: 0, stack: 990, pot: 2030),
                #"{"type":"hands.revealed","seq":100,"data":{"reason":"all_in","hands":[{"seat":\#(others[0]),"holeCards":["Jc","Js"],"bestHand":{"description":"Pair of Jacks"}},{"seat":2,"holeCards":["As","Kd"],"bestHand":{"description":"High Card, Ace"}}]}}"#,
            ]
        case .folded:
            events += [
                acted(others[0], "raise", bet: 60, stack: 940, pot: 90),
                acted(2, "fold", bet: 0, stack: 1000, pot: 90),
                acted(others[1], "call", bet: 60, stack: 940, pot: 150),
                #"{"type":"street.dealt","seq":100,"data":{"street":"flop","cards":["Jh","7c","2d"],"board":["Jh","7c","2d"]}}"#,
                #"{"type":"action.required","seq":101,"data":{"seat":\#(others[0]),"actionId":"act_1_5","deadline":"\#(deadlineText)","timeoutAction":"check"}}"#,
            ]
        case .flop:
            events += [
                acted(others[0], "call", bet: 20, stack: 980, pot: 50),
                acted(2, "call", bet: 20, stack: 980, pot: 70),
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 70),
                #"{"type":"street.dealt","seq":100,"data":{"street":"flop","cards":["Jh","7c","2d"],"board":["Jh","7c","2d"]}}"#,
                acted(others[2], "bet", bet: 40, stack: 940, pot: 110),
                #"{"type":"action.required","seq":102,"data":{"seat":\#(others[0]),"actionId":"act_1_6","deadline":"\#(deadlineText)","timeoutAction":"fold"}}"#,
            ]
        case .river:
            events += [
                acted(others[0], "call", bet: 20, stack: 980, pot: 50),
                acted(2, "call", bet: 20, stack: 980, pot: 70),
                acted(others[1], "call", bet: 20, stack: 980, pot: 90),
                acted(others[2], "call", bet: 20, stack: 980, pot: 110),
                #"{"type":"street.dealt","seq":100,"data":{"street":"flop","cards":["Jh","7c","2d"],"board":["Jh","7c","2d"]}}"#,
                #"{"type":"street.dealt","seq":101,"data":{"street":"turn","cards":["Qs"],"board":["Jh","7c","2d","Qs"]}}"#,
                #"{"type":"street.dealt","seq":102,"data":{"street":"river","cards":["Th"],"board":["Jh","7c","2d","Qs","Th"]}}"#,
                acted(others[0], "bet", bet: 120, stack: 860, pot: 230),
                acted(2, "call", bet: 120, stack: 860, pot: 350),
                acted(others[1], "raise", bet: 400, stack: 580, pot: 750),
                #"{"type":"action.required","seq":110,"data":{"seat":\#(others[2]),"actionId":"act_1_9","deadline":"\#(deadlineText)","timeoutAction":"fold"}}"#,
            ]
        case .showdown:
            events += [
                acted(others[0], "raise", bet: 60, stack: 940, pot: 90),
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 90),
                acted(2, "call", bet: 60, stack: 940, pot: 150),
                #"{"type":"street.dealt","seq":100,"data":{"street":"flop","cards":["Jh","7c","2d"],"board":["Jh","7c","2d"]}}"#,
                #"{"type":"street.dealt","seq":101,"data":{"street":"turn","cards":["Qs"],"board":["Jh","7c","2d","Qs"]}}"#,
                #"{"type":"street.dealt","seq":102,"data":{"street":"river","cards":["Th"],"board":["Jh","7c","2d","Qs","Th"]}}"#,
                #"{"type":"hands.revealed","seq":103,"data":{"reason":"showdown","hands":[{"seat":\#(others[0]),"holeCards":["Jc","Js"],"bestHand":{"rank":"three_of_a_kind","description":"Three of a Kind, Jacks"}},{"seat":2,"holeCards":["As","Kd"],"bestHand":{"rank":"straight","description":"Straight, Ace High"}}]}}"#,
                #"{"type":"pot.awarded","seq":104,"data":{"pots":[{"potIndex":0,"amount":150,"winners":[{"seat":2,"amount":150}],"winningHand":"straight"}],"stacks":{"2":1090}}}"#,
                #"{"type":"hand.ended","seq":105,"data":{"handNumber":1}}"#,
            ]
        case .split:
            events += [
                acted(others[0], "raise", bet: 60, stack: 940, pot: 90),
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 90),
                acted(2, "call", bet: 60, stack: 940, pot: 150),
                #"{"type":"street.dealt","seq":100,"data":{"street":"flop","cards":["Jh","7c","2d"],"board":["Jh","7c","2d"]}}"#,
                #"{"type":"street.dealt","seq":101,"data":{"street":"turn","cards":["Qs"],"board":["Jh","7c","2d","Qs"]}}"#,
                #"{"type":"street.dealt","seq":102,"data":{"street":"river","cards":["Th"],"board":["Jh","7c","2d","Qs","Th"]}}"#,
                #"{"type":"hands.revealed","seq":103,"data":{"reason":"showdown","hands":[{"seat":\#(others[0]),"holeCards":["Ac","Kh"],"bestHand":{"rank":"straight","description":"Straight, Ace High"}},{"seat":2,"holeCards":["As","Kd"],"bestHand":{"rank":"straight","description":"Straight, Ace High"}}]}}"#,
                #"{"type":"pot.awarded","seq":104,"data":{"pots":[{"potIndex":0,"amount":150,"winners":[{"seat":2,"amount":75},{"seat":\#(others[0]),"amount":75}],"winningHand":"straight"}],"stacks":{"2":1015,"\#(others[0])":1015}}}"#,
                #"{"type":"hand.ended","seq":105,"data":{"handNumber":1}}"#,
            ]
        case .shown:
            events += [
                acted(2, "raise", bet: 60, stack: 940, pot: 90),
                acted(others[0], "fold", bet: 0, stack: 1000, pot: 90),
                acted(others[1], "fold", bet: 0, stack: 1000, pot: 90),
                acted(others[2], "fold", bet: 0, stack: 1000, pot: 90),
                // The big blind, the one seat not in `others`.
                acted((button + 2) % 5, "fold", bet: 20, stack: 980, pot: 90),
                #"{"type":"pot.awarded","seq":100,"data":{"pots":[{"potIndex":0,"amount":90,"winners":[{"seat":2,"amount":90}]}],"stacks":{"2":1030}}}"#,
                #"{"type":"hand.ended","seq":101,"data":{"handNumber":1}}"#,
                #"{"type":"cards.shown","seq":102,"data":{"handNumber":1,"seat":\#(others[1]),"cards":["Qh"]}}"#,
                #"{"type":"cards.shown","seq":103,"data":{"handNumber":1,"seat":\#(others[2]),"cards":["9c","9d"]}}"#,
                #"{"type":"cards.shown","seq":104,"data":{"handNumber":1,"seat":2,"cards":["As"]}}"#,
            ]
        case .out:
            // The user busts at the end of hand 1, and hand 2 is dealt without them.
            // The next seat clockwise that's still playing (not the user's, seat 2).
            func nextSeat(after seat: Int) -> Int { (seat + 1) % 5 == 2 ? 3 : (seat + 1) % 5 }
            let nextButton = nextSeat(after: button)
            let nextSB = nextSeat(after: nextButton)
            events += [
                #"{"type":"player.eliminated","seq":100,"data":{"seat":2,"finishPlace":4,"reason":"busted"}}"#,
                #"{"type":"hand.ended","seq":101,"data":{"handNumber":1}}"#,
                #"{"type":"hand.started","seq":102,"data":{"handNumber":2,"buttonSeat":\#(nextButton),"smallBlind":10,"bigBlind":20,"stacks":{"0":1000,"1":1000,"3":1000,"4":1000}}}"#,
                #"{"type":"cards.dealt","seq":103,"data":{"seatsDealt":[0,1,3,4]}}"#,
                acted(nextSB, "call", bet: 20, stack: 980, pot: 40),
            ]
        }

        // Number the events in order, as the server's `seq` would be.
        for (index, json) in events.enumerated() {
            let data = Data(json.utf8)
            guard let envelope = try? JSONCoding.makeDecoder().decode(ServerEnvelope.self, from: data) else {
                assertionFailure("Bad preview event: \(json)")
                continue
            }
            do { try table.apply(type: envelope.type, data: data) } catch {
                assertionFailure("Preview event failed: \(envelope.type): \(error)")
            }
            table.lastSeq = index + 1
        }
        return table
    }

    /// Events applied one by one after the table opens, for scenarios that
    /// show an animation. Lines of one entry are applied together.
    static func followUps(_ scenario: Scenario, button: Int = 4) -> [String] {
        if scenario == .blinds {
            let next = JSONCoding.formatDate(.now.addingTimeInterval(93))
            return [
                #"{"type":"hand.ended","data":{"handNumber":1}}"#,
                #"{"type":"blinds.increased","data":{"level":2,"smallBlind":20,"bigBlind":40,"nextIncreaseAt":"\#(next)"}}"#,
                #"{"type":"hand.started","data":{"handNumber":2,"buttonSeat":0,"smallBlindSeat":1,"bigBlindSeat":2,"smallBlind":20,"bigBlind":40,"stacks":{"0":1000,"1":1000,"2":1000,"3":1000,"4":1000}}}"#,
            ]
        }
        if scenario == .opening {
            // The first to act, if a bot, has already folded (bots act fast,
            // often before the game screen opens), and it's the next one's turn.
            let sb = (button + 1) % 5, bb = (button + 2) % 5
            let folder = (button + 3) % 5 == 2 ? nil : (button + 3) % 5
            let first = folder.map { ($0 + 1) % 5 } ?? (button + 3) % 5
            let deadline = JSONCoding.formatDate(.now.addingTimeInterval(24))
            let next = JSONCoding.formatDate(.now.addingTimeInterval(90))
            let names = ["bot_00000000000a", "bot_00000000000b", "You", "bot_00000000000c", "bot_00000000000d"]
            let seats = (0..<5).map { seat in
                let bet = seat == sb ? 10 : seat == bb ? 20 : 0
                let folded = seat == folder
                return #"{"seat":\#(seat),"username":"\#(names[seat])","stack":\#(1000 - bet),"status":"\#(folded ? "folded" : "active")","connected":\#(seat == 2),"streetBet":\#(bet),"hasCards":\#(!folded)}"#
            }
            let legal = first == 2
                ? #","yourLegalActions":{"toCall":20,"actions":[{"action":"fold"},{"action":"call","amount":20},{"action":"raise","min":40,"max":1000},{"action":"all_in","amount":1000}]}"#
                : ""
            return [
                #"{"type":"game.snapshot","gameId":"gme_preview","data":{"gameId":"gme_preview","gameTypeId":"gt_test_bots","status":"in_progress","seq":5,"blinds":{"level":1,"smallBlind":10,"bigBlind":20,"nextIncreaseAt":"\#(next)"},"seats":[\#(seats.joined(separator: ","))],"yourSeat":2,"hand":{"handNumber":1,"buttonSeat":\#(button),"smallBlindSeat":\#(sb),"bigBlindSeat":\#(bb),"street":"preflop","board":[],"pots":[],"yourHoleCards":["As","Kd"],"toAct":{"seat":\#(first),"actionId":"act_1_1","deadline":"\#(deadline)","timeoutAction":"fold"}\#(legal)},"standings":null}}"#,
            ]
        }
        if scenario == .deal {
            // The first turn comes with the cards, as from the server; the
            // table holds it back until they're dealt out.
            let first = (button + 3) % 5
            let deadline = JSONCoding.formatDate(.now.addingTimeInterval(24))
            let legal = first == 2
                ? #","legalActions":{"toCall":20,"actions":[{"action":"fold"},{"action":"call","amount":20},{"action":"raise","min":40,"max":1000},{"action":"all_in","amount":1000}]}"#
                : ""
            return [
                #"{"type":"cards.dealt","data":{"holeCards":["As","Kd"],"seatsDealt":[0,1,2,3,4]}}"#
                    + "\n"
                    + #"{"type":"action.required","data":{"seat":\#(first),"actionId":"act_1_1","deadline":"\#(deadline)","timeoutAction":"fold"\#(legal)}}"#,
            ]
        }
        guard scenario == .fold else { return [] }
        // The bots still holding cards, other than the one whose turn it is.
        let table = table(.flop, button: button)
        let folders = table.seats
            .filter { $0.hasCards && $0.seat != table.yourSeat && $0.seat != table.toAct?.seat }
            .map(\.seat)
        return folders.map { seat in
            #"{"type":"player.acted","data":{"seat":\#(seat),"action":"fold","streetBet":0,"stack":980,"pot":110}}"#
        }
    }

    /// A snapshot with only `players` still in; the other three are out.
    private static func headsUpSnapshot(players: [Int]) -> String {
        var place = 5
        let seats = (0..<5).map { seat -> String in
            if players.contains(seat) {
                return #"{"seat":\#(seat),"username":"bot_00000000000\#(seat)","stack":2500,"status":"active"}"#
            }
            defer { place -= 1 }
            return #"{"seat":\#(seat),"username":"bot_00000000000\#(seat)","stack":0,"status":"eliminated","finishPlace":\#(place)}"#
        }
        return #"{"type":"game.snapshot","data":{"gameId":"gme_preview","gameTypeId":"gt_test_bots","status":"in_progress","seq":1,"blinds":{"level":4,"smallBlind":40,"bigBlind":80},"seats":[\#(seats.joined(separator: ","))],"yourSeat":2,"hand":null,"standings":null}}"#
    }

    private static func acted(_ seat: Int, _ action: String, bet: Int, stack: Int, pot: Int,
                              timedOut: Bool = false) -> String {
        #"{"type":"player.acted","seq":0,"data":{"seat":\#(seat),"action":"\#(action)","streetBet":\#(bet),"stack":\#(stack),"pot":\#(pot),"auto":\#(timedOut)}}"#
    }
}

/// A sample table laid out like the game screen: under a navigation bar
/// and a status row, above the action bar. Matching the
/// layout matters, because the table's size decides where things go.
struct TablePreviewScreen: View {
    @State private var table: TableState
    @State private var preselection: GameSession.Preselection?
    /// The user's cards picked to show after the hand.
    @State private var showing: Set<String>
    /// Applied a little apart once the screen appears (`TablePreview.followUps`).
    private let followUps: [String]
    /// As on the game screen (`TableView.shownDeal`).
    @State private var shownDeal: Int
    init(table: TableState, followUps: [String] = []) {
        _table = State(initialValue: table)
        _shownDeal = State(initialValue: table.dealCount)
        _showing = State(initialValue: table.canShowCards ? Set(table.yourHoleCards?.prefix(1) ?? []) : [])
        self.followUps = followUps
    }

    var body: some View {
        NavigationStack {
                VStack(spacing: 0) {
                    HStack {
                        Text("TEST · seed 12345")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                        Spacer()
                        BlindsStatus(table: table)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    WaitingLine(table: table, isShown: table.dealCount <= shownDeal)
                    TableView(table: table, shownDeal: $shownDeal,
                              showCards: ShowCardsControl(isShowing: { showing.contains($0) },
                                                          toggle: { card in
                                                              if showing.contains(card) { showing.remove(card) } else { showing.insert(card) }
                                                          }))
                        .padding(.horizontal, 8)
                    // A VStack, not a Group: it keeps its height even when empty, as
                    // the Game tab's does.
                    VStack {
                        if let you = table.yourSeatIfOut {
                            Text("You're out, in place \(you.finishPlace ?? 0).").font(.headline)
                        } else if table.dealCount > shownDeal {
                            EmptyView()
                        } else if table.isYourTurn, let legal = table.legalActions {
                            ActionBar(legal: legal, bigBlind: table.bigBlind, isSending: false) { _, _ in }
                        } else if let toCall = table.yourCallAmount, table.toAct != nil {
                            PreselectBar(toCall: toCall, selection: preselection) { preselection = $0 }
                        }
                    }
                    .padding()
                    .frame(minHeight: GameLayout.bottomPanelHeight)
                }
                .background { PokerRoomBackground() }
                .navigationTitle("Hold 'em")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .tabBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Forfeit", role: .destructive) {} }
                }
            }
        .preferredColorScheme(.dark)
        .task {
            for json in followUps {
                try? await Task.sleep(for: .seconds(1.5))
                for line in json.split(separator: "\n") {
                    let data = Data(line.utf8)
                    if let envelope = try? JSONCoding.makeDecoder().decode(ServerEnvelope.self, from: data) {
                        _ = try? table.apply(type: envelope.type, data: data)
                    }
                }
            }
            // A finished hand: pay the winnings as GameSession does, a little
            // sooner, so the chips' flight can be seen.
            if !table.pendingStacks.isEmpty {
                try? await Task.sleep(for: .seconds(1.5))
                table.startChipFlight()
                try? await Task.sleep(for: .seconds(TableState.chipFlightDuration))
                table.awardWinnings()
            }
        }
    }
}

#Preview("Pre-flop, your turn") { TablePreviewScreen(table: TablePreview.table(.preflop)) }
#Preview("Flop") { TablePreviewScreen(table: TablePreview.table(.flop)) }
#Preview("River") { TablePreviewScreen(table: TablePreview.table(.river)) }
#Preview("Showdown") { TablePreviewScreen(table: TablePreview.table(.showdown)) }
#Preview("You're out") { TablePreviewScreen(table: TablePreview.table(.out)) }
#Preview("Bots fold") { TablePreviewScreen(table: TablePreview.table(.fold), followUps: TablePreview.followUps(.fold)) }
#Preview("You folded") { TablePreviewScreen(table: TablePreview.table(.folded)) }
#Preview("Four-digit bets") { TablePreviewScreen(table: TablePreview.table(.bigbets)) }
#Preview("Heads-up, your button") { TablePreviewScreen(table: TablePreview.table(.headsup, button: 2)) }
#Preview("Blinds double") { TablePreviewScreen(table: TablePreview.table(.blinds), followUps: TablePreview.followUps(.blinds)) }
#Preview("Deal") { TablePreviewScreen(table: TablePreview.table(.deal), followUps: TablePreview.followUps(.deal)) }
#Preview("Opening a game") { TablePreviewScreen(table: TablePreview.table(.opening), followUps: TablePreview.followUps(.opening)) }
#Preview("All in") { TablePreviewScreen(table: TablePreview.table(.allin)) }
#Preview("Button on your seat") { TablePreviewScreen(table: TablePreview.table(.preflop, button: 2)) }
#endif
