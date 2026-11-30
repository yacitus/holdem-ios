import SwiftUI

/// Register (spec §3.1, API §4.2).
struct RegisterView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var runner = RequestRunner()

    private var usernameLooksValid: Bool {
        (3...20).contains(username.count) && username.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    var body: some View {
        Form {
            Section("Email") {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                FieldError(message: runner.fieldErrors["email"])
            }
            Section("Password") {
                PasswordField(title: "Password", text: $password, contentType: .newPassword)
                FieldHint(text: "At least 10 characters", satisfied: password.count >= 10)
                FieldError(message: runner.fieldErrors["password"])
            }
            Section("Username") {
                TextField("Username", text: $username)
                    .textContentType(.nickname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                FieldHint(text: "3–20 letters, numbers, and underscores", satisfied: usernameLooksValid)
                FieldError(message: runner.fieldErrors["username"])
            }
            if let error = runner.error {
                Section { ErrorBanner(error: error) }
            }
            Section {
                // Client-side hints don't block the request: the server is the authority.
                ActionButton(title: "Create account", isRunning: runner.isRunning) {
                    Task { await register() }
                }
            }
        }
        .navigationTitle("Create an account")
    }

    private func register() async {
        await runner.run {
            let response = try await model.client.register(email: email, password: password, username: username)
            password = ""
            model.didAuthenticate(response)
        }
    }
}
