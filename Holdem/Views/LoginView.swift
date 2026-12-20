import SwiftUI

/// Log in (API §4.3).
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var runner = RequestRunner()
    /// An Apple ID with no account yet (`AppleSignInSection`).
    @State private var pendingSignUp: PendingSignUp?

    var body: some View {
        Form {
            if let notice = model.signedOutNotice {
                Section { NoticeBanner(text: notice) }
            }
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                PasswordField(title: "Password", text: $password)
            }
            if let error = runner.error {
                Section { ErrorBanner(error: error) }
            }
            Section {
                ActionButton(title: "Log in", isRunning: runner.isRunning) {
                    Task { await logIn() }
                }
                .disabled(email.isEmpty || password.isEmpty)
            }
            AppleSignInSection { pendingSignUp = PendingSignUp(credential: $0) }
            Section {
                NavigationLink("Create an account") { RegisterView() }
                NavigationLink("Forgot password?") { PasswordResetView() }
            }
        }
        .navigationTitle("Log in")
        .appBackground()
        // On the Form, not on its Apple section: see `AppleSignInSection`.
        .sheet(item: $pendingSignUp) { item in
            NewAccountSheet(credential: item.credential) { response in
                pendingSignUp = nil
                model.didAuthenticate(response)
            }
        }
    }

    private func logIn() async {
        await runner.run {
            let response = try await model.client.login(email: email, password: password)
            password = ""
            model.didAuthenticate(response)
        }
    }
}
