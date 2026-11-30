import Foundation
import Observation

/// Saves captured App Attest fixtures as JSON files that can be shared (spec §8.2).
@Observable
final class FixtureStore {
    private(set) var files: [URL] = []
    private(set) var lastError: String?

    private let directory: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("AppAttestFixtures", isDirectory: true)
    }()

    init() {
        reload()
    }

    func save(_ fixture: AttestationFixture) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONCoding.makeEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(fixture)
            let stamp = JSONCoding.formatDate(fixture.capturedAt)
                .replacingOccurrences(of: ":", with: "-")
                .replacingOccurrences(of: ".", with: "-")
            let url = directory.appendingPathComponent("\(fixture.kind.rawValue)-\(stamp).json")
            try data.write(to: url, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't save the capture: \(error.localizedDescription)"
        }
        reload()
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        files = urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
