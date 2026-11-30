# Manual Test Plan

Manual tests for the Holdem test app, against staging. They cover the
acceptance tests in `ios-test-app-spec.md` §10 (A1–A7 and U1–U10), plus extra
checks (X1–X10) for behavior the spec requires that those tests don't cover.

When A1 and U1–U10 pass, the iOS exit criteria for Phase 1 and Phase 2 are met.

---

## Contents

1. [Setup](#setup)
2. [Phase 2: attestation (A1–A7)](#phase-2-attestation)
3. [Phase 1: accounts and authentication (U1–U10)](#phase-1-accounts-and-authentication)
4. [Extra checks (X1–X10)](#extra-checks)
5. [Results](#results)

---

## Setup

Do these once before testing.

### What you need

- A physical iPhone on iOS 17 or later, with **Developer Mode** on
  (**Settings → Privacy & Security → Developer Mode**).
- A Mac with Xcode 27, signed in to your Apple Developer team
  (**Xcode → Settings → Accounts**).
- For U7: a second device, or the Simulator set up as in A6.
- For U9: an email address that staging can send to. Until the sending domain
  is verified, that's the Resend account owner's address.
- Access to the poker-server-staging Fly app, to set secrets.

### Steps

1. Open `Holdem.xcodeproj`, select the **Holdem** target, open **Signing &
   Capabilities**, and pick your team.
2. Check that staging knows the app ID:
   ```sh
   fly secrets list -a poker-server-staging
   ```
   If `IOS_APP_IDS` isn't listed, set it (team ID `4BHREPLAZR`, or yours if it's
   different):
   ```sh
   fly secrets set IOS_APP_IDS=4BHREPLAZR.online.holdemclose.app -a poker-server-staging
   ```
3. Connect the iPhone, choose it as the run destination, and press **Run** (⌘R).
4. In the app, open **Settings** and check:
   - **API base URL** is `https://api-staging.holdemclose.online/v1`.
   - **App version** is `ios/1.0.0`.
   - **App ID** is `4BHREPLAZR.online.holdemclose.app`.
   - **App Attest environment** is `development`.

### General notes

- **Every error banner has a Copy details button.** If a test fails, tap it
  and paste the result (HTTP status, `code`, `message`, `details`, and
  `requestId`) into the results table or a bug report.
- **To see what was sent**, open **Settings → Diagnostics**. The request log
  shows each request's method, path, status, error code, request ID, and
  duration. Tap a row for its headers and body.
- **Fresh install** means: delete the app from the iPhone (touch and hold the
  icon, then **Remove App → Delete App**), then run it again from Xcode.
  - Deleting the app doesn't always delete its Keychain items. If you need a
    clean slate after reinstalling, also use **Settings → Clear all stored
    state**.
- **Apple limits how often a device can attest new keys.** A1, A4, and A5 each
  attest a key, so don't repeat them more than you need to.
- **Use a new email and username for each registration**, for example
  `you+u1-20261201@example.com` and `tester_u1_1201`. Usernames must be 3–20
  letters, numbers, and underscores; letters can be from any one script, and
  Chinese, Japanese, and Korean characters count as 2.

---

## Phase 2: attestation

### A1. A development build gets a token from staging

**Proves:** the Phase 2 exit criterion. A development build gets an
attestation token from staging, which means Apple's real certificate chain
and nonce check pass.

**Preconditions:** a fresh install on a physical iPhone.

**Steps:**

1. Open the **Attestation** tab.
2. Check the **State** section:
   - **App Attest supported:** Yes
   - **Mode:** App Attest
   - **Key ID:** none
   - **Key attested:** No
3. Tap **Get token now**. Wait for the progress indicator to finish.

**Expected:**

- No error banner.
- **Key ID** shows a base64 string. Write down its first 8 characters:
  ________
- **Key attested:** Yes, with the current time.
- **Assertions with this key:** 0
- **Attestation token:**
  - **Token:** Present
  - **Expires:** about an hour from now
  - **env:** `development`
  - **plt:** `ios`
- **Last result:** Success.

**If it fails:**

| Banner or last result | Likely cause |
|---|---|
| `503 attestation_unavailable`, reason `ios_not_configured` | `IOS_APP_IDS` isn't set on staging (Setup step 2). |
| `401 attestation_invalid`, reason `app_id_mismatch` | `IOS_APP_IDS` doesn't match the **App ID** shown in Settings. |
| "This device can't be verified." | App Attest isn't supported, for example in the Simulator. |

---

### A2. Renewal with an assertion keeps the same key

**Proves:** assertions and counters work with a real Secure Enclave.

**Preconditions:** A1 passed.

**Steps:**

1. On the **Attestation** tab, tap **Clear token**.
2. Check that **Token** shows Absent.
3. Tap **Get token now**.

**Expected:**

- **Token:** Present, with a new **Expires** time.
- **Key ID:** the same as in A1.
- **Assertions with this key:** 1. It goes up by 1 each time you repeat this
  test.
- **Last result:** Success.
- In **Settings → Diagnostics**, the newest `POST /attest` has status 200, and
  its body shows `"assertion":"•••"` (not `"attestation"`).

---

### A3. Staging requires attestation

**Proves:** staging enforces attestation.

**Steps:**

1. On the **Attestation** tab, tap **Send without token**.

**Expected:**

- The text under the button reads `401 attestation_required ✓ as expected`.
- In **Diagnostics**, the newest `GET /me` has status 401 and code
  `attestation_required`, and its headers have no `X-App-Attestation`.

---

### A4. Capture real fixtures

**Proves:** the app provides real attestation and assertion fixtures for the
server's tests.

**Preconditions:** a Debug build. This test attests a new key.

**Steps:**

1. Open **Settings → Diagnostics**.
2. Turn on **Capture next attestation** and **Capture next assertion**.
3. Open the **Attestation** tab and tap **Force new key**, then confirm with
   **Force new key**. This attests a new key, which captures the attestation.
4. Tap **Clear token**, then **Get token now**. This renews with an assertion,
   which captures the assertion.
5. Go back to **Settings → Diagnostics**.

**Expected:**

- Both toggles have turned themselves off.
- The **App Attest fixtures** section lists two files: `attestation-….json`
  and `assertion-….json`.

**Then send the files to a developer:**

1. Tap each file and share it with AirDrop, Mail, or Save to Files.
2. Open each file and check:
   - `kind` is `attestation` or `assertion`.
   - `environment` is `development`.
   - `appId` is `4BHREPLAZR.online.holdemclose.app`.
   - `challenge` and `keyId` are present.
   - The attestation file has an `attestation` field. The assertion file has
     an `assertion` field and `"previousCounter": 0`.
   - `serverResult` is `{"status": 200, "code": null}`.

---

### A5. A new key can replace a lost one

**Proves:** new keys can replace lost ones.

**Steps:**

1. On the **Attestation** tab, write down the first 8 characters of **Key ID**:
   ________
2. Tap **Force new key**, then confirm with **Force new key**.

**Expected:**

- **Key ID** is different from step 1.
- **Key attested:** Yes, with the current time.
- **Assertions with this key:** 0.
- **Token:** Present, with **env** `development`.
- **Last result:** Success.

---

### A6. The Simulator gets a token with the debug key

**Proves:** the debug-key path works for development.

**Preconditions:**

- An iOS Simulator runtime is installed (**Xcode → Settings → Components**).
- `Config/Secrets.xcconfig` exists and contains:
  ```
  ATTESTATION_DEBUG_KEY = <staging's debug key>
  ```
  Get the key from whoever manages staging's secrets.

**Steps:**

1. In Xcode, choose **Product → Clean Build Folder** (⇧⌘K), so the new setting
   is picked up.
2. Choose an iPhone Simulator as the run destination and press **Run**.
3. Open **Settings** and check that **Debug key** shows Set.
4. Open the **Attestation** tab and check:
   - **App Attest supported:** No
   - **Mode:** Debug key
5. Tap **Get token now**.

**Expected:**

- **Token:** Present, with **env** `debug`.
- **Key ID:** none. The debug path doesn't use a key.
- **Last result:** Success.

**If it fails:** `401 attestation_invalid` with reason `unknown_debug_key`
means the key in `Secrets.xcconfig` is wrong.

---

### A7. (Optional) A TestFlight build gets a production token

**Proves:** production-environment attestations work.

**Preconditions:** an app record for the bundle ID in App Store Connect.

**Steps:**

1. In Xcode, choose **Any iOS Device (arm64)** as the run destination.
2. Choose **Product → Archive**.
3. In the Organizer, choose **Distribute App → TestFlight & App Store**, and
   upload the build.
4. When the build is ready in TestFlight, install it on the iPhone with the
   TestFlight app.
5. Open **Settings** and check that **App Attest environment** shows
   `production`. There's no **Debug key** row in this build.
6. Open the **Attestation** tab and tap **Get token now**.

**Expected:**

- **Token:** Present, with **env** `production`.
- **Last result:** Success.

---

## Phase 1: accounts and authentication

Run these on the physical iPhone after A1, so there's an attested key. Start
signed out, with the **Account** tab showing **Log in**.

### U1. Register

**Proves:** registration.

**Steps:**

1. On the **Account** tab, tap **Create an account**.
2. Enter a new email, a password of at least 10 characters, and a new
   username. Write them down:
   - Email: ________
   - Password: ________
   - Username: ________
3. Check that the hints under **Password** and **Username** turn green.
4. Tap **Create account**.

**Expected:**

- The profile appears, titled with the username.
- **Username** matches. **User ID** starts with `usr_`. **Created** is the
  current time.
- **Stats** shows zeros.
- The **From login** section shows `wallet`, `activeGame`, and
  `activeQueueEntry` as the server returned them (for now, zeros or `null`).

---

### U2. Email and username are unique, ignoring case

**Proves:** uniqueness is case-insensitive.

**Preconditions:** U1 passed.

**Steps:**

1. On the profile, tap **Log out**.
2. Tap **Create an account**.
3. Enter U1's email in different case (for example, `You+U1@Example.com`), a
   valid password, and a new username. Tap **Create account**.
4. Check the result (first expected item below).
5. Change the email to a new one. Change the username to U1's username in
   different case (for example, `TESTER_U1_1201`). Tap **Create account**.

**Expected:**

- After step 3: a red `email_taken` message under **Email**, and no new
  account.
- After step 5: a red `username_taken` message under **Username**, and no new
  account.

---

### U3. Validation errors

**Proves:** validation errors are returned for every field at once.

**Steps:**

1. On **Create an account**, enter:
   - Email: `not-an-email`
   - Password: `abcde` (5 characters)
   - Username: `ab` (2 characters)
2. Tap **Create account**. The client-side hints don't block the request.

**Expected:**

- One `422 validation_failed` response, with a red message under each of
  **Email**, **Password**, and **Username**.
- The error banner's **Copy details** text includes `details.fields` with all
  three fields.

---

### U4. Log out, then log in

**Proves:** login.

**Steps:**

1. Log in as the U1 user, or register a new one, so the profile is showing.
2. Tap **Log out**.
3. Check that the **Log in** screen appears.
4. Enter the U1 email and password, and tap **Log in**.

**Expected:**

- The profile appears with the U1 username.
- In **Diagnostics**, `POST /auth/logout` has status 204 and
  `POST /auth/login` has status 200. Both bodies show the password as `•••`.

---

### U5. Change the username

**Proves:** `PATCH /me` works.

**Steps:**

1. On the profile, enter a new username under **Change username**, such as
   `tester_u5_1201`, and tap **Save**.
2. Check the result (first expected item below).
3. Pull down on the profile to refresh it.

**Expected:**

- After step 1: "Username changed." appears, and **Username** and the title
  show the new name.
- After step 3: the new name is still shown.
- In **Diagnostics**, `PATCH /me` has status 200, and its headers include an
  `Idempotency-Key`.

**Also try:** save a username another account already uses. You should see
`username_taken` under the field.

---

### U6. The access token refreshes automatically

**Proves:** automatic refresh works with a real expired access token.

**Steps:**

1. Log in, and stay on the profile.
2. Write down the time: ________
3. Wait more than 15 minutes. The app can stay in the foreground or go to the
   background.
4. Pull down on the profile to refresh it.

**Expected:**

- The profile loads without asking you to log in.
- In **Diagnostics**, `POST /auth/refresh` (status 200) comes just before
  `GET /me` (status 200).

---

### U7. Log out everywhere reaches other devices

**Proves:** revoking a session reaches other devices immediately.

**Preconditions:** a second device, or the Simulator with the debug key (A6).

**Steps:**

1. Log in as the same user on device A (the iPhone) and device B.
2. On device A, tap **Log out everywhere**.
3. On device B, pull down on the profile to refresh it.

**Expected:**

- Device A shows the **Log in** screen.
- Device B shows the **Log in** screen with "Your session has ended. Log in
  again."
- In device B's **Diagnostics**, `GET /me` has status 401, with code
  `unauthenticated` (or `refresh_token_invalid` from `POST /auth/refresh`, if
  the access token had expired).

---

### U8. Lockout after 10 failed logins

**Proves:** account lockout works.

**Preconditions:** a test account you don't need for the next 15 minutes. Run
U9 last, or afterward, because a password reset also clears the lockout.

**Steps:**

1. Sign out.
2. Enter the account's email and a wrong password. Tap **Log in**.
3. Each time, check that the banner reads "The email or password is wrong."
4. Repeat steps 2 and 3 until you've tried 10 times.
5. Enter the right password and tap **Log in**.

**Expected:**

- Tries 1–9: "The email or password is wrong." (`401 invalid_credentials`).
- From the 10th or 11th try: "Too many failed logins. Try again at
  *time*.", with a time about 15 minutes from now in local time
  (`423 account_locked`).
- Step 5, with the right password: the same lockout message.
- After the time shown, the right password logs in.

**Note:** if the banner reads "Too many requests" (`429 too_many_attempts`),
the IP address limit was hit before the account lockout. Write down the
**Copy details** text and try again later.

---

### U9. Password reset, end to end

**Proves:** password reset works end to end, including the email and the
`pokerserver://` link.

**Preconditions:**

- An account whose email staging can send to (see Setup).
- That account is signed in on a second device or the Simulator, to check that
  it gets signed out.
- The iPhone can open that email, in Mail or another email app.

**Steps:**

1. On the iPhone, sign out.
2. On **Log in**, tap **Forgot password?**.
3. Under **1. Request a reset link**, enter the email and tap **Send reset
   email**.
4. Check that the app shows "If an account exists for that email, we've sent a
   link."
5. On the iPhone, open the email from `noreply@mail.holdemclose.online` and tap
   the link.
6. Check that the app opens to a **Reset password** sheet, with **Paste token**
   already filled in.
7. Enter a new password of at least 10 characters, and tap **Set password**.
8. Check that the app shows "Password changed. Log in with your new password."
9. Tap **Close**.
10. Log in with the new password.
11. On the other device, pull down on the profile to refresh it.

**Expected:**

- Steps 4, 6, and 8 show what's described there.
- Step 10: the profile appears.
- Step 11: the other device shows the login screen with "Your session has
  ended. Log in again."

**If the link doesn't open the app:** copy the `token` value from the link,
open **Forgot password?**, paste it into **Paste token**, and continue from
step 7. Record that the link didn't open the app.

---

### U10. Look up a player

**Proves:** `GET /users/{id}` returns public profiles only.

**Preconditions:** two accounts, A and B.

**Steps:**

1. Log in as account B. On the profile, tap **User ID** to copy it, and write
   it down: ________
2. Log out, and log in as account A.
3. Under **Look up a player**, paste B's user ID and tap **Look up**.
4. Check the result (first expected item below).
5. Replace the ID with `usr_doesnotexist` and tap **Look up**.

**Expected:**

- After step 3: rows for B's `id`, `username`, `avatarUrl`, and `stats`.
  There's **no `email`** row and no chip balance.
- After step 5: "Player not found".

---

## Extra checks

These cover behavior the spec requires that A1–A7 and U1–U10 don't exercise.

### X1. The session persists across launches

1. Log in.
2. In the app switcher, swipe the app away. Then open it again.
3. **Expected:** "Checking your session…" appears briefly, then the profile,
   without asking you to log in.

### X2. Network failures

1. Log in, then turn on **Airplane Mode**.
2. Pull down on the profile to refresh it.
3. **Expected:** "Can't reach the server. Check your connection."
4. Turn off Airplane Mode and refresh again.
5. **Expected:** the profile loads, and you're still signed in.

### X3. The request log never shows secrets

1. Log in, then do a few things: refresh the profile, tap **Get token now**,
   change the username.
2. Open **Settings → Diagnostics** and tap **Copy all**. Paste the text into
   Notes.
3. **Expected:** passwords, `Authorization`, `X-App-Attestation`, refresh
   tokens, attestations, and assertions all appear as `•••`. There's no
   `eyJ…` or `rt_…` text anywhere.

### X4. Copy details

1. Log in with a wrong password.
2. In the error banner, tap **Copy details**, and paste the text into Notes.
3. **Expected:** the text has `HTTP 401`, `code: invalid_credentials`, a
   `message`, `details`, and a `requestId` starting with `req_`.

### X5. Clear all stored state

1. Log in, and make sure the **Attestation** tab shows a key and a token.
2. Open **Settings**, tap **Clear all stored state**, and confirm.
3. **Expected:**
   - The **Account** tab shows **Log in**.
   - The **Attestation** tab shows **Key ID** none and **Token** Absent.
4. Log in again.
5. **Expected:** login works. The app attests a new key first, so **Key ID**
   is different.

### X6. Changing the base URL

1. Open **Settings**, and change **API base URL** to
   `https://example.invalid/v1`. Tap **Apply**, then confirm with **Clear state
   and change**.
2. **Expected:** you're signed out, and the attestation key and token are
   cleared.
3. Tap **Get token now** on the **Attestation** tab.
4. **Expected:** "Can't reach the server. Check your connection."
5. In **Settings**, tap **Reset to default** and confirm.
6. **Expected:** **API base URL** is back to
   `https://api-staging.holdemclose.online/v1`, and **Get token now** works.

**Optional:** in the Simulator, with a local server running, set the URL to
`http://localhost:4000/v1` and run A6 against it.

### X7. A used reset link is rejected

1. After U9, open the same reset email link again, or paste the same token.
2. Enter a valid new password and tap **Set password**.
3. **Expected:** "This link is invalid or has expired. Ask for a new one."

### X8. Password rules for reset

1. Open **Forgot password?**, paste a valid, unused token, and enter `short`
   as **New password**.
2. Tap **Set password**.
3. **Expected:** a red message under **New password**
   (`422 validation_failed`).
4. Enter a valid password and tap **Set password** again. Record whether the
   same token still works. The API spec doesn't say whether a rejected
   password uses up the token.

### X9. Log out still signs out when it fails

1. Log in, then turn on **Airplane Mode**.
2. Tap **Log out**.
3. **Expected:** the **Log in** screen appears anyway, so the app is never half
   signed in.
4. Turn off Airplane Mode.

### X10. Release builds can't contain the debug key

Run this on the Mac, from the project folder:

```sh
xcodebuild build -scheme Holdem -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO \
  ATTESTATION_DEBUG_KEY=test
```

**Expected:** the build fails with "error: ATTESTATION_DEBUG_KEY must be empty
in the Release configuration." Without the last line, the build succeeds.

---

## Results

Build: before commit
Device and iOS version: ________ 
Tester: __DS__
Date: 2026-11-29

| # | Result (pass / fail / skipped) | Notes, request IDs |
|---|---|---|
| A1 | ✅ | |
| A2 | ✅ | |
| A3 | ✅ | |
| A4 | ✅ | |
| A5 | ✅ | |
| A6 | | |
| A7 | | |
| U1 | ✅ | |
| U2 | ✅ | |
| U3 | ✅ | |
| U4 | ✅ | |
| U5 | ✅ | |
| U6 | ✅ | |
| U7 | | |
| U8 | | |
| U9 | | |
| U10 | | |
| X1 | | |
| X2 | | |
| X3 | | |
| X4 | | |
| X5 | | |
| X6 | | |
| X7 | | |
| X8 | | |
| X9 | | |
| X10 | | |
