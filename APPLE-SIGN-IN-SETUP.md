# Before testing Sign in with Apple on a device

Do these steps before testing Sign in with Apple (Phase 3) against staging. The
app already has the Sign in with Apple entitlement in
`Config/Holdem.entitlements`.

## 1. Turn on Sign in with Apple for the app ID

In your Apple Developer account, open **Certificates, Identifiers & Profiles →
Identifiers**, select the app ID (`online.holdemclose.app`, or the bundle ID
you're using instead), and turn on the **Sign in with Apple** capability. Save.

## 2. Tell staging the app's client ID

Staging only accepts Apple identity tokens issued to the client IDs in
`APPLE_CLIENT_IDS`. Without this secret, sign-in returns
`503 service_unavailable`.

```sh
fly secrets set APPLE_CLIENT_IDS=online.holdemclose.app -a poker-server-staging
```

Use your own bundle ID if you changed it.

## 3. Let staging revoke Apple authorization

Sign-in works without these secrets. But when a user unlinks Apple or deletes
their account, staging can't revoke the app's Apple authorization, which Apple
requires.

1. In **Certificates, Identifiers & Profiles → Keys**, create a key with
   **Sign in with Apple** enabled, and pick the app ID from step 1 as its
   primary app ID. Download the `.p8` file. You can only download it once.
2. Set the secrets: your team ID, the key's ID, and the contents of the `.p8`
   file.

   ```sh
   fly secrets set \
     APPLE_TEAM_ID=TEAMID \
     APPLE_KEY_ID=KEYID \
     APPLE_PRIVATE_KEY="$(cat AuthKey_KEYID.p8)" \
     -a poker-server-staging
   ```

Don't commit the `.p8` file. See the server's README for more about these
secrets.
