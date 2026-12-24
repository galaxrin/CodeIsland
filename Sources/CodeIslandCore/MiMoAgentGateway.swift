import Foundation

/// agent-gateway loopback HTTP (`agent-gateway.json`) — the desktop's
/// busy-marker feed for MiMo sessions. Same credential style as
/// `MiMoDesktopApi`, different file and route: `POST /v1/contacts`.
public enum MiMoAgentGatewayError: Error, Equatable {
    case noCredential
    case http(Int)
    case transport(String)
    case parse
}

public struct MiMoAgentGatewayCredentials: Equatable, Sendable {
    public let api: Int
    public let port: Int
    public let token: String
    public let pid: Int32

    public init(api: Int, port: Int, token: String, pid: Int32) {
        self.api = api
        self.port = port
        self.token = token
        self.pid = pid
    }

    /// `~/Library/Application Support/Xiaomi MiMo/agent-gateway.json`
    /// Regenerated per app start — always re-read, never cache.
    public static func load(home: String = NSHomeDirectory()) -> MiMoAgentGatewayCredentials? {
        let path = home + "/Library/Application Support/Xiaomi MiMo/agent-gateway.json"
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = obj["port"] as? Int,
              let token = obj["token"] as? String, !token.isEmpty
        else { return nil }
        let api = (obj["api"] as? Int) ?? 1
        let pid = (obj["pid"] as? Int).map(Int32.init) ?? 0
        return MiMoAgentGatewayCredentials(api: api, port: port, token: token, pid: pid)
    }
}

/// One contact row from `POST /v1/contacts`.
/// `id` is the bare store session id (`ses_…`); cards use `mimo-ses_…`.
public struct MiMoAgentGatewayContact: Equatable, Sendable {
    public let id: String
    public let title: String
    public let busy: Bool
    public let updatedAt: Int64

    public init(id: String, title: String, busy: Bool, updatedAt: Int64) {
        self.id = id
        self.title = title
        self.busy = busy
        self.updatedAt = updatedAt
    }
}

public enum MiMoAgentGateway {
    public static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    static func postRequest(_ url: URL, token: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = Data("{}".utf8)
        return req
    }

    /// `POST /v1/contacts` — every conversation the gateway tracks, with
    /// the busy marker the store feed alone cannot see.
    public static func contacts(
        credentials: MiMoAgentGatewayCredentials? = nil,
        session: URLSession = MiMoAgentGateway.session
    ) async throws -> [MiMoAgentGatewayContact] {
        guard let cred = credentials ?? MiMoAgentGatewayCredentials.load() else {
            throw MiMoAgentGatewayError.noCredential
        }
        let url = URL(string: "http://127.0.0.1:\(cred.port)/v1/contacts")!
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: postRequest(url, token: cred.token))
        } catch {
            throw MiMoAgentGatewayError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MiMoAgentGatewayError.parse }
        guard (200..<300).contains(http.statusCode) else {
            throw MiMoAgentGatewayError.http(http.statusCode)
        }
        return try parseContacts(data)
    }

    /// Response body → contacts. Exposed for fixture tests.
    public static func parseContacts(_ data: Data) throws -> [MiMoAgentGatewayContact] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["ok"] as? Bool) == true,
              let roles = obj["roles"] as? [[String: Any]]
        else { throw MiMoAgentGatewayError.parse }
        var out: [MiMoAgentGatewayContact] = []
        out.reserveCapacity(roles.count)
        for row in roles {
            guard let id = row["id"] as? String, !id.isEmpty else { continue }
            let title = (row["title"] as? String) ?? ""
            let busy = (row["busy"] as? Bool) ?? false
            let updatedAt = (row["updatedAt"] as? Int64)
                ?? (row["updatedAt"] as? Int).map(Int64.init)
                ?? 0
            out.append(MiMoAgentGatewayContact(id: id, title: title, busy: busy, updatedAt: updatedAt))
        }
        return out
    }

    /// Card id (`mimo-ses_…`) for a gateway contact id (`ses_…`).
    public static func cardId(forStoreId storeId: String) -> String {
        storeId.hasPrefix("mimo-") ? storeId : "mimo-" + storeId
    }

    /// Store ids (no `mimo-` prefix) currently marked busy.
    public static func busyStoreIds(from contacts: [MiMoAgentGatewayContact]) -> Set<String> {
        Set(contacts.lazy.filter(\.busy).map(\.id))
    }
}
