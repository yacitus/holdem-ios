# Hold 'em

The iOS app for the poker service, currently for testing against staging.
Section references like "API §4.1" point to `poker-api.md` in the
poker-server repository.

Every screen except the game table is drawn over a blurred casino background
(`Holdem/Assets.xcassets/CasinoBackground.imageset`). It's a slightly blurred
copy of an imagined casino scene (`art/CasinoScene.jpg`, not built into the
app). One script draws both:

```sh
swift scripts/draw-background.swift art/CasinoScene.jpg \
  Holdem/Assets.xcassets/CasinoBackground.imageset/CasinoBackground.jpg
```

The game table sits in a poker room with the same carpet, drawn the same way
(`art/PokerRoomScene.jpg`, blurred into `PokerRoomBackground.imageset`). The
same script also draws the felt and wood textures for the table
(`FeltTexture.imageset`, `WoodTexture.imageset`):

```sh
swift scripts/draw-poker-room.swift art/PokerRoomScene.jpg Holdem/Assets.xcassets
```

- **Signed out:** log in, create an account, or reset a password. Sign in
  with Apple (API §4.4) logs in, or creates an account after asking for a
  username if the Apple ID isn't linked to one yet.
- **Home:** the ☰ button opens the account screen (avatar, username,
  sign-in methods, logging out, deleting the account). Under sign-in
  methods, the user can link Apple to an account, add an email and
  password to an Apple account, or unlink either (API §5.6). Below the ☰
  button are the username and the chips, as stacks that grow with the
  balance; changes are animated. **Test game** (in every build, TestFlight
  included) starts a game against four bots (`test-games-guide.md` in
  poker-server), played at the table over the WebSocket (API §10). Testers
  can also play each other: one opens a lobby, others join it from the
  list, and the game starts when five have joined or the host starts it,
  with bots in any empty seats (API §8.8, test games guide §9).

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
3. For Sign in with Apple, the entitlement is also in
   `Config/Holdem.entitlements`. The app ID needs the **Sign in with Apple**
   capability in your developer account (Xcode's automatic signing usually
   turns it on). Then set up the server:
   - Staging must list the bundle ID as an Apple client ID. Otherwise
     `/auth/apple` answers `503 service_unavailable`:
     ```sh
     fly secrets set APPLE_CLIENT_IDS=online.holdemclose.app -a poker-server-staging
     ```
   - To revoke a user's Apple authorization when they unlink Apple or delete
     their account, which Apple requires, the server also needs a key. In
     your developer account, under **Certificates, Identifiers & Profiles →
     Keys**, create a key with Sign in with Apple enabled and the app ID as
     its primary app ID, and download its `.p8` file (Apple only lets you
     download it once). Then set the team ID, the key's ID, and the file's
     contents:
     ```sh
     fly secrets set APPLE_TEAM_ID=TEAMID APPLE_KEY_ID=KEYID \
       APPLE_PRIVATE_KEY="$(cat AuthKey_KEYID.p8)" -a poker-server-staging
     ```
     Without the key, sign-in still works, but nothing can be revoked. Don't
     commit the `.p8` file. The server's README has more about these
     secrets.
4. For the Simulator, where App Attest isn't supported, copy
   `Config/Secrets.xcconfig.example` to `Config/Secrets.xcconfig` (git-ignored)
   and fill in staging's debug key. Only Debug builds read it, and the
   **Check Attestation Debug Key** build phase fails any other build that has
   `ATTESTATION_DEBUG_KEY` set.
5. To start test games, the account must be on staging's `TEST_GAME_USERS`
   list. If it isn't, starting a game (**Test game** on the home screen, then
   **Start game against 4 bots**) shows the user ID to send to whoever runs
   staging.

## Layout

| Folder | Contents |
|---|---|
| `Config/` | `.xcconfig` files, the Info.plist additions (`API_BASE_URL`, `pokerserver` URL scheme), and entitlements |
| `Holdem/API/` | `APIClient` (an actor: request flow, token refresh, retries), `HTTPTransport`, models, and errors |
| `Holdem/Auth/` | `AppleSignIn` (runs Apple's sign-in sheet with the server's nonce) |
| `Holdem/Attestation/` | `AttestationManager` (an actor: App Attest and debug-key flows, fixture capture) |
| `Holdem/Game/` | `GameSession` (the WebSocket: resync, reconnects, actions), `TableState` (the table, updated by events), `LobbySession` (a test game lobby, kept up to date over the WebSocket), and message types |
| `Holdem/Previews/` | Sample screens for checking layouts without the server (Debug builds only; see below) |
| `Holdem/Storage/` | Keychain storage |
| `Holdem/Diagnostics/` | Request log and App Attest fixture files |
| `Holdem/Views/` | SwiftUI screens |

`API/`, `Attestation/`, `Game/`, and `Storage/` don't depend on the UI, so they can be
reused in the real app.

## Sample tables

`Holdem/Previews/TablePreviews.swift` builds sample tables by applying
server events, for checking the table's layout without a live game. It's
compiled only in Debug builds.

- In Xcode, open the file to see the scenarios in the canvas.
- In the Simulator, launch a Debug build with `-tablePreview <scenario>`.
  Add `-button <seat>` to move the dealer button (the user is seat 2):
  ```sh
  xcrun simctl launch booted online.holdemclose.app -tablePreview showdown -button 2
  ```

| Scenario | What it shows |
|---|---|
| `preflop` | Bets out, a bot's fold that timed out, and the user to act (the action bar shows). The default. |
| `flop` | The flop, with a bot to act. |
| `river` | All five cards out, with bets on them and a bot to act. |
| `showdown` | The full board, revealed cards, and the result. |
| `out` | The user knocked out, and the next hand dealt without them. |
| `headsup` | Two players left: the button also posts the small blind, so its seat has both markers. |
| `bigbets` | A four-digit bet at every seat, the widest a bet can be. |
| `folded` | The user has folded, and the hand goes on without them. |
| `fold` | The flop, then the bots fold one by one after it opens, showing their cards thrown in. |

`Holdem/Previews/AvatarCropPreview.swift` does the same for the avatar crop
screen, with a generated test photo: launch with `-cropPreview`, or open the
file in Xcode. `-homePreview` shows the home screen with a sample user, then
a gain and a loss of chips (`Holdem/Previews/HomePreview.swift`).
