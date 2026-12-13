import AuthenticationServices
import SwiftUI

/// The account's sign-in methods (API §5.6): list them, link Apple, add a
/// password to an Apple account, and unlink.
struct SignInMethodsView: View {
    @Environment(AppModel.self) private var model

    @State private var identities: [Identity]?
    @State private var loadRunner = RequestRunner()
    @State private var linkRunner = RequestRunner()
    @State private var unlinkRunner = RequestRunner()
    @State private var passwordRunner = RequestRunner()
    @State private var pendingUnlink: Identity?
    @State private var email = ""
    @State private var password = ""
    @State private var notice: String?

    private func has(_ provider: String) -> Bool {
        identities?.contains { $0.provider == provider } ?? false
    }

    var body: some View {
        List {
            if let error = loadRunner.error {
                Section { ErrorBanner(error: error) }
            }

            Section {
                if let identities {
                    if identities.isEmpty {
                        Text("None").foregroundStyle(.secondary)
                    }
                    ForEach(identities) { identity in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Self.name(of: identity.provider)).font(.headline)
                            Text(identity.email ?? "No email").foregroundStyle(.secondary)
                            if let linkedAt = identity.linkedAt {
                                Text("Linked \(linkedAt.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("Unlink", role: .destructive) { pendingUnlink = identity }
                        }
                    }
                } else if loadRunner.isRunning {
                    ProgressView()
                }
                if let error = unlinkRunner.error {
                    ErrorBanner(error: error)
                }
            } header: {
                Text("Linked")
            } footer: {
                Text("Swipe left to unlink. Unlinking Apple also revokes this app's access to the Apple ID.")
            }

            if let notice {
                Section { NoticeBanner(text: notice, systemImage: "checkmark.circle.fill") }
            }

            if identities != nil && !has("apple") {
                Section("Link Apple") {
                    AppleIDButton(type: .continue, isRunning: linkRunner.isRunning) {
                        Task { await linkApple() }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    if let error = linkRunner.error {
                        ErrorBanner(error: error)
                    }
                }
            }

            if identities != nil && !has("password") {
                Section("Add email and password") {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    FieldError(message: passwordRunner.fieldErrors["email"])
                    PasswordField(title: "Password", text: $password, contentType: .newPassword)
                    FieldHint(text: "At least 10 characters", satisfied: password.count >= 10)
                    FieldError(message: passwordRunner.fieldErrors["password"])
                    ActionButton(title: "Add", isRunning: passwordRunner.isRunning) {
                        Task { await addPassword() }
                    }
                    .disabled(email.isEmpty || password.isEmpty)
                    if let error = passwordRunner.error, passwordRunner.fieldErrors.isEmpty {
                        ErrorBanner(error: error)
                    }
                }
            }
        }
        .navigationTitle("Sign-in methods")
        .appBackground()
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("Unlink \(Self.name(of: pendingUnlink?.provider ?? ""))?",
                            isPresented: Binding(get: { pendingUnlink != nil }, set: { if !$0 { pendingUnlink = nil } }),
                            titleVisibility: .visible, presenting: pendingUnlink) { identity in
            Button("Unlink", role: .destructive) {
                Task { await unlink(identity) }
            }
        } message: { identity in
            Text("You won't be able to sign in with \(Self.name(of: identity.provider)) anymore.")
        }
    }

    static func name(of provider: String) -> String {
        switch provider {
        case "apple": "Apple"
        case "google": "Google"
        case "password": "Email and password"
        default: provider
        }
    }

    private func load() async {
        await loadRunner.run {
            identities = try await model.client.identities()
        }
    }

    private func linkApple() async {
        notice = nil
        await linkRunner.run {
            // Linking needs its own fresh nonce.
            let nonce = try await model.client.authNonce()
            let credential = try await AppleSignIn.authorize(nonce: nonce.nonce)
            _ = try await model.client.linkApple(credential)
            notice = "Apple linked."
            identities = try await model.client.identities()
        }
    }

    private func addPassword() async {
        notice = nil
        await passwordRunner.run {
            _ = try await model.client.addPassword(email: email, password: password)
            password = ""
            notice = "Email and password added."
            identities = try await model.client.identities()
        }
    }

    private func unlink(_ identity: Identity) async {
        notice = nil
        await unlinkRunner.run {
            try await model.client.unlinkIdentity(provider: identity.provider)
            notice = "\(Self.name(of: identity.provider)) unlinked."
            identities = try await model.client.identities()
        }
    }
}
