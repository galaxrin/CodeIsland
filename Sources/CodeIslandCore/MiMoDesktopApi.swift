import Foundation

/// Xiaomi MiMo Desktop's L1 HTTP API (loopback, `desktop-api.json`).
/// Only a few routes are public — `health`, `sessions`, and the per-session
/// `status`/`permissions` readers. Approval *replies* live behind the app's
/// own MessagePort and are not HTTP-callable from outside the process.
public enum MiMoDesktopApiError: Error, Equatable {
    case noCredential
    case http(Int)
    case transport(String)
    case parse
}

public struct MiMoDesktopCredentials: Equatable, Sendable {
    public let port: Int
    public let token: String
    public let pid: Int32

    public init(port: Int, token: String, pid: Int32) {
        self.port = port
        self.token = token
        self.pid = pid
    }

    /// `~/Library/Application Support/Xiaomi MiMo/desktop-api.json`
    public static func load(home: String = NSHomeDirectory()) -> MiMoDesktopCredentials? {
        let path = home + "/Library/Application Support/Xiaomi MiMo/desktop-api.json"
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = obj["port"] as? Int,
              let token = obj["token"] as? String, !token.isEmpty
        else { return nil }
        let pid = (obj["pid"] as? Int).map(Int32.init) ?? 0
        return MiMoDesktopCredentials(port: port, token: token, pid: pid)
    }
}

/// One session's pending interactions from `GET /v1/sessions/{id}/status`.
/// The payload dictionaries are opaque JSON — counts are what the island
/// reads; the raw arrays stay for future UI.
public struct MiMoDesktopSessionStatus: @unchecked Sendable {
    public let sessionId: String
    public let turnStatus: String
    public let pendingPermissionCount: Int
    public let pendingQuestionCount: Int
    public let pendingPermissions: [[String: Any]]
    public let pendingQuestions: [[String: Any]]

    public init(
        sessionId: String,
        turnStatus: String,
        pendingPermissionCount: Int = 0,
        pendingQuestionCount: Int = 0,
        pendingPermissions: [[String: Any]] = [],
        pendingQuestions: [[String: Any]] = []
    ) {
        self.sessionId = sessionId
        self.turnStatus = turnStatus
        self.pendingPermissionCount = pendingPermissionCount
        self.pendingQuestionCount = pendingQuestionCount
        self.pendingPermissions = pendingPermissions
        self.pendingQuestions = pendingQuestions
    }

    public var hasPending: Bool { pendingPermissionCount > 0 || pendingQuestionCount > 0 }
}

public enum MiMoDesktopApi {
    public static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    static func request(_ url: URL, token: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    /// `GET /v1/sessions/{id}/status` — the pending-approval/question feed.
    public static func sessionStatus(
        sessionId: String,
        credentials: MiMoDesktopCredentials? = nil,
        session: URLSession = MiMoDesktopApi.session
    ) async throws -> MiMoDesktopSessionStatus {
        guard let cred = credentials ?? MiMoDesktopCredentials.load() else {
            throw MiMoDesktopApiError.noCredential
        }
        // The desktop session id in the store is `ses_…`; the API wants the
        // same bare id (no `mimo-` card prefix).
        let storeId = sessionId.hasPrefix("mimo-") ? String(sessionId.dropFirst(5)) : sessionId
        let url = URL(string: "http://127.0.0.1:\(cred.port)/v1/sessions/\(storeId)/status")!
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request(url, token: cred.token))
        } catch {
            throw MiMoDesktopApiError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MiMoDesktopApiError.parse }
        guard (200..<300).contains(http.statusCode) else {
            throw MiMoDesktopApiError.http(http.statusCode)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiMoDesktopApiError.parse
        }
        return MiMoDesktopSessionStatus(
            sessionId: (obj["session_id"] as? String) ?? storeId,
            turnStatus: (obj["turn_status"] as? String) ?? "unknown",
            pendingPermissionCount: (obj["permission_pending_count"] as? Int)
                ?? (obj["pending_permissions"] as? [[String: Any]])?.count
                ?? 0,
            pendingQuestionCount: (obj["approval_pending_count"] as? Int)
                ?? (obj["pending_questions"] as? [[String: Any]])?.count
                ?? 0,
            pendingPermissions: (obj["pending_permissions"] as? [[String: Any]]) ?? [],
            pendingQuestions: (obj["pending_questions"] as? [[String: Any]]) ?? []
        )
    }

    /// Answer a pending approval over the desktop L1 API.
    /// `POST /v1/sessions/{id}/permissions/{approvalId}/reply`
    /// Body: `{"choice":"allow-once"|"reject","idempotency_key":"…"}`.
    /// 409 `approval-not-pending` means it was already answered elsewhere.
    public static func replyPermission(
        sessionId: String,
        approvalId: String,
        allow: Bool,
        credentials: MiMoDesktopCredentials? = nil,
        session: URLSession = MiMoDesktopApi.session
    ) async throws {
        guard let cred = credentials ?? MiMoDesktopCredentials.load() else {
            throw MiMoDesktopApiError.noCredential
        }
        let storeId = sessionId.hasPrefix("mimo-") ? String(sessionId.dropFirst(5)) : sessionId
        let url = URL(string: "http://127.0.0.1:\(cred.port)/v1/sessions/\(storeId)/permissions/\(approvalId)/reply")!
        var req = request(url, token: cred.token)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "choice": allow ? "allow-once" : "reject",
            "idempotency_key": UUID().uuidString,
        ])
        let (_, response): (Data, URLResponse)
        do {
            (_, response) = try await session.data(for: req)
        } catch {
            throw MiMoDesktopApiError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MiMoDesktopApiError.parse }
        switch http.statusCode {
        case 200..<300: return
        case 409: throw MiMoDesktopApiError.http(409)  // already answered
        case 401, 403: throw MiMoDesktopApiError.http(http.statusCode)
        default: throw MiMoDesktopApiError.http(http.statusCode)
        }
    }

    /// `GET /v1/sessions` — every conversation the desktop holds.
    public static func sessions(
        credentials: MiMoDesktopCredentials? = nil,
        session: URLSession = MiMoDesktopApi.session
    ) async throws -> [[String: Any]] {
        guard let cred = credentials ?? MiMoDesktopCredentials.load() else {
            throw MiMoDesktopApiError.noCredential
        }
        let url = URL(string: "http://127.0.0.1:\(cred.port)/v1/sessions")!
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request(url, token: cred.token))
        } catch {
            throw MiMoDesktopApiError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw MiMoDesktopApiError.http(code)
        }
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw MiMoDesktopApiError.parse
        }
        return list
    }
}
