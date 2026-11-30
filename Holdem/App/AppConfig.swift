import Foundation

/// Build-time settings, read from Info.plist (which gets them from the
/// .xcconfig files in Config/), plus the runtime base URL override (spec §2).
nonisolated enum AppConfig {
    private static let baseURLOverrideKey = "apiBaseURLOverride"

    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.hasPrefix("$(") else { return nil }
        return value
    }

    /// `API_BASE_URL` from the build configuration.
    static let defaultBaseURL: URL = {
        if let string = infoString("API_BASE_URL"), let url = URL(string: string) { return url }
        return URL(string: "https://api-staging.holdemclose.online/v1")!
    }()

    /// The base URL in use: the Settings override if there is one, otherwise the default.
    static var baseURL: URL {
        if let string = UserDefaults.standard.string(forKey: baseURLOverrideKey),
           let url = URL(string: string) {
            return url
        }
        return defaultBaseURL
    }

    static var hasBaseURLOverride: Bool {
        UserDefaults.standard.string(forKey: baseURLOverrideKey) != nil
    }

    static func setBaseURLOverride(_ url: URL?) {
        if let url, url != defaultBaseURL {
            UserDefaults.standard.set(url.absoluteString, forKey: baseURLOverrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: baseURLOverrideKey)
        }
    }

    /// `CFBundleShortVersionString`, padded to `major.minor.patch`.
    static let appVersion: String = {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
        var parts = raw.split(separator: ".").map(String.init)
        while parts.count < 3 { parts.append("0") }
        return parts.prefix(3).joined(separator: ".")
    }()

    /// Sent as `X-Client-Version` on every request (spec §4).
    static let clientVersion = "ios/\(appVersion)"

    /// Staging's debug attestation key. Only ever present in Debug builds, and
    /// only used when App Attest isn't supported (the Simulator), spec §2 and §5.2.
    static let debugKey: String? = {
        #if DEBUG
        return infoString("ATTESTATION_DEBUG_KEY")
        #else
        return nil
        #endif
    }()

    /// The App Attest environment from the entitlements: `development` or `production`.
    static let appAttestEnvironment: String = infoString("APP_ATTEST_ENVIRONMENT") ?? "unknown"

    static let bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "unknown"

    /// `TEAMID.bundleID`, as the server's `IOS_APP_IDS` expects (spec §9).
    static let appId: String = {
        let prefix = infoString("AppIdentifierPrefix") ?? "TEAMID."
        return prefix + bundleIdentifier
    }()

    /// Keychain service name for everything the app stores.
    static var keychainService: String { bundleIdentifier }
}
