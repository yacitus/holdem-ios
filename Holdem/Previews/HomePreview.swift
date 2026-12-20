#if DEBUG
import SwiftUI

// The home screen without the server, for checking its look and the chips'
// animations. Debug builds only. Launch with `-homePreview`: it shows a
// sample user with 5,000 chips, then a gain of 1,500, then a loss of 2,500.

enum HomePreview {
    static var isLaunched: Bool { ProcessInfo.processInfo.arguments.contains("-homePreview") }

    @MainActor
    static func runIfLaunched(_ model: AppModel) async {
        guard isLaunched else { return }
        model.showSampleHome(username: "RiverRat", chips: 5_000)
        try? await Task.sleep(for: .seconds(2.5))
        model.setSampleChips(6_500)
        try? await Task.sleep(for: .seconds(3.5))
        model.setSampleChips(4_000)
    }

    /// Two waiting lobbies to join.
    static let sampleLobbies: [GameLobby] = [
        lobby(id: "lby_a", host: "marina", joined: 3),
        lobby(id: "lby_b", host: "FlopHouse", joined: 1),
    ]

    private static func lobby(id: String, host: String, joined: Int) -> GameLobby {
        let players = (0..<joined).map { index in
            GameLobby.Player(userId: "usr_\(id)_\(index)", username: index == 0 ? host : "player \(index)",
                             avatarUrl: nil, joinedAt: nil)
        }
        return GameLobby(id: id, status: "waiting", hostUserId: players[0].userId, seed: nil, minPlayers: 2,
                         players: players, playersJoined: joined, seatsTotal: 5, gameId: nil,
                         cancelReason: nil, createdAt: nil, expiresAt: nil)
    }
}
#endif
