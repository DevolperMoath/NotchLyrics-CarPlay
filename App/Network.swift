import Foundation

enum ServiceError: LocalizedError {
    case notConfigured(String)
    case authorization(String)
    case forbidden
    case rateLimited(service: String, until: Date, quota: Bool)
    case unavailable(String)
    case invalidResponse
    case http(service: String, status: Int)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message), .authorization(let message), .unavailable(let message): message
        case .forbidden: "Spotify denied access. Check Premium, Development Mode and authorized users."
        case .rateLimited(let name, let until, _):
            "\(name) is rate limited. Retry after \(until.formatted(date: .omitted, time: .standard))."
        case .invalidResponse: "The server returned an invalid response."
        case .http(let service, let status): "\(service) returned HTTP \(status)."
        case .cancelled: "Request cancelled."
        }
    }
}

enum HTTP {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 25
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    static func response(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw ServiceError.invalidResponse }
        return http
    }

    static func retryDate(_ response: HTTPURLResponse, fallback: Double = 60,
                          jitter: Bool = false) -> Date {
        let header = response.value(forHTTPHeaderField: "Retry-After")
        var delay = fallback
        if let header, let number = Double(header), number.isFinite {
            delay = max(1, number)
        } else if let header {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: header) { delay = max(1, date.timeIntervalSinceNow) }
        }
        let extra = jitter ? Double.random(in: 0...min(5, delay * 0.2)) : 0
        return Date().addingTimeInterval(delay + extra)
    }

    static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return Data(values.sorted { $0.key < $1.key }.map {
            "\(encode($0.key))=\(encode($0.value))"
        }.joined(separator: "&").utf8)
    }

    static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                .cannotConnectToHost, .timedOut, .dnsLookupFailed].contains(code)
    }
}

// Persist server cooldowns so force-quitting the app does not bypass Retry-After.
@MainActor
struct RetryGate {
    let key: String

    var until: Date {
        let value = UserDefaults.standard.double(forKey: "retry." + key)
        return Date(timeIntervalSince1970: value)
    }

    func block(until date: Date) {
        UserDefaults.standard.set(max(date.timeIntervalSince1970, until.timeIntervalSince1970),
                                  forKey: "retry." + key)
    }
}
