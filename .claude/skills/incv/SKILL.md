---
name: incv
description: Increment the app's build number and set its version string, in Holdem.xcodeproj. Takes the new version as an argument (e.g. /incv 0.2), or asks for it.
argument-hint: "[version, e.g. 0.2]"
disable-model-invocation: true
---

# Increment the build number and set the version

Bump the Hold 'em app's build number by 1 and set its version string. Both are
target build settings in `Holdem.xcodeproj/project.xcproj`:

- `CURRENT_PROJECT_VERSION`: the build number (`CFBundleVersion`), a whole number.
- `MARKETING_VERSION`: the version string (`CFBundleShortVersionString`), e.g. `0.1`.

Version requested: `$ARGUMENTS` (empty means ask for one).

## Steps

1. **Read the current values** from `Holdem.xcodeproj/project.xcproj` (it's
   JSON-like text):

   ```
   grep -n '"CURRENT_PROJECT_VERSION"\|"MARKETING_VERSION"' Holdem.xcodeproj/project.xcproj
   ```

   Each must appear exactly once. If either is missing or appears more than
   once (for example after a new target or configuration was added), stop and
   tell the user instead of guessing which one to change.

2. **Work out the new version string.**
   - If a version was given above, use it.
   - Otherwise, ask with AskUserQuestion. Show the current version in the
     question and offer these options: the next minor version (`0.1` → `0.2`),
     the next patch version (`0.1` → `0.1.1`), and keeping the current version
     (only the build number changes). The user can type any other version.
   - The version must be one to three whole numbers separated by periods, such
     as `1`, `0.2`, or `1.4.2`, with no leading zeros except a lone `0`
     (Apple's rule for `CFBundleShortVersionString`). If it isn't, say why and
     ask again.
   - If it's lower than the current version, warn the user and ask them to
     confirm before going on: App Store Connect only accepts a lower version
     for a version train it has already seen.

3. **Work out the new build number:** the current `CURRENT_PROJECT_VERSION`
   plus 1. If the current value isn't a whole number, stop and ask the user
   what it should be.

4. **Edit the two lines** in `Holdem.xcodeproj/project.xcproj` with the Edit
   tool, changing only the quoted values, e.g.
   `"CURRENT_PROJECT_VERSION": "1",` → `"CURRENT_PROJECT_VERSION": "2",`.
   Don't change anything else in the file.

5. **Check the result** by building and reading the built Info.plist:

   ```
   xcodebuild -project Holdem.xcodeproj -scheme Holdem -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/holdem-dd build CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
   /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" -c "Print CFBundleVersion" /tmp/holdem-dd/Build/Products/Debug-iphonesimulator/Holdem.app/Info.plist
   ```

   The two printed values must be the new version and build number. If the
   build fails or the values don't match, report it with the output.

6. **Report** the old and new version and build number. Mention that the app
   sends the version to the server as `X-Client-Version: ios/<version>`,
   padded to three parts (`0.2` → `ios/0.2.0`), and that the server rejects
   versions below its minimum (`MIN_CLIENT_VERSION_IOS`) with `426`.

Don't stage or commit the change.
