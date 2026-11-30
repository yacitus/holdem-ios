import Foundation
import Observation

/// One request in the diagnostics log. Secrets are already masked (spec §8.1).
nonisolated struct RequestLogEntry: Identifiable, Sendable {
    let id = UUID()
    let date = Date()
    let method: String
    let path: String
    let requestHeaders: [String: String]
    let requestBody: String?
    var status: Int?
    var code: String?
    var errorMessage: String?
    var requestId: String?
    var durationMs: Int = 0
    /// Set when there was no response.
    var failure: String?

    var summary: String {
        let outcome = status.map(String.init) ?? "no response"
        return "\(method) \(path) → \(outcome)" + (code.map { " \($0)" } ?? "")
    }

    var fullText: String {
        var lines = [
            "\(JSONCoding.formatDate(date)) \(summary)",
            "  duration: \(durationMs) ms",
            "  requestId: \(requestId ?? "none")",
        ]
        if let errorMessage { lines.append("  message: \(errorMessage)") }
        if let failure { lines.append("  failure: \(failure)") }
        let headers = requestHeaders.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        lines.append("  headers: \(headers)")
        if let requestBody { lines.append("  body: \(requestBody)") }
        return lines.joined(separator: "\n")
    }
}

/// The last 100 requests, kept in memory only.
@Observable
final class RequestLog {
    static let capacity = 100
    private(set) var entries: [RequestLogEntry] = []

    func append(_ entry: RequestLogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity { entries.removeLast(entries.count - Self.capacity) }
    }

    func clear() { entries.removeAll() }

    var allText: String {
        entries.map(\.fullText).joined(separator: "\n\n")
    }
}
