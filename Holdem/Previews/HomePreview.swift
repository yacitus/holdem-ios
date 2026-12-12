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
}
#endif
