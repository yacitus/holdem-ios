import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            AccountTab()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
                .tag(AppModel.Tab.account)
            NavigationStack { AttestationView() }
                .tabItem { Label("Attestation", systemImage: "checkmark.shield") }
                .tag(AppModel.Tab.attestation)
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppModel.Tab.settings)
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
