import PhotosUI
import SwiftUI

/// The signed-in user's account: avatar, username, logging out, and
/// deleting the account (API §5).
struct ProfileView: View {
    @Environment(AppModel.self) private var model

    @State private var loadRunner = RequestRunner()
    @State private var wallet: Wallet?
    @State private var photo: PhotosPickerItem?
    @State private var avatarRunner = RequestRunner()
    /// The chosen photo, being moved and scaled before it's uploaded.
    @State private var photoToCrop: PhotoToCrop?
    @State private var changingUsername = false
    @State private var logoutRunner = RequestRunner()
    @State private var deleteRunner = RequestRunner()
    @State private var confirmingDelete = false

    var body: some View {
        List {
            if let error = loadRunner.error ?? model.launchError {
                Section { ErrorBanner(error: error) }
            }

            Section {
                VStack(spacing: 12) {
                    AvatarView(url: model.profile?.avatarUrl, size: 120)
                        .overlay { if avatarRunner.isRunning { ProgressView() } }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Text("Choose photo")
                    }
                    .disabled(avatarRunner.isRunning)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                if let error = avatarRunner.error {
                    ErrorBanner(error: error)
                }
            }

            Section {
                ValueRow(label: "Username", value: model.profile?.username ?? "—")
                ValueRow(label: "Chips", value: chipsText)
                Button("Change username") { changingUsername = true }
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
                    confirmingDelete = true
                }
                if let error = deleteRunner.error {
                    ErrorBanner(error: error)
                }
            } footer: {
                Text("Deletes your account and all your chips, including chips you bought. This can't be undone.")
            }
        }
        .navigationTitle("Account")
        .appBackground()
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("Delete your account?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) {
                Task { await deleteAccount() }
            }
        } message: {
            // API §5.7: the app must warn that unspent chips are forfeited.
            Text("This can't be undone. You'll lose all your chips, including chips you bought.")
        }
        .sheet(isPresented: $changingUsername) {
            NavigationStack { ChangeUsernameView() }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .sheet(item: $photoToCrop) { photo in
            NavigationStack {
                AvatarCropView(image: photo.image) { cropped in
                    Task { await upload(cropped) }
                }
            }
        }
    }

    private var chipsText: String {
        guard let wallet else { return "—" }
        var text = wallet.balance.formatted()
        if wallet.escrowed > 0 { text += " (\(wallet.escrowed.formatted()) held)" }
        return text
    }

    private func load() async {
        await loadRunner.run {
            async let profile = model.client.me()
            async let wallet = model.client.wallet()
            model.profile = try await profile
            self.wallet = try await wallet
            model.launchError = nil
        }
    }

    /// Reads the chosen photo and opens it for moving and scaling.
    private func load(_ item: PhotosPickerItem) async {
        await avatarRunner.run {
            defer { photo = nil }
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                throw APIError.local("Couldn't read that photo.")
            }
            photoToCrop = PhotoToCrop(image: AvatarCropView.prepared(image))
        }
    }

    /// Uploads the framed photo as a JPEG (API §5.3: at most 2 MB, each side
    /// 128–4,096 pixels).
    private func upload(_ image: UIImage) async {
        await avatarRunner.run {
            guard let jpeg = AvatarImage.jpeg(from: image) else {
                throw APIError.local("Couldn't prepare that photo for upload.")
            }
            _ = try await model.client.uploadAvatar(jpeg, contentType: "image/jpeg")
            model.profile = try await model.client.me()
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

/// Changes the username (`PATCH /me`, API §5.2), in a sheet that closes
/// once the change is saved.
private struct ChangeUsernameView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newUsername = ""
    @State private var runner = RequestRunner()
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField("New username", text: $newUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { save() }
                FieldHint(text: UsernameRules.hint, satisfied: UsernameRules.looksValid(newUsername))
                FieldError(message: runner.fieldErrors["username"])
            } footer: {
                if let current = model.profile?.username {
                    Text("Current username: \(current)")
                }
            }
            if let error = runner.error, runner.fieldErrors["username"] == nil {
                Section { ErrorBanner(error: error) }
            }
        }
        .navigationTitle("Change username")
        .appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if runner.isRunning {
                    ProgressView()
                } else {
                    Button("Save") { save() }
                        .disabled(newUsername.isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(runner.isRunning)
        .onAppear { focused = true }
    }

    private func save() {
        guard !newUsername.isEmpty else { return }
        Task {
            await runner.run {
                model.profile = try await model.client.updateUsername(newUsername)
                dismiss()
            }
        }
    }
}

/// A chosen photo waiting to be framed, for `.sheet(item:)`.
private struct PhotoToCrop: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Prepares a photo for `PUT /me/avatar`.
enum AvatarImage {
    /// The server crops to a square and stores 256 px at most, so 1,024 px is plenty.
    static let maxSide: CGFloat = 1024
    static let maxBytes = 2_000_000

    /// Draws the photo upright (applying its orientation), no larger than
    /// `maxSide`, and encodes it as a JPEG under `maxBytes`. Drawing it
    /// again also drops the photo's metadata, such as its location.
    static func jpeg(from image: UIImage) -> Data? {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.85, 0.7, 0.5, 0.3] {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                return data
            }
        }
        return nil
    }
}

/// A round avatar loaded from its URL, with a placeholder while it loads.
struct AvatarView: View {
    let url: String?
    var size: CGFloat = 56

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
