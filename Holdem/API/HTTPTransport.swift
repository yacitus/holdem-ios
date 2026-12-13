import Foundation

nonisolated enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

/// One API request, before headers that depend on stored state are added.
nonisolated struct Endpoint: Sendable {
    enum Auth: Sendable {
        case none
        case required
    }

    enum Attestation: Sendable {
        /// Send `X-App-Attestation` (every endpoint except the two below).
        case required
        /// `GET /attest/challenge` and `POST /attest` don't take a token.
        case exempt
        /// Deliberately leave the header out, to test the server (spec §3.5).
        case omitted
    }

    var method: HTTPMethod
    var path: String
    var body: Data?
    var contentType = "application/json"
    var auth: Auth = .none
    var attestation: Attestation = .required
    var idempotencyKey: String?

    init(_ method: HTTPMethod, _ path: String, auth: Auth = .none,
         attestation: Attestation = .required, idempotencyKey: String? = nil) {
        self.method = method
        self.path = path
        self.auth = auth
        self.attestation = attestation
        self.idempotencyKey = idempotencyKey
    }

    init<Body: Encodable>(_ method: HTTPMethod, _ path: String, body: Body, auth: Auth = .none,
                          attestation: Attestation = .required, idempotencyKey: String? = nil) throws {
        self.init(method, path, auth: auth, attestation: attestation, idempotencyKey: idempotencyKey)
        self.body = try JSONCoding.makeEncoder().encode(body)
    }

    /// A request whose body is raw bytes, such as an avatar image.
    init(_ method: HTTPMethod, _ path: String, rawBody: Data, contentType: String, auth: Auth = .none,
         idempotencyKey: String? = nil) {
        self.init(method, path, auth: auth, idempotencyKey: idempotencyKey)
        self.body = rawBody
        self.contentType = contentType
    }
}

nonisolated struct HTTPResult: Sendable {
    let status: Int
    let data: Data
    let requestId: String?

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try JSONCoding.makeDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.invalidResponse(status: status, description: String(describing: error))
        }
    }
}

/// Sends a single request and turns the response into an `HTTPResult` or an
/// `APIError`. No retries happen here; see `APIClient` for those.
nonisolated struct HTTPTransport: Sendable {
    typealias Logger = @Sendable (RequestLogEntry) async -> Void

    private let session: URLSession
    private let baseURL: @Sendable () -> URL
    private let log: Logger

    init(baseURL: @escaping @Sendable () -> URL = { AppConfig.baseURL }, log: @escaping Logger) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        self.baseURL = baseURL
        self.log = log
    }

    func send(_ endpoint: Endpoint, attestationToken: String?, accessToken: String?) async throws -> HTTPResult {
        let base = baseURL().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + endpoint.path) else {
            throw APIError.local("Invalid URL: \(base)\(endpoint.path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.setValue(AppConfig.clientVersion, forHTTPHeaderField: "X-Client-Version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = endpoint.body {
            request.httpBody = body
            request.setValue(endpoint.contentType, forHTTPHeaderField: "Content-Type")
        }
        if let attestationToken {
            request.setValue(attestationToken, forHTTPHeaderField: "X-App-Attestation")
        }
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let key = endpoint.idempotencyKey {
            request.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        }

        var entry = RequestLogEntry(
            method: endpoint.method.rawValue,
            path: endpoint.path,
            requestHeaders: Redaction.headers(request.allHTTPHeaderFields ?? [:]),
            requestBody: endpoint.body.map(Redaction.body)
        )
        let started = ContinuousClock.now
        func finish() async {
            let elapsed = ContinuousClock.now - started
            entry.durationMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            await log(entry)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            entry.failure = (error as? URLError)?.localizedDescription ?? String(describing: error)
            await finish()
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError.network(entry.failure ?? "")
        }
        guard let http = response as? HTTPURLResponse else {
            entry.failure = "Not an HTTP response"
            await finish()
            throw APIError.invalidResponse(status: 0, description: "Not an HTTP response")
        }

        let headerRequestId = http.value(forHTTPHeaderField: "X-Request-Id")
        entry.status = http.statusCode
        entry.requestId = headerRequestId

        guard (200..<300).contains(http.statusCode) else {
            let error = Self.serverError(status: http.statusCode, data: data,
                                         retryAfter: Self.retryAfter(http.value(forHTTPHeaderField: "Retry-After")),
                                         headerRequestId: headerRequestId)
            entry.code = error.code
            entry.requestId = error.requestId
            entry.errorMessage = error.message
            await finish()
            throw APIError.server(error)
        }
        await finish()
        return HTTPResult(status: http.statusCode, data: data, requestId: headerRequestId)
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String
            let message: String?
            let details: JSONValue?
            let requestId: String?
        }
        let error: Body
    }

    private static func serverError(status: Int, data: Data, retryAfter: TimeInterval?, headerRequestId: String?) -> ServerError {
        if let envelope = try? JSONCoding.makeDecoder().decode(ErrorEnvelope.self, from: data) {
            return ServerError(status: status, code: envelope.error.code,
                               message: envelope.error.message ?? HTTPURLResponse.localizedString(forStatusCode: status),
                               details: envelope.error.details,
                               requestId: envelope.error.requestId ?? headerRequestId,
                               retryAfter: retryAfter)
        }
        // Not the standard error shape, for example from a proxy in front of the server.
        let text = String(data: data.prefix(500), encoding: .utf8) ?? ""
        return ServerError(status: status, code: "http_\(status)",
                           message: text.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: status) : text,
                           details: nil, requestId: headerRequestId, retryAfter: retryAfter)
    }

    /// `Retry-After` as seconds or an HTTP date.
    static func retryAfter(_ value: String?) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = TimeInterval(value) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSinceNow) }
    }
}

/// Keeps secrets out of the request log (spec §8.1).
nonisolated enum Redaction {
    static let mask = "•••"

    private static let secretHeaders: Set<String> = ["authorization", "x-app-attestation"]
    private static let secretFields: Set<String> = [
        "password", "newPassword", "token", "accessToken", "refreshToken",
        "attestationToken", "attestation", "assertion", "debugKey",
        "identityToken", "authorizationCode",
    ]

    static func headers(_ headers: [String: String]) -> [String: String] {
        var result = headers
        for key in headers.keys where secretHeaders.contains(key.lowercased()) {
            result[key] = mask
        }
        return result
    }

    static func body(_ data: Data) -> String {
        guard case .object(var object)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return "(\(data.count) bytes)"
        }
        for key in object.keys where secretFields.contains(key) {
            object[key] = .string(mask)
        }
        return JSONValue.object(object).jsonText
    }
}
