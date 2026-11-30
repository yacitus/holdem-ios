import SwiftUI

/// Attestation state, and buttons to exercise each path by hand (spec §3.5).
struct AttestationView: View {
    @Environment(AppModel.self) private var model
    @State private var status: AttestationStatus?
    @State private var runner = RequestRunner()
    @State private var withoutTokenResult: String?
    @State private var confirmForceNewKey = false

    var body: some View {
        List {
            if let status {
                Section("State") {
                    ValueRow(label: "App Attest supported", value: status.isSupported ? "Yes" : "No")
                    ValueRow(label: "Mode", value: status.mode.rawValue)
                    ValueRow(label: "Key ID", value: status.key?.keyId ?? "none", copyable: status.key != nil)
                    ValueRow(label: "Key attested", value: attestedText(status.key))
                    if let count = status.key?.assertionCount {
                        ValueRow(label: "Assertions with this key", value: String(count))
                    }
                }
                Section("Attestation token") {
                    if let token = status.token {
                        let claims = token.claims
                        ValueRow(label: "Token", value: token.expiresAt > .now ? "Present" : "Present (expired)")
                        ValueRow(label: "Expires", value: token.expiresAt.localText)
                        ValueRow(label: "env", value: claims["env"]?.displayText ?? "—")
                        ValueRow(label: "plt", value: claims["plt"]?.displayText ?? "—")
                    } else {
                        ValueRow(label: "Token", value: "Absent")
                    }
                }
                Section("Last result") {
                    if let result = status.lastResult {
                        ValueRow(label: result.date.localText, value: result.summary)
                    } else {
                        Text("No POST /attest yet").foregroundStyle(.secondary)
                    }
                }
            }

            if let error = runner.error {
                Section { ErrorBanner(error: error) }
            }

            Section {
                ActionButton(title: "Get token now", isRunning: runner.isRunning) {
                    Task { await perform { _ = try await model.attestation.renew() } }
                }
                ActionButton(title: "Force new key", role: .destructive, isRunning: runner.isRunning) {
                    confirmForceNewKey = true
                }
                Button("Clear token") {
                    Task { await perform { await model.attestation.discardToken() } }
                }
                .disabled(runner.isRunning)
                ActionButton(title: "Send without token", isRunning: runner.isRunning) {
                    Task { await sendWithoutToken() }
                }
                if let withoutTokenResult {
                    Text(withoutTokenResult)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Send without token calls GET /me with no X-App-Attestation header. Staging should answer 401 attestation_required.")
            }
        }
        .navigationTitle("Attestation")
        .refreshable { await refreshStatus() }
        .task { await refreshStatus() }
        .confirmationDialog("Attest a new key?", isPresented: $confirmForceNewKey, titleVisibility: .visible) {
            Button("Force new key", role: .destructive) {
                Task { await perform { _ = try await model.attestation.forceNewKey() } }
            }
        } message: {
            Text("This discards the stored key. Apple limits how often a device can attest keys, so use it sparingly.")
        }
    }

    private func attestedText(_ key: AttestationKeyState?) -> String {
        guard let key, key.attested else { return "No" }
        return "Yes" + (key.attestedAt.map { ", \($0.localText)" } ?? "")
    }

    private func refreshStatus() async {
        status = await model.attestation.status()
    }

    private func perform(_ operation: @MainActor () async throws -> Void) async {
        withoutTokenResult = nil
        await runner.run(operation)
        await refreshStatus()
    }

    private func sendWithoutToken() async {
        withoutTokenResult = nil
        await runner.run {
            let result = try await model.client.sendMeWithoutAttestation()
            withoutTokenResult = "Unexpected: HTTP \(result.status). Staging should require attestation."
        }
        if let server = runner.error?.serverError {
            let expected = server.status == 401 && server.code == "attestation_required"
            withoutTokenResult = "\(server.status) \(server.code)" + (expected ? " ✓ as expected" : " (expected 401 attestation_required)")
            if expected { runner.error = nil }
        }
    }
}
