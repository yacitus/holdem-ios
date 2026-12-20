import AuthenticationServices
import CryptoKit
import UIKit

/// Runs the native Sign in with Apple flow (API §4.4, step 2).
///
/// The server's nonce goes to Apple as the lowercase hex SHA-256 of the
/// nonce, which is what Apple puts in the identity token's `nonce` claim and
/// what the server checks.
@MainActor
final class AppleSignIn: NSObject {
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?
    /// Keeps the controller alive until it calls the delegate.
    private var controller: ASAuthorizationController?

    /// Shows the Apple sheet and returns the credential, with `nonce` attached.
    /// Throws `CancellationError` if the user closes the sheet, which
    /// `RequestRunner` doesn't show as an error.
    static func authorize(nonce: String) async throws -> AppleCredential {
        let credential = try await AppleSignIn().run(hashedNonce: sha256Hex(nonce))
        guard let tokenData = credential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8) else {
            throw APIError.local("Apple didn't return an identity token.")
        }
        let authorizationCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        return AppleCredential(identityToken: identityToken, authorizationCode: authorizationCode,
                               nonce: nonce, email: credential.email)
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func run(hashedNonce: String) async throws -> ASAuthorizationAppleIDCredential {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        // The username is chosen in the app, so the name isn't needed. The
        // email lets the server apply the `account_exists_for_email` rule.
        request.requestedScopes = [.email]
        request.nonce = hashedNonce

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        defer { self.controller = nil }

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<ASAuthorizationAppleIDCredential, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

extension AppleSignIn: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        if let credential = authorization.credential as? ASAuthorizationAppleIDCredential {
            finish(.success(credential))
        } else {
            finish(.failure(APIError.local("Apple returned an unexpected credential type.")))
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if (error as? ASAuthorizationError)?.code == .canceled {
            finish(.failure(CancellationError()))
        } else if (error as? ASAuthorizationError)?.code == .unknown {
            // 1000: Apple's own step failed, most often because it couldn't
            // reach Apple (its sheet says "Could Not Connect"), or because no
            // Apple Account is signed in on the device.
            finish(.failure(APIError.local(
                "Couldn't reach Apple. Check your internet connection, and that you're signed in to your Apple Account in Settings, then try again. (Error 1000)")))
        } else {
            let code = (error as NSError).code
            finish(.failure(APIError.local("Sign in with Apple failed (\(code)): \(error.localizedDescription)")))
        }
    }
}

extension AppleSignIn: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first {
            return window
        }
        return ASPresentationAnchor()
    }
}
