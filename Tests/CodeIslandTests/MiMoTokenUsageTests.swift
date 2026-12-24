import XCTest
import SQLite3
import CodeIslandCore
@testable import CodeIsland

/// The footer's per-session MiMo line: totals summed out of `mimocode.db`'s
/// `message` rows (`$.tokens.input` / `$.tokens.output` / `$.cost` over
/// assistant messages), then the words the line shows. Temp DB only.
final class MiMoTokenUsageTests: XCTestCase {
    private var dbPath: String!

    override func setUpWithError() throws {
        dbPath = NSTemporaryDirectory() + "codeisland-mimo-usage-\(UUID().uuidString).db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL,
                                  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                  data TEXT NOT NULL);
            INSERT INTO message VALUES ('m1', 'ses_a', 1000, 1000,
                '{"role":"assistant","tokens":{"input":1200000,"output":34000},"cost":0.012}');
            INSERT INTO message VALUES ('m2', 'ses_a', 2000, 2000,
                '{"role":"assistant","tokens":{"input":500,"output":100},"cost":0}');
            -- A user message's tokens are never the billed assistant totals.
            INSERT INTO message VALUES ('m3', 'ses_a', 3000, 3000,
                '{"role":"user","tokens":{"input":999999,"output":999999},"cost":99}');
            -- Another session's rows stay out of this one's totals.
            INSERT INTO message VALUES ('m4', 'ses_b', 1000, 1000,
                '{"role":"assistant","tokens":{"input":7,"output":3},"cost":1.5}');
            -- No tokens yet: SUM over NULLs must read 0, not nil.
            INSERT INTO message VALUES ('m5', 'ses_c', 1000, 1000,
                '{"role":"assistant","content":[]}');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: dbPath)
    }

    func testTotalsComeFromTheSessionsOwnAssistantMessages() {
        let totals = OpenCodeDiscovery.mimoTokenUsage(dbPath: dbPath, sessionId: "ses_a")
        XCTAssertEqual(totals.input, 1_200_500)
        XCTAssertEqual(totals.output, 34_100)
        XCTAssertEqual(totals.cost, 0.012, accuracy: 1e-9)
    }

    /// The card key `mimo-<store id>` and the bare store id read the same row.
    func testCardKeyAndStoreIdReadTheSameTotals() {
        let byCardKey = OpenCodeDiscovery.mimoTokenUsage(dbPath: dbPath, sessionId: "mimo-ses_a")
        let byStoreId = OpenCodeDiscovery.mimoTokenUsage(dbPath: dbPath, sessionId: "ses_a")
        XCTAssertEqual(byCardKey.input, byStoreId.input)
        XCTAssertEqual(byCardKey.output, byStoreId.output)
        XCTAssertEqual(byCardKey.cost, byStoreId.cost, accuracy: 1e-9)
    }

    func testUnknownSessionAndMissingStoreReadZeros() {
        let unknown = OpenCodeDiscovery.mimoTokenUsage(dbPath: dbPath, sessionId: "ses_nope")
        XCTAssertEqual(unknown.input, 0)
        XCTAssertEqual(unknown.output, 0)
        XCTAssertEqual(unknown.cost, 0)
        let missing = OpenCodeDiscovery.mimoTokenUsage(
            dbPath: NSTemporaryDirectory() + "codeisland-absent-\(UUID().uuidString).db",
            sessionId: "ses_a"
        )
        XCTAssertEqual(missing.input, 0)
        // A message row without tokens sums to 0, not an error.
        let tokenless = OpenCodeDiscovery.mimoTokenUsage(dbPath: dbPath, sessionId: "ses_c")
        XCTAssertEqual(tokenless.input, 0)
        XCTAssertEqual(tokenless.cost, 0)
    }

    func testFooterLineWords() {
        let usage = MiMoUsage(sessionId: "mimo-ses_a", input: 1_200_000, output: 34_000, cost: 0.01)
        XCTAssertEqual(MiMoUsage.tokens(1_200_000), "1.2M")
        XCTAssertEqual(MiMoUsage.tokens(34_000), "34K")
        XCTAssertEqual(MiMoUsage.costText(0.01), "¥0.01")
        // A real sub-cent cost must not round away to "¥0.00".
        XCTAssertEqual(MiMoUsage.costText(0.001), "¥0.0010")
        XCTAssertEqual(usage.numbersLine(l10nInOut: "%1$@ in · %2$@ out"), "1.2M in · 34K out · ¥0.01")
        // No cost recorded (most sessions): tokens only.
        let free = MiMoUsage(sessionId: "ses_a", input: 500, output: 100, cost: 0)
        XCTAssertEqual(free.numbersLine(l10nInOut: "%1$@ in · %2$@ out"), "500 in · 100 out")
        XCTAssertFalse(free.isEmpty)
        XCTAssertTrue(MiMoUsage(sessionId: "ses_a", input: 0, output: 0, cost: 0).isEmpty)
    }

    func testLineShowsOnlyWhenTheSettingIsOnAndThereIsSomething() {
        let usage = MiMoUsage(sessionId: "ses_a", input: 10, output: 1, cost: 0)
        XCTAssertNil(UsageFooterText.shownMiMoUsage(usage, enabled: false))
        XCTAssertNil(UsageFooterText.shownMiMoUsage(nil, enabled: true))
        XCTAssertNil(UsageFooterText.shownMiMoUsage(MiMoUsage(sessionId: "ses_a", input: 0, output: 0, cost: 0), enabled: true))
        XCTAssertEqual(UsageFooterText.shownMiMoUsage(usage, enabled: true)?.sessionId, "ses_a")
    }

    func testFooterContentCountsTheMiMoLine() {
        typealias C = SessionListFooterContent
        // Alone it is the first line: no extra room out of the list's.
        XCTAssertEqual(C.resolve(
            showClaudeQuota: false, hasSnapshot: false, hasError: false, hasUsage: false,
            hasMiMoUsage: true
        ).extraHeight, 0)
        // Under Claude's token line the window budgets one more line.
        let stacked = C.resolve(
            showClaudeQuota: false, hasSnapshot: false, hasError: false, hasUsage: true,
            hasMiMoUsage: true
        )
        XCTAssertTrue(stacked.mimoUsage)
        XCTAssertEqual(stacked.extraHeight, C.stackedCodexLineHeight)
        XCTAssertFalse(C.resolve(
            showClaudeQuota: false, hasSnapshot: false, hasError: false, hasUsage: false
        ).mimoUsage)
    }
}
