import SwiftUI

@main
struct HoldemApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { old, new in
            // Back in the foreground (not the launch itself, which `start()` covers).
            if new == .active && old == .background { model.becameActive() }
        }
    }
}
