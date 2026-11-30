import SwiftUI
import UIKit

/// The standard error banner (spec §7), with **Copy details** for bug reports.
struct ErrorBanner: View {
    let error: APIError

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error.displayMessage, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Button("Copy details") {
                UIPasteboard.general.string = error.copyDetails
            }
            .font(.footnote)
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An informational message, such as a success notice.
struct NoticeBanner: View {
    let text: String
    var systemImage = "info.circle.fill"

    var body: some View {
        Label(text, systemImage: systemImage)
            .foregroundStyle(.secondary)
    }
}

/// A server message shown under the form field it belongs to.
struct FieldError: View {
    let message: String?

    var body: some View {
        if let message, !message.isEmpty {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }
}

/// A client-side hint under a field. The server is the authority.
struct FieldHint: View {
    let text: String
    let satisfied: Bool

    var body: some View {
        Label(text, systemImage: satisfied ? "checkmark.circle" : "circle")
            .font(.footnote)
            .foregroundStyle(satisfied ? .green : .secondary)
    }
}

/// A password field with a show/hide toggle.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    var contentType: UITextContentType = .password
    @State private var isVisible = false

    var body: some View {
        HStack {
            Group {
                if isVisible {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button {
                isVisible.toggle()
            } label: {
                Image(systemName: isVisible ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isVisible ? "Hide password" : "Show password")
        }
    }
}

/// A button that shows a progress indicator while its action runs.
struct ActionButton: View {
    let title: String
    var role: ButtonRole?
    let isRunning: Bool
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack {
                Text(title)
                if isRunning {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isRunning)
    }
}

/// A label and value row, where tapping the value copies it.
struct ValueRow: View {
    let label: String
    let value: String
    var copyable = false
    @State private var copied = false

    var body: some View {
        LabeledContent(label) {
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                    copied = true
                } label: {
                    Text(copied ? "Copied" : value)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                .buttonStyle(.borderless)
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } else {
                Text(value)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
    }
}

extension Date {
    /// Local date and time, for display.
    var localText: String { formatted(date: .abbreviated, time: .standard) }
}

/// Runs an API call for a view, tracking progress and the last error.
@MainActor
@Observable
final class RequestRunner {
    private(set) var isRunning = false
    var error: APIError?

    var fieldErrors: [String: String] { error?.serverError?.fieldErrors ?? [:] }

    func run(_ operation: @MainActor () async throws -> Void) async {
        guard !isRunning else { return }
        isRunning = true
        error = nil
        defer { isRunning = false }
        do {
            try await operation()
        } catch is CancellationError {
        } catch {
            self.error = APIError.from(error)
        }
    }
}
