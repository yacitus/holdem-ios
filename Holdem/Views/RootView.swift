import SwiftUI

/// The app's screens: the casino background with the login or home screen,
/// or the game table while a game is open.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        if AvatarCropPreview.isLaunched {
            // `-cropPreview` shows the avatar crop screen (Previews/AvatarCropPreview.swift).
            NavigationStack { AvatarCropView(image: AvatarCropPreview.samplePhoto) { _ in } }
        } else if let (scenario, button) = TablePreview.launchScenario {
            // `-tablePreview <scenario>` shows a sample table (Previews/TablePreviews.swift).
            TablePreviewScreen(table: TablePreview.table(scenario, button: button),
                               followUps: TablePreview.followUps(scenario, button: button))
        } else {
            screens
                .task { await HomePreview.runIfLaunched(model) }
        }
        #else
        screens
        #endif
    }

    private var screens: some View {
        @Bindable var model = model
        return Group {
            if let game = model.game, model.sessionState == .signedIn {
                // The table, without the casino background.
                NavigationStack { GameScreen(game: game) }
            } else {
                switch model.sessionState {
                case .checking:
                    ProgressView("Checking your session…")
                        .tint(.white)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { AppBackground() }
                case .signedOut:
                    NavigationStack { LoginView() }
                case .signedIn:
                    HomeView()
                }
            }
        }
        // The casino background is dark, so the screens on it use the dark
        // appearance. The game table keeps the system's.
        .preferredColorScheme(model.game == nil ? .dark : nil)
        .sheet(item: $model.resetLink) { link in
            NavigationStack {
                PasswordResetView(initialToken: link.token)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { model.resetLink = nil }
                        }
                    }
            }
        }
    }
}
