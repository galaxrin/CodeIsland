import Foundation
import SQLite3

/// Credentials from MiMo Desktop's xiaomi-account cookie jar — the same
/// source MiMoBal reads. Values are plaintext in this Electron partition
/// (`encrypted_value` is empty), so no keychain / DPAPI step.
public struct MiMoQuotaCredentials: Equatable, Sendable {
    public let passToken: String
    public let userId: String
    public let cUserId: String?

    public init(passToken: String, userId: String, cUserId: String? = nil) {
        self.passToken = passToken
        self.userId = userId
        self.cUserId = cUserId
    }
}

public enum MiMoQuotaClientError: Error, Equatable {
    /// No passToken/userId in MiMo Desktop's cookie jar (not signed in).
    case noCredential
    /// Xiaomi login rejected the stored passToken (expired).
    case unauthorized
    case rateLimited
    case http(Int)
    case transport(String)
    case parse
}

public enum MiMoQuotaClient {
    /// Current platform host. `platform.xiaomimimo.com` 302s here now.
    public static let apiBase = URL(string: "https://mimo.mi.com/api/v1")!

    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"

    /// Where MiMo Desktop keeps the signed-in account partition cookies.
    public static func cookieDBPaths(home: String = NSHomeDirectory()) -> [String] {
        let root = home + "/Library/Application Support/Xiaomi MiMo/Partitions/xiaomi-account"
        return [root + "/Network/Cookies", root + "/Cookies"]
    }

    /// Read passToken / userId / cUserId from the first cookie DB that has them.
    public static func loadCredentials(
        paths: [String] = cookieDBPaths()
    ) -> MiMoQuotaCredentials? {
        for path in paths {
            if let cred = readCredentials(at: path) { return cred }
        }
        return nil
    }

