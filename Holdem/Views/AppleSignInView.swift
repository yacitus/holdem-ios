import AuthenticationServices
import SwiftUI

/// Apple's standard Sign in with Apple button. The flow itself is run by
/// `AppleSignIn`, because the server's nonce has to be fetched first.
struct AppleIDButton: View {
    var type: ASAuthorizationAppleIDButton.ButtonType = .signIn
    let isRunning: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Representable(type: type, style: colorScheme == .dark ? .white : .black, action: action)
            // The style is fixed when the UIKit button is made, so remake it
            // when the color scheme changes.
            .id(colorScheme)
            .frame(height: 44)
            // Match the list row's rounded clip on every corner.
            .clipShape(Capsule())
            .opacity(isRunning ? 0.5 : 1)
            .allowsHitTesting(!isRunning)
            .overlay { if isRunning { ProgressView() } }
            .accessibilityAddTraits(.isButton)
    }

    private struct Representable: UIViewRepresentable {
        let type: ASAuthorizationAppleIDButton.ButtonType
        let style: ASAuthorizationAppleIDButton.Style
        let action: () -> Void

        func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
            let button = ASAuthorizationAppleIDButton(authorizationButtonType: type, authorizationButtonStyle: style)
            button.cornerRadius = 22
            button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
            return button
        }

        func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) {
            context.coordinator.action = action
        }

        func makeCoordinator() -> Coordinator { Coordinator(action: action) }

        final class Coordinator: NSObject {
            var action: () -> Void
            init(action: @escaping () -> Void) { self.action = action }
            @objc func tapped() { action() }
        }
    }
}

/// The Sign in with Apple section of the login screen (API §4.4). The same
/// call signs in to an existing account or, if the Apple ID has none, asks
/// whether to create one and, after the user picks a username, creates it.
///
/// The sheet for a new account isn't presented from here: this is a section
/// of a Form, whose rows SwiftUI rebuilds as it likes, and a sheet hung on
/// one can vanish as soon as it appears. `onNoAccount` hands the credential
/// to the screen (`LoginView`), which presents `NewAccountSheet`.
struct AppleSignInSection: View {
    var buttonType: ASAuthorizationAppleIDButton.ButtonType = .signIn
    /// After `422 username_required`: the Apple ID has no account yet.
    let onNoAccount: (AppleCredential) -> Void
    @Environment(AppModel.self) private var model
    @State private var runner = RequestRunner()

    var body: some View {
        Section {
            AppleIDButton(type: buttonType, isRunning: runner.isRunning) {
                Task { await signIn() }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if let error = runner.error {
                ErrorBanner(error: error)
            }
        } footer: {
            Text("If this Apple ID isn't linked to an account yet, you can create one with it.")
        }
    }

    private func signIn() async {
        await runner.run {
            // 1. A fresh nonce from the server, 2. Apple's sheet, 3. the server.
            let nonce = try await model.client.authNonce()
            let credential = try await AppleSignIn.authorize(nonce: nonce.nonce)
            do {
                let response = try await model.client.signInWithApple(credential)
                model.didAuthenticate(response)
            } catch APIError.server(let error) where error.code == "username_required" {
                onNoAccount(credential)
            }
        }
    }
}

/// An Apple ID with no account yet, waiting for the user to create one.
struct PendingSignUp: Identifiable {
    let credential: AppleCredential
    var id: String { credential.nonce }
}

/// The sheet for creating an account with an Apple ID that has none: asks
/// first, then for the username. Present it from a whole screen, not a row.
struct NewAccountSheet: View {
    let credential: AppleCredential
    /// False on the create-an-account screen, where the user has already
    /// said they want one: straight to the username.
    var asksFirst = true
    let onSignedIn: (AuthResponse) -> Void

    var body: some View {
        NavigationStack {
            NewAccountView(credential: credential, creating: !asksFirst, onSignedIn: onSignedIn)
        }
        .interactiveDismissDisabled()
    }
}

/// After `422 username_required`: asks whether to create an account with
/// this Apple ID, then, if so, for its username (`ChooseUsernameView`).
private struct NewAccountView: View {
    let credential: AppleCredential
    let onSignedIn: (AuthResponse) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var creating: Bool

    init(credential: AppleCredential, creating: Bool, onSignedIn: @escaping (AuthResponse) -> Void) {
        self.credential = credential
        self.onSignedIn = onSignedIn
        _creating = State(initialValue: creating)
    }

    var body: some View {
        if creating {
            ChooseUsernameView(credential: credential, onSignedIn: onSignedIn)
        } else {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No account for this Apple ID")
                            .font(.headline)
                        Text("This Apple ID isn't linked to a Hold 'em account yet. Would you like to create one with it?")
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Button("Create account") { creating = true }
                        .bold()
                        .frame(maxWidth: .infinity)
                    Button("Cancel", role: .cancel) { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Sign in with Apple")
            .navigationBarTitleDisplayMode(.inline)
            .appBackground()
        }
    }
}

/// Picks a username for a new account after `422 username_required`, then
/// sends the same identity token and nonce again (API §4.4).
struct ChooseUsernameView: View {
    let credential: AppleCredential
    let onSignedIn: (AuthResponse) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var runner = RequestRunner()

    var body: some View {
        Form {
            Section {
                if let email = credential.email {
                    ValueRow(label: "Apple email", value: email)
                }
                TextField("Username", text: $username)
                    .textContentType(.nickname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                FieldHint(text: UsernameRules.hint, satisfied: UsernameRules.looksValid(username))
                FieldError(message: runner.fieldErrors["username"])
            } header: {
                Text("Choose a username")
            } footer: {
                Text("This Apple ID isn't linked to an account yet, so a new one will be created. Apple's sign-in expires after about 10 minutes.")
            }
            if let error = runner.error, runner.fieldErrors["username"] == nil {
                Section { ErrorBanner(error: error) }
            }
            Section {
                ActionButton(title: "Create account", isRunning: runner.isRunning) {
                    Task { await create() }
                }
                .disabled(username.isEmpty)
            }
        }
        .navigationTitle("New account")
        .appBackground()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func create() async {
        await runner.run {
            onSignedIn(try await model.client.signInWithApple(credential, username: username))
        }
    }
}
