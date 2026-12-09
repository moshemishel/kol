import Foundation

/// Why a request to OpenAI failed. No user text here: Notices words it. `detail` is for the log only, and never holds
/// the key (OpenAI's 401 message quotes part of it, so it is replaced).
struct APIError: Error {
    enum Kind: Equatable {
        case offline, timedOut, network        // passing: sending again may work
        case server                            // OpenAI's own 5xx: passing too
        case badKey, forbidden, noModelAccess, noCredit, rateLimited, tooLarge, rejected, unexpected
        case http(Int)
    }

    let kind: Kind
    let detail: String

    /// A passing problem (network, timeout, OpenAI's 5xx): one more try may work, and the recording is kept for a resend.
    var retry: Bool { [.offline, .timedOut, .network, .server].contains(kind) }

    /// Turns a URLSession answer into JSON or an error.
    static func check(_ data: Data?, _ resp: URLResponse?, _ err: Error?) -> Result<[String: Any], APIError> {
        if let e = err as? URLError {
            let d = "URLError \(e.code.rawValue)"
            switch e.code {
            case .timedOut: return .failure(APIError(kind: .timedOut, detail: d))
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .dataNotAllowed:
                return .failure(APIError(kind: .offline, detail: d))
            default: return .failure(APIError(kind: .network, detail: d))
            }
        }
        if let err { return .failure(APIError(kind: .network, detail: "\((err as NSError).domain) \((err as NSError).code)")) }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if status == 200 {
            if let json { return .success(json) }
            return .failure(APIError(kind: .unexpected, detail: "HTTP 200 without JSON"))
        }
        let body = json?["error"] as? [String: Any]
        let code = body?["code"] as? String
        // its code, and the start of its message only: a long one can name the organisation or quote a parameter
        var msg = String((body?["message"] as? String ?? data.map { String(decoding: $0.prefix(120), as: UTF8.self) } ?? "no body").prefix(120))
        if status == 401 { msg = "invalid API key" }   // OpenAI's text quotes part of the key: keep it out of the log
        let label = code ?? body?["type"] as? String
        return .failure(APIError(kind: kind(status, code: code), detail: "HTTP \(status)\(label.map { " \($0)" } ?? ""): \(msg)"))
    }

    private static func kind(_ status: Int, code: String?) -> Kind {
        switch status {
        case 401: .badKey
        case 403: .forbidden
        case 404: .noModelAccess
        case 413: .tooLarge
        case 429: code == "insufficient_quota" ? .noCredit : .rateLimited
        case 400: .rejected
        case 500...: .server
        case 0: .unexpected
        default: .http(status)
        }
    }
}
