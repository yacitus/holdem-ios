import SwiftUI
import UIKit

/// Request log and App Attest fixture capture (spec §8).
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var captureAttestation = false
    @State private var captureAssertion = false

    var body: some View {
        List {
            #if DEBUG
            fixtureSection
            #endif

            Section {
                if model.requestLog.entries.isEmpty {
                    Text("No requests yet").foregroundStyle(.secondary)
                }
                ForEach(model.requestLog.entries) { entry in
                    NavigationLink {
                        ScrollView {
                            Text(entry.fullText)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .navigationTitle(entry.path)
                    } label: {
                        RequestLogRow(entry: entry)
                    }
                }
            } header: {
                HStack {
                    Text("Request log (last \(RequestLog.capacity))")
                    Spacer()
                    Button("Copy all") { UIPasteboard.general.string = model.requestLog.allText }
                        .disabled(model.requestLog.entries.isEmpty)
                }
            } footer: {
                Text("Passwords, tokens, attestations, and assertions are shown as •••.")
            }
        }
        .navigationTitle("Diagnostics")
        .task {
            let status = await model.attestation.status()
            captureAttestation = status.captureNextAttestation
            captureAssertion = status.captureNextAssertion
        }
    }

    #if DEBUG
    private var fixtureSection: some View {
        Section {
            Toggle("Capture next attestation", isOn: $captureAttestation)
                .onChange(of: captureAttestation) { _, enabled in
                    Task { await model.attestation.setCapture(.attestation, enabled: enabled) }
                }
            Toggle("Capture next assertion", isOn: $captureAssertion)
                .onChange(of: captureAssertion) { _, enabled in
                    Task { await model.attestation.setCapture(.assertion, enabled: enabled) }
                }
            if let error = model.fixtures.lastError {
                FieldError(message: error)
            }
            ForEach(model.fixtures.files, id: \.self) { url in
                ShareLink(item: url) {
                    Label(url.lastPathComponent, systemImage: "doc.text")
                        .font(.footnote)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { model.fixtures.delete(url) }
                }
            }
        } header: {
            Text("App Attest fixtures")
        } footer: {
            Text("Arm a capture, then use Get token now (or Force new key for an attestation) on the Attestation tab. Share the JSON files with a developer for the server's tests.")
        }
        .onChange(of: model.fixtures.files) {
            // A capture fires once; reflect that in the toggles.
            Task {
                let status = await model.attestation.status()
                captureAttestation = status.captureNextAttestation
                captureAssertion = status.captureNextAssertion
            }
        }
    }
    #endif
}

private struct RequestLogRow: View {
    let entry: RequestLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(entry.method) \(entry.path)")
                .font(.system(.subheadline, design: .monospaced))
            HStack {
                Text(entry.status.map { "\($0)" } ?? "no response")
                    .foregroundStyle(entry.status.map { (200..<300).contains($0) } == true ? .green : .red)
                if let code = entry.code { Text(code) }
                Spacer()
                Text("\(entry.durationMs) ms")
            }
            .font(.caption)
            if let requestId = entry.requestId {
                Text(requestId).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
