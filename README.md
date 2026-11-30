# Holdem test app

A minimal iOS app for testing the poker service's accounts and authentication
(Phase 1) and app attestation (Phase 2) on real devices, against staging. It's
built from `ios-test-app-spec.md` in the poker-server repository; section
references like "API §4.1" point to `poker-api.md` there.

## Setup

1. Open `Holdem.xcodeproj` in Xcode 27 and pick your team under
   **Signing & Capabilities**. The bundle ID is `online.holdemclose.app`; change
   it if that ID isn't available to your team.
   The App Attest entitlement is already in `Config/Holdem.entitlements`: Debug
   builds use `development` and Release/TestFlight builds use `production`.
2. Tell staging about the app ID (spec §9):
   ```sh
   fly secrets set IOS_APP_IDS=TEAMID.online.holdemclose.app -a poker-server-staging
   ```
   Until then, real attestations get `503 attestation_unavailable` with reason
   `ios_not_configured`.
3. For Sign in with Apple (Phase 3), the entitlement is also in
   `Config/Holdem.entitlements`; make sure the app ID has the **Sign in with
   Apple** capability in your developer account. Staging must list the bundle
   ID as an Apple client ID; otherwise `/auth/apple` answers
   `503 service_unavailable`:
   ```sh
   fly secrets set APPLE_CLIENT_IDS=online.holdemclose.app -a poker-server-staging
   ```
   Revoking Apple authorization on unlink or account deletion also needs
   `APPLE_TEAM_ID`, `APPLE_KEY_ID`, and `APPLE_PRIVATE_KEY` (see the server's
   README).
4. For the Simulator, where App Attest isn't supported, copy
   `Config/Secrets.xcconfig.example` to `Config/Secrets.xcconfig` (git-ignored)
   and fill in staging's debug key. Only Debug builds read it, and the
   **Check Attestation Debug Key** build phase fails any other build that has
   `ATTESTATION_DEBUG_KEY` set.

## Layout

| Folder | Contents |
|---|---|
| `Config/` | `.xcconfig` files, the Info.plist additions (`API_BASE_URL`, `pokerserver` URL scheme), and entitlements |
| `Holdem/API/` | `APIClient` (an actor: request flow, token refresh, retries), `HTTPTransport`, models, and errors |
| `Holdem/Attestation/` | `AttestationManager` (an actor: App Attest and debug-key flows, fixture capture) |
| `Holdem/Storage/` | Keychain storage |
| `Holdem/Diagnostics/` | Request log and App Attest fixture files |
| `Holdem/Views/` | SwiftUI screens |

`API/`, `Attestation/`, and `Storage/` don't depend on the UI, so they can be
reused in the real app.
