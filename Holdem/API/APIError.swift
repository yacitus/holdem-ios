import DeviceCheck
import Foundation

/// An error response from the server, in the shape of API §12.
nonisolated struct ServerError: Sendable, Equatable {
    let status: Int
    let code: String
    let message: String
    let details: JSONValue?
    let requestId: String?
    /// Seconds from the `Retry-After` header, if any.
    let retryAfter: TimeInterval?

    /// `details.reason`, used by attestation errors.
    var reason: String? { details?["reason"]?.stringValue }

    /// Messages to show under form fields, keyed by field name (spec §3.1).
    var fieldErrors: [String: String] {
        switch code {
        case "username_taken": return ["username": message]
        case "email_taken": return ["email": message]
        case "validation_failed":
            guard let fields = details?["fields"]?.objectValue else { return [:] }
            return fields.mapValues { value in
                switch value {
                case .array(let items): return items.map(\.displayText).joined(separator: "\n")
                default: return value.displayText
                }
            }
        default: return [:]
        }
    }
}

nonisolated enum APIError: Error, Sendable {
    /// The server answered with an error body.
    case server(ServerError)
    /// No response: the request didn't reach the server or the answer was lost.
    case network(String)
    /// The server answered, but not in a form the app understands.
    case invalidResponse(status: Int, description: String)
    /// A signed-in request was made with no stored session.
    case notSignedIn
    /// App Attest isn't available and there's no debug key to fall back on.
    case deviceUnsupported
    /// DeviceCheck failed.
    case deviceCheck(code: Int, description: String)
    /// Something else on the device failed, such as the Keychain.
    case local(String)

    static func from(_ error: Error) -> APIError {
        switch error {
        case let error as APIError: return error
        case let error as DCError: return .deviceCheck(code: error.code.rawValue, description: error.localizedDescription)
        case let error as URLError: return .network(error.localizedDescription)
        default: return .local(String(describing: error))
        }
    }

    var serverError: ServerError? {
        if case .server(let error) = self { return error }
        return nil
    }

    var code: String? { serverError?.code }

    /// What to show in the error banner. Decisions are made from `code`, never
    /// from `message` (spec §7).
    var displayMessage: String {
        switch self {
        case .network:
            return "Can't reach the server. Check your connection."
        case .invalidResponse(let status, _):
            return "The server sent a response the app doesn't understand (HTTP \(status))."
        case .notSignedIn:
            return "You're not signed in."
        case .deviceUnsupported:
            return "This device can't be verified."
        case .deviceCheck(let code, let description):
            return "App Attest failed (DCError \(code)): \(description)"
        case .local(let description):
            return description
        case .server(let error):
            return Self.message(for: error)
        }
    }

    private static func message(for error: ServerError) -> String {
        let wait = error.retryAfter.map { " " + Self.retryText($0) } ?? ""
        switch error.code {
        case "invalid_credentials":
            return "The email or password is wrong."
        case "account_locked":
            if let until = error.details?["lockedUntil"]?.stringValue.flatMap(JSONCoding.parseDate) {
                return "Too many failed logins. Try again at \(until.formatted(date: .abbreviated, time: .standard))."
            }
            return "Too many failed logins.\(wait)"
        case "too_many_attempts", "rate_limited":
            return "Too many requests.\(wait.isEmpty ? " Try again later." : wait)"
        case "request_in_progress":
            return "That request is still in progress.\(wait)"
        case "client_upgrade_required":
            let minimum = error.details?["minimumVersion"]?.displayText
            return "Please update the app." + (minimum.map { " The minimum version is \($0)." } ?? "")
        case "service_unavailable" where error.details?["provider"] != nil:
            let provider = error.details?["provider"]?.stringValue == "apple" ? "Apple" : "this provider"
            return "Signing in with \(provider) isn't available right now.\(wait)"
        case "account_exists_for_email":
            return "An account with this Apple ID's email already exists. Log in with your email and password, then link Apple under Sign-in methods on the account screen."
        case "identity_token_invalid":
            return "Apple's sign-in couldn't be verified. Try again."
        case "in_active_game":
            return "You can't do that while you're in a game or waiting for one."
        case "identity_already_linked":
            return "This Apple ID is already linked to another account."
        case "provider_already_linked":
            return "This account already has a sign-in method of that kind. Unlink it first."
        case "last_identity":
            return "You can't remove your only sign-in method."
        case "in_test_game_lobby":
            return "You're waiting in a test game lobby. Return to it, or leave it first."
        case "test_game_lobby_closed":
            return "That lobby has already started or been cancelled."
        case "nonce_invalid":
            return "This sign-in attempt has expired or was already used. Start again."
        case "internal_error", "service_unavailable":
            return "Something went wrong. Try again."
        case "attestation_unavailable":
            var text = "Can't verify this app right now.\(wait)"
            if let reason = error.reason { text += " (\(reason))" }
            return text
        case "attestation_invalid":
            return error.message + (error.reason.map { " (reason: \($0))" } ?? "")
        case "refresh_token_invalid", "unauthenticated":
            return "Your session has ended. Log in again."
        case "reset_token_invalid":
            return "This link is invalid or has expired. Ask for a new one."
        case "bad_request":
            if let header = error.details?["header"]?.displayText {
                return "\(error.message) (header: \(header))"
            }
            return error.message
        default:
            return error.message
        }
    }

    static func retryText(_ seconds: TimeInterval) -> String {
        let seconds = Int(seconds.rounded(.up))
        if seconds < 90 { return "Try again in \(seconds) second\(seconds == 1 ? "" : "s")." }
        let minutes = Int((Double(seconds) / 60).rounded(.up))
        return "Try again in \(minutes) minutes."
    }

    /// Text for the banner's **Copy details** button: HTTP status, `code`,
    /// `message`, `details`, and `requestId` (spec §3).
    var copyDetails: String {
        switch self {
        case .server(let error):
            var lines = [
                "HTTP \(error.status)",
                "code: \(error.code)",
                "message: \(error.message)",
                "details: \(error.details?.jsonText ?? "null")",
                "requestId: \(error.requestId ?? "none")",
            ]
            if let retryAfter = error.retryAfter { lines.append("Retry-After: \(Int(retryAfter))") }
            return lines.joined(separator: "\n")
        case .network(let description):
            return "No response from the server\n\(description)"
        case .invalidResponse(let status, let description):
            return "HTTP \(status)\nInvalid response: \(description)"
        case .deviceCheck(let code, let description):
            return "DCError \(code)\n\(description)"
        default:
            return displayMessage
        }
    }
}