    /// Copy the live DB aside first: Chrome may hold a write lock on it.
    static func readCredentials(at path: String) -> MiMoQuotaCredentials? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let tmp = NSTemporaryDirectory() + "codeisland-mimo-cookie-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let name = (path as NSString).lastPathComponent
        for suffix in ["", "-wal", "-shm"] {
            let src = path + suffix
            if FileManager.default.fileExists(atPath: src) {
                try? FileManager.default.copyItem(atPath: src, toPath: tmp + "/" + name + suffix)
            }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp + "/" + name, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close_v2(db) }
            return nil
        }
        defer { sqlite3_close_v2(db) }
        sqlite3_busy_timeout(db, 1000)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "select name, value from cookies", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        var map: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let namePtr = sqlite3_column_text(stmt, 0),
                  let valuePtr = sqlite3_column_text(stmt, 1) else { continue }
            map[String(cString: namePtr)] = String(cString: valuePtr)
        }
        guard let pass = map["passToken"], !pass.isEmpty,
              let user = map["userId"], !user.isEmpty else { return nil }
        let cUser = map["cUserId"].flatMap { $0.isEmpty ? nil : $0 }
        return MiMoQuotaCredentials(passToken: pass, userId: user, cUserId: cUser)
    }

    // MARK: - HTTP

    /// Ephemeral session: no shared cookie jar or URL cache. Every hop's
    /// Set-Cookie is merged by hand into `CookieJar`.
    public static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Refuses every redirect: the STS hop chain is followed by hand so
    /// cookies land in `CookieJar` instead of a hidden jar.
    final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
        static let shared = RedirectRefusal()
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }

    /// Hand-rolled cookie jar for the login hop chain.
    final class CookieJar: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]

        func seed(_ creds: MiMoQuotaCredentials) {
            lock.lock(); defer { lock.unlock() }
            values["passToken"] = creds.passToken
            values["userId"] = creds.userId
            if let c = creds.cUserId { values["cUserId"] = c }
        }

        func set(_ name: String, _ value: String) {
            lock.lock(); defer { lock.unlock() }
            values[name] = value
        }

        func header() -> String {
            lock.lock(); defer { lock.unlock() }
            return values.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        }

        func merge(response: HTTPURLResponse) {
            // URLSession folds repeated Set-Cookie into one comma-joined
            // header on some OS versions; walk every Set-Cookie value we can
            // see, then parse name=value pairs off each line.
            let lines = setCookieLines(from: response)
            lock.lock(); defer { lock.unlock() }
            for line in lines {
                for piece in Self.splitSetCookie(line) {
                    let pair = piece.split(separator: ";").first.map(String.init) ?? ""
                    guard let eq = pair.firstIndex(of: "=") else { continue }
                    let name = pair[..<eq].trimmingCharacters(in: .whitespaces)
                    let value = pair[pair.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    // Empty Set-Cookie clears a jar entry; skip so account cookies survive.
                    guard !name.isEmpty, !value.isEmpty else { continue }
                    values[name] = value
                }
            }
        }

        private func setCookieLines(from response: HTTPURLResponse) -> [String] {
            var lines: [String] = []
            for (key, raw) in response.allHeaderFields {
                guard let name = key as? String, name.lowercased() == "set-cookie" else { continue }
                if let s = raw as? String { lines.append(s) }
                else if let arr = raw as? [String] { lines.append(contentsOf: arr) }
            }
            return lines
        }

        /// Split a possibly comma-joined Set-Cookie header on cookie boundaries.
        /// `Expires=Wed, 21 Oct 2026 …` contains a comma and must not split.
        static func splitSetCookie(_ line: String) -> [String] {
            var parts: [String] = []
            var current = ""
            for piece in line.split(separator: ",", omittingEmptySubsequences: false) {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                if current.isEmpty {
                    current = String(piece)
                } else if trimmed.first?.isLetter == true,
                          trimmed.contains("="),
                          !trimmed.lowercased().hasPrefix("expires") {
                    parts.append(current)
                    current = String(piece)
                } else {
                    current += "," + piece
                }
            }
            if !current.isEmpty { parts.append(current) }
            return parts
        }
    }

    /// One hop: send GET, merge Set-Cookie, return status + body + Location.
    struct Hop {
        let status: Int
        let data: Data
        let location: URL?
    }

    static func request(url: URL, cookies: String?) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookies, !cookies.isEmpty {
            req.setValue(cookies, forHTTPHeaderField: "Cookie")
        }
        return req
    }

    static func hop(
        _ url: URL,
        jar: CookieJar,
        session: URLSession = MiMoQuotaClient.session
    ) async throws -> Hop {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(
                for: request(url: url, cookies: jar.header()),
                delegate: RedirectRefusal.shared
            )
        } catch {
            throw MiMoQuotaClientError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw MiMoQuotaClientError.parse }
        jar.merge(response: http)
        let location = http.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0, relativeTo: url) }
        return Hop(status: http.statusCode, data: data, location: location)
    }

    // MARK: - Login + fetch

    /// One fetch of balance + tokenPlan/usage + tokenPlan/detail.
    /// `credential` is re-read every call so a re-login in MiMo Desktop is
    /// picked up without any state here.
    public static func fetch(
        credential: @escaping @Sendable () -> MiMoQuotaCredentials? = { MiMoQuotaClient.loadCredentials() },
        session: URLSession = MiMoQuotaClient.session,
        now: Date = Date()
    ) async throws -> MiMoQuotaSnapshot {
        let loaded: MiMoQuotaCredentials? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: credential()) }
        }
        guard let cred = loaded else { throw MiMoQuotaClientError.noCredential }
        return try await fetch(using: cred, session: session, now: now)
    }

    public static func fetch(
        using cred: MiMoQuotaCredentials,
        session: URLSession = MiMoQuotaClient.session,
        now: Date = Date()
    ) async throws -> MiMoQuotaSnapshot {
        let jar = CookieJar()
        jar.seed(cred)
        try await login(jar: jar, session: session)

        // Sequential: the jar is shared and each GET may refresh cookies.
        let b = try await get("balance", jar: jar, session: session)
        let u = try await get("tokenPlan/usage", jar: jar, session: session)
        let d = try await get("tokenPlan/detail", jar: jar, session: session)
        do {
            return try MiMoQuotaSnapshot.parse(balance: b, usage: u, detail: d, fetchedAt: now)
        } catch {
            throw MiMoQuotaClientError.parse
        }
    }

    /// Xiaomi serviceLogin → STS → platform cookies. Mirrors MiMoBal's
    /// `Session.login_with_creds`: the signed `loginUrl` comes from the 401
    /// body — never rebuilt by hand.
    static func login(jar: CookieJar, session: URLSession) async throws {
        let probe = try await hop(apiBase.appendingPathComponent("balance"), jar: jar, session: session)
        // Already authed (rare) — done.
        if (200..<300).contains(probe.status),
           let obj = try? JSONSerialization.jsonObject(with: probe.data) as? [String: Any],
           (obj["code"] as? Int) == 0 {
            return
        }
        let loginURL = try loginURL(from: probe.data)
        try await serviceLogin(loginURL: loginURL, jar: jar, session: session)
    }

    static func loginURL(from body: Data) throws -> URL {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let s = obj["loginUrl"] as? String, !s.isEmpty,
              let url = URL(string: s) else {
            throw MiMoQuotaClientError.unauthorized
        }
        return url
    }

    static func serviceLogin(loginURL: URL, jar: CookieJar, session: URLSession) async throws {
        var url = loginURL
        if !url.absoluteString.contains("_json") {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            var items = comps.queryItems ?? []
            items.append(URLQueryItem(name: "_json", value: "true"))
            comps.queryItems = items
            if let built = comps.url { url = built }
        }
        let response = try await hop(url, jar: jar, session: session)
        guard (200..<300).contains(response.status) else { throw MiMoQuotaClientError.unauthorized }
        // Body is `&&&START&&&{json}`.
        let text = String(data: response.data, encoding: .utf8) ?? ""
        let tail = text.components(separatedBy: "&&&START&&&").last ?? text
        guard let payload = try? JSONSerialization.jsonObject(with: Data(tail.utf8)) as? [String: Any],
              let code = payload["code"] as? Int, code == 0,
              let location = (payload["location"] as? String).flatMap({ URL(string: $0) })
        else {
            // 70016 / 验证失败 → expired passToken.
            throw MiMoQuotaClientError.unauthorized
        }
        if let token = payload["passToken"] as? String, !token.isEmpty {
            jar.set("passToken", token)
        }
        // Follow location (STS → balance) up to 5 hops for cookies.
        var next: URL? = location
        for _ in 0..<5 {
            guard let u = next else { break }
            let hop = try await hop(u, jar: jar, session: session)
            next = (300..<400).contains(hop.status) ? hop.location : nil
        }
    }

    /// GET an API path and return the full JSON envelope body.
    static func get(
        _ path: String,
        jar: CookieJar,
        session: URLSession
    ) async throws -> Data {
        let url = apiBase.appendingPathComponent(path)
        let response = try await hop(url, jar: jar, session: session)
        switch response.status {
        case 200..<300:
            if let obj = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
               let code = obj["code"] as? Int, code != 0 {
                // Envelope code 401 is a rejected session.
                throw MiMoQuotaClientError.unauthorized
            }
            return response.data
        case 401, 403:
            throw MiMoQuotaClientError.unauthorized
        case 429:
            throw MiMoQuotaClientError.rateLimited
        default:
            throw MiMoQuotaClientError.http(response.status)
        }
    }
}
