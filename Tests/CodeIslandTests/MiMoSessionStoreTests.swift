import XCTest
import SQLite3
import CodeIslandCore
@testable import CodeIsland

/// MiMo Code keeps OpenCode's SQLite layout (`session` / `message` / `part`)
/// in `~/.local/share/mimocode/mimocode.db`. Discovery reads it like
/// OpenCode's, except that subagent sessions — which MiMo spawns in the same
/// directory — are never taken for the CLI's own session. Temp DB only.
final class MiMoSessionStoreTests: XCTestCase {
    private var dbPath: String!

    override func setUpWithError() throws {
        dbPath = NSTemporaryDirectory() + "codeisland-mimo-\(UUID().uuidString).db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL,
                                  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                  time_archived INTEGER);
            CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL,
                                  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                  data TEXT NOT NULL);
            CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT NOT NULL, session_id TEXT NOT NULL,
                               time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                               data TEXT NOT NULL);
            INSERT INTO session VALUES ('ses_root', NULL, '/Users/u/proj', 1000, 2000, NULL);
            INSERT INTO session VALUES ('ses_child', 'ses_root', '/Users/u/proj', 1500, 3000, NULL);
            INSERT INTO session VALUES ('ses_other', NULL, '/Users/u/proj', 1200, 1900, NULL);
            INSERT INTO message VALUES ('msg_root', 'ses_root', 1000, 2000,
                                        '{"role":"assistant","modelID":"mimo-v2-pro"}');
            INSERT INTO message VALUES ('msg_child', 'ses_child', 1500, 3000,
                                        '{"role":"assistant","modelID":"mimo-v2-flash"}');
            INSERT INTO message VALUES ('msg_other', 'ses_other', 1200, 1900,
                                        '{"role":"assistant","model":{"modelID":"mimo-v2-omni"}}');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: dbPath)
    }

    private func recent(rootSessionsOnly: Bool) -> String? {
        SQLiteReader.withSQLiteDatabase(at: dbPath) { db in
            OpenCodeDiscovery.findRecentOpenCodeSession(
                in: db, cwd: "/Users/u/proj", after: nil, rootSessionsOnly: rootSessionsOnly
            )?.sessionId
        }
    }

    func testMimoDiscoverySkipsTheBusierSubagentSession() {
        XCTAssertEqual(recent(rootSessionsOnly: true), "ses_root")
    }

    func testOpenCodeLookupIsUnchanged() {
        XCTAssertEqual(recent(rootSessionsOnly: false), "ses_child")
    }

    /// A card keyed `mimo-<id>` reads that row's model — another conversation
    /// in the same folder (the desktop runs several) or a subagent's child row
    /// must not lend it theirs. Without a known row, the cwd match decides.
    func testModelComesFromTheCardsOwnStoreRow() {
        func model(_ storeSessionId: String?) -> String? {
            OpenCodeDiscovery.readModelFromOpenCodeStore(
                cwd: "/Users/u/proj", processStart: nil, dbPath: dbPath,
                rootSessionsOnly: true, storeSessionId: storeSessionId
            )
        }
        XCTAssertEqual(model("ses_other"), "mimo-v2-omni")
        XCTAssertEqual(model("ses_child"), "mimo-v2-flash")
        XCTAssertEqual(model(nil), "mimo-v2-pro")
        XCTAssertEqual(model("ses_unknown"), "mimo-v2-pro")
    }

    func testStorePaths() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(OpenCodeDiscovery.mimoDatabasePath(), home + "/.local/share/mimocode/mimocode.db")
        XCTAssertEqual(OpenCodeDiscovery.openCodeDatabasePath(), home + "/.local/share/opencode/opencode.db")
    }

    /// A desktop card settles from "working" to idle on the newest assistant
    /// message's timestamp — a user message is a new turn, not a finished one.
    func testFinishedTurnIsTheNewestAssistantMessage() {
        var session = SessionSnapshot()
        session.source = "mimo"
        let finished = OpenCodeDiscovery.mimoLatestFinishedTurnTimestamp(
            sessionId: "mimo-ses_root", session: session, dbPath: dbPath
        )
        XCTAssertEqual(finished, Date(timeIntervalSince1970: 2))
    }

    /// The desktop engine loads no plugins, so status comes from `part` rows:
    /// a tool still running is work, a closing `step-finish` is done.
    func testStatusIsInferredFromPartRows() throws {
        func readStatus() -> AgentStatus? {
            SQLiteReader.withSQLiteDatabase(at: dbPath) { db in
                OpenCodeDiscovery.mimoStatus(in: db, sessionId: "ses_root", now: Date())
            }
        }
        // Fixture has no parts yet — messages alone read as idle.
        XCTAssertEqual(readStatus(), .idle)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let insert = """
            INSERT INTO part VALUES ('p1', 'msg_root', 'ses_root', 1000, 1000,
                '{"type":"tool","execution":"started","tool":"bash","state":{"status":"running"}}');
            """
        XCTAssertEqual(sqlite3_exec(db, insert, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(readStatus(), .running)

        // A later step-finish does not hide a still-running tool.
        let finish = """
            INSERT INTO part VALUES ('p2', 'msg_root', 'ses_root', 2000, 2000, '{"type":"step-finish"}');
            """
        XCTAssertEqual(sqlite3_exec(db, finish, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(readStatus(), .running)

        let complete = """
            UPDATE part SET data = '{"type":"tool","execution":"started","tool":"bash","state":{"status":"completed"}}'
            WHERE id = 'p1';
            """
        XCTAssertEqual(sqlite3_exec(db, complete, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(readStatus(), .idle)
    }

    /// `session.parent_id` is what ``MimoSubsession`` folds a child's card
    /// under; a root row has none.
    func testParentStoreIdComesFromTheSessionRow() {
        XCTAssertEqual(
            OpenCodeDiscovery.mimoParentStoreId(of: "ses_child", dbPath: dbPath),
            "ses_root"
        )
        XCTAssertNil(OpenCodeDiscovery.mimoParentStoreId(of: "ses_root", dbPath: dbPath))
        XCTAssertNil(OpenCodeDiscovery.mimoParentStoreId(of: "ses_missing", dbPath: dbPath))
    }

    /// The store feed is the desktop's live hook source: a child session's
    /// user message and parts must never synthesize a top-level card, while
    /// the cursor still advances past them.
    @MainActor
    func testFeedSkipsChildSessionRows() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let insert = """
            INSERT INTO message VALUES ('msg_root_user', 'ses_root', 4000, 4000,
                '{"role":"user","text":"root prompt"}');
            INSERT INTO message VALUES ('msg_child_user', 'ses_child', 4500, 4500,
                '{"role":"user","text":"child prompt"}');
            INSERT INTO part VALUES ('p_root', 'msg_root', 'ses_root', 4000, 4000,
                '{"type":"tool","execution":"started","tool":"bash","callID":"c1","state":{"status":"running"}}');
            INSERT INTO part VALUES ('p_child', 'msg_child', 'ses_child', 4500, 4500,
                '{"type":"step-finish"}');
            """
        XCTAssertEqual(sqlite3_exec(db, insert, nil, nil, nil), SQLITE_OK)

        let batch = MiMoStoreEventFeed.readNew(dbPath: dbPath, cursor: .init())
        let cardIds = batch.hooks.compactMap { $0["session_id"] as? String }
        XCTAssertFalse(cardIds.isEmpty)
        XCTAssertEqual(Set(cardIds), ["mimo-ses_root"], "child rows must not build a card")
        // The cursor still walks past the skipped child rows.
        XCTAssertEqual(batch.cursor.messagesTime, 4500)
        XCTAssertEqual(batch.cursor.partsTime, 4500)
    }
}
