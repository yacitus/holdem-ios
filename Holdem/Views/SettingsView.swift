import SwiftUI

/// Settings (spec §3.6).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var baseURLText = AppConfig.baseURL.absoluteString
    @State private var pendingBaseURL: URL??
    @State private var confirmClear = false
    @State private var notice: String?

    private var enteredURL: URL? {
        let text = baseURLText.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host() != nil else { return nil }
        return url
    }

    var body: some View {
        Form {
            Section {
                TextField("API base URL", text: $baseURLText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                if enteredURL == nil {
                    FieldError(message: "Enter an http or https URL.")
                }
                Button("Apply") { pendingBaseURL = .some(enteredURL) }
                    .disabled(enteredURL == nil || enteredURL == AppConfig.baseURL)
                Button("Reset to default") { pendingBaseURL = .some(nil) }
                    .disabled(!AppConfig.hasBaseURLOverride)
            } header: {
                Text("API base URL")
            } footer: {
                Text("Default: \(AppConfig.defaultBaseURL.absoluteString). Changing it clears all stored state.")
            }

            Section("App") {
                ValueRow(label: "App version", value: AppConfig.clientVersion)
                ValueRow(label: "App ID", value: AppConfig.appId)
                ValueRow(label: "App Attest environment", value: AppConfig.appAttestEnvironment)
                #if DEBUG
                ValueRow(label: "Debug key", value: AppConfig.debugKey == nil ? "Not set" : "Set")
                #endif
            }

            Section {
                Button("Clear all stored state", role: .destructive) { confirmClear = true }
                if let notice {
                    NoticeBanner(text: notice, systemImage: "checkmark.circle.fill")
                }
            } footer: {
                Text("Deletes the tokens, the attestation key ID, and the attestation token from the Keychain.")
            }

            Section {
                NavigationLink("Diagnostics") { DiagnosticsView() }
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Clear all stored state?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear all stored state", role: .destructive) {
                Task {
                    await model.clearAllStoredState()
                    notice = "Cleared."
                }
            }
        } message: {
            Text("You'll be signed out, and the next request attests a new key.")
        }
        .confirmationDialog("Change the API base URL?",
                            isPresented: Binding(get: { pendingBaseURL != nil }, set: { if !$0 { pendingBaseURL = nil } }),
                            titleVisibility: .visible, presenting: pendingBaseURL) { target in
            Button("Clear state and change", role: .destructive) {
                Task {
                    await model.changeBaseURL(to: target)
                    baseURLText = AppConfig.baseURL.absoluteString
                    notice = "Base URL changed to \(AppConfig.baseURL.absoluteString)."
                }
            }
        } message: { _ in
            Text("A changed URL applies after clearing all stored state, so you'll be signed out.")
        }
    }
}
