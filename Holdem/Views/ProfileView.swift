import SwiftUI

/// The signed-in user's profile (spec §3.4, API §5.1, §5.2, §5.5).
struct ProfileView: View {
    @Environment(AppModel.self) private var model

    @State private var loadRunner = RequestRunner()
    @State private var newUsername = ""
    @State private var usernameRunner = RequestRunner()
    @State private var usernameSaved = false
    @State private var lookupId = ""
    @State private var lookupRunner = RequestRunner()
    @State private var lookupResult: [String: JSONValue]?
    @State private var logoutRunner = RequestRunner()
    @State private var deleteRunner = RequestRunner()
    @State private var confirmDelete = false

    var body: some View {
        List {
            if let error = loadRunner.error ?? model.launchError {
                Section { ErrorBanner(error: error) }
            }

            if let profile = model.profile {
                Section("Profile") {
                    ValueRow(label: "Username", value: profile.username)
                    ValueRow(label: "User ID", value: profile.id, copyable: true)
                    ValueRow(label: "Created", value: profile.createdAt?.localText ?? "—")
                    ValueRow(label: "Avatar URL", value: profile.avatarUrl ?? "null")
                }
                Section("Stats") {
                    JSONRows(value: profile.stats)
                }
            } else if loadRunner.isRunning {
                Section { ProgressView() }
            }

            if !model.extras.isEmpty {
                Section {
                    ForEach(model.extras, id: \.name) { extra in
                        ValueRow(label: extra.name, value: extra.value?.displayText ?? "null")
                    }
                } header: {
                    Text("From login")
                } footer: {
                    Text("Filled in by later phases.")
                }
            }

            Section("Change username") {
                TextField("New username", text: $newUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                FieldHint(text: UsernameRules.hint, satisfied: UsernameRules.looksValid(newUsername))
                FieldError(message: usernameRunner.fieldErrors["username"])
                ActionButton(title: "Save", isRunning: usernameRunner.isRunning) {
                    Task { await saveUsername() }
                }
                .disabled(newUsername.isEmpty)
                if usernameSaved {
                    NoticeBanner(text: "Username changed.", systemImage: "checkmark.circle.fill")
                }
                if let error = usernameRunner.error {
                    ErrorBanner(error: error)
                }
            }

            Section("Look up a player") {
                TextField("User ID (usr_…)", text: $lookupId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                ActionButton(title: "Look up", isRunning: lookupRunner.isRunning) {
                    Task { await lookUp() }
                }
                .disabled(lookupId.trimmingCharacters(in: .whitespaces).isEmpty)
                if let error = lookupRunner.error {
                    if error.serverError?.status == 404 {
                        NoticeBanner(text: "Player not found", systemImage: "person.fill.questionmark")
                    } else {
                        ErrorBanner(error: error)
                    }
                }
                if let lookupResult {
                    ForEach(lookupResult.keys.sorted(), id: \.self) { key in
                        ValueRow(label: key, value: lookupResult[key]?.displayText ?? "null")
                    }
                }
            }

            Section {
                NavigationLink("Sign-in methods") { SignInMethodsView() }
            }

            Section {
                ActionButton(title: "Log out", role: .destructive, isRunning: logoutRunner.isRunning) {
                    Task { await logOut(allSessions: false) }
                }
                ActionButton(title: "Log out everywhere", role: .destructive, isRunning: logoutRunner.isRunning) {
                    Task { await logOut(allSessions: true) }
                }
                if let error = logoutRunner.error {
                    ErrorBanner(error: error)
                }
            }

            Section {
                ActionButton(title: "Delete account", role: .destructive, isRunning: deleteRunner.isRunning) {
                    confirmDelete = true
                }
                if let error = deleteRunner.error {
                    ErrorBanner(error: error)
                }
            } footer: {
                Text("If Apple is linked, the server also revokes this app's access to the Apple ID.")
            }
        }
        .navigationTitle(model.profile?.username ?? "Profile")
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) {
                Task { await deleteAccount() }
            }
        } message: {
            // API §5.7: the app must warn that unspent chips are forfeited.
            Text("This can't be undone. All your chips, including chips you bought, will be lost.")
        }
    }

    private func load() async {
        await loadRunner.run {
            model.profile = try await model.client.me()
            model.launchError = nil
        }
    }

    private func saveUsername() async {
        usernameSaved = false
        await usernameRunner.run {
            model.profile = try await model.client.updateUsername(newUsername)
            newUsername = ""
            usernameSaved = true
        }
    }

    private func lookUp() async {
        lookupResult = nil
        await lookupRunner.run {
            lookupResult = try await model.client.publicProfile(userId: lookupId.trimmingCharacters(in: .whitespaces))
        }
    }

    private func deleteAccount() async {
        await deleteRunner.run {
            try await model.client.deleteAccount()
            model.signedOut(notice: "Your account was deleted.")
        }
    }

    private func logOut(allSessions: Bool) async {
        await logoutRunner.run {
            // The client clears the stored tokens whether or not this succeeds.
            defer { model.signedOut() }
            try await model.client.logout(allSessions: allSessions)
        }
    }
}

/// Shows a JSON object's fields as rows, or the value itself if it isn't an object.
struct JSONRows: View {
    let value: JSONValue?

    var body: some View {
        if let object = value?.objectValue {
            if object.isEmpty {
                Text("{}").foregroundStyle(.secondary)
            }
            ForEach(object.keys.sorted(), id: \.self) { key in
                ValueRow(label: key, value: object[key]?.displayText ?? "null")
            }
        } else {
            Text(value?.displayText ?? "null").foregroundStyle(.secondary)
        }
    }
}
