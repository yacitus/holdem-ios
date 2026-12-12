import SwiftUI

/// Password reset, in two steps (spec §3.3, API §4.7).
struct PasswordResetView: View {
    @Environment(AppModel.self) private var model

    @State private var email = ""
    @State private var requestRunner = RequestRunner()
    @State private var requestSent = false

    @State private var token: String
    @State private var newPassword = ""
    @State private var confirmRunner = RequestRunner()
    @State private var passwordChanged = false

    init(initialToken: String? = nil) {
        _token = State(initialValue: initialToken ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ActionButton(title: "Send reset email", isRunning: requestRunner.isRunning) {
                    Task { await sendResetEmail() }
                }
                .disabled(email.isEmpty)
                if requestSent {
                    NoticeBanner(text: "If an account exists for that email, we've sent a link.",
                                 systemImage: "envelope.fill")
                }
                if let error = requestRunner.error {
                    ErrorBanner(error: error)
                }
            } header: {
                Text("1. Request a reset link")
            } footer: {
                Text("Staging sends reset emails from noreply@mail.holdemclose.online.")
            }

            Section {
                TextField("Paste token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                PasswordField(title: "New password", text: $newPassword, contentType: .newPassword)
                FieldHint(text: "At least 10 characters", satisfied: newPassword.count >= 10)
                FieldError(message: confirmRunner.fieldErrors["newPassword"])
                ActionButton(title: "Set password", isRunning: confirmRunner.isRunning) {
                    Task { await setPassword() }
                }
                .disabled(token.isEmpty || newPassword.isEmpty)
                if passwordChanged {
                    NoticeBanner(text: "Password changed. Log in with your new password.",
                                 systemImage: "checkmark.circle.fill")
                }
                if let error = confirmRunner.error {
                    ErrorBanner(error: error)
                }
            } header: {
                Text("2. Set a new password")
            } footer: {
                Text("Opening the link from the email fills in the token.")
            }
        }
        .navigationTitle("Reset password")
        .appBackground()
    }

    private func sendResetEmail() async {
        requestSent = false
        await requestRunner.run {
            try await model.client.requestPasswordReset(email: email)
            // The response doesn't say whether the account exists, so neither does the app.
            requestSent = true
        }
    }

    private func setPassword() async {
        passwordChanged = false
        await confirmRunner.run {
            try await model.client.confirmPasswordReset(token: token, newPassword: newPassword)
            newPassword = ""
            passwordChanged = true
            // The server has revoked every session, and the client has cleared the stored tokens.
            model.signedOut(notice: "Password changed. Log in with your new password.")
        }
    }
}
