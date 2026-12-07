import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        // `-tablePreview <scenario>` shows a sample table instead (Previews/TablePreviews.swift).
        if AvatarCropPreview.isLaunched {
            // `-cropPreview` shows the avatar crop screen (Previews/AvatarCropPreview.swift).
            NavigationStack { AvatarCropView(image: AvatarCropPreview.samplePhoto) { _ in } }
        } else if let (scenario, button) = TablePreview.launchScenario {
            TablePreviewScreen(table: TablePreview.table(scenario, button: button),
                               followUps: TablePreview.followUps(scenario, button: button))
        } else {
            tabs
        }
        #else
        tabs
        #endif
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.selectedTab) {
            AccountTab()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
                .tag(AppModel.Tab.account)
            // In every build, TestFlight included. The test games guide (§1)
            // says to leave test games out of release builds, so take this
            // out or put it behind a flag before an App Store release.
            GameTab()
                .tabItem { Label("Game", systemImage: "suit.spade.fill") }
                .tag(AppModel.Tab.game)
        }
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

private struct AccountTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            switch model.sessionState {
            case .checking:
                ProgressView("Checking your session…")
            case .signedOut:
                LoginView()
            case .signedIn:
                ProfileView()
            }
        }
    }
}
