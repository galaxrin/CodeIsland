import XCTest
import SQLite3
@testable import CodeIsland

final class SessionTitleStoreTests: XCTestCase {
    func testCodexThreadNameLookupReturnsLatestMatchingTitle() throws {
        let lines = [
            #"{"id":"019d6330-beed-7a13-b61e-cacf03d3cefe","thread_name":"Old title","updated_at":"2026-04-06T14:20:00Z"}"#,
            #"{"id":"019d6330-beed-7a13-b61e-cacf03d3cefe","thread_name":"充分探索项目找到通用问题","updated_at":"2026-04-06T14:28:21Z"}"#
        ].joined(separator: "\n")

        let title = try SessionTitleStore.codexThreadName(
            sessionId: "019d6330-beed-7a13-b61e-cacf03d3cefe",
            indexContents: lines
        )

        XCTAssertEqual(title, "充分探索项目找到通用问题")
    }

    func testCodexThreadNameLookupIgnoresBlankTitlesAndBadLines() throws {
        let lines = [
            #"{"id":"019d6331-3593-7b53-9513-c1dd25d708b0","thread_name":"","updated_at":"2026-04-06T14:28:38Z"}"#,
            "not-json"
        ].joined(separator: "\n")

        let title = try SessionTitleStore.codexThreadName(
            sessionId: "019d6331-3593-7b53-9513-c1dd25d708b0",
            indexContents: lines
        )

        XCTAssertNil(title)
    }

    // MARK: - MiMo Code / OpenCode store titles

    private var dbPath: String!

    override func setUpWithError() throws {
        dbPath = NSTemporaryDirectory() + "codeisland-title-\(UUID().uuidString).db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE session (id TEXT PRIMARY KEY, title TEXT NOT NULL);
            INSERT INTO session VALUES ('ses_a', 'Fork CodeIsland 适配 mimo desktop');
            INSERT INTO session VALUES ('ses_blank', '   ');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: dbPath)
    }

    func testMimoStoreTitleStripsTheCardKeyPrefix() {
        XCTAssertEqual(
            SessionTitleStore.sessionStoreTitle(
                sessionId: "mimo-ses_a", provider: "mimo", dbPath: dbPath
            ),
            "Fork CodeIsland 适配 mimo desktop"
        )
        // The plugin also passes the bare store id.
        XCTAssertEqual(
            SessionTitleStore.sessionStoreTitle(
                sessionId: "ses_a", provider: "mimo", dbPath: dbPath
            ),
            "Fork CodeIsland 适配 mimo desktop"
        )
    }

    func testMimoStoreTitleIgnoresBlankAndMissingRows() {
        XCTAssertNil(SessionTitleStore.sessionStoreTitle(sessionId: "mimo-ses_blank", provider: "mimo", dbPath: dbPath))
        XCTAssertNil(SessionTitleStore.sessionStoreTitle(sessionId: "mimo-ses_missing", provider: "mimo", dbPath: dbPath))
        XCTAssertNil(SessionTitleStore.sessionStoreTitle(sessionId: "mimo-", provider: "mimo", dbPath: dbPath))
    }

    func testSupportsMimoAndOpencode() {
        XCTAssertTrue(SessionTitleStore.supports(provider: "mimo"))
        XCTAssertTrue(SessionTitleStore.supports(provider: "opencode"))
        XCTAssertFalse(SessionTitleStore.supports(provider: "gemini"))
    }
}
