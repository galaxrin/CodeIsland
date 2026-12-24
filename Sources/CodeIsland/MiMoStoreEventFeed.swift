import Foundation
import SQLite3
import CodeIslandCore

/// Turns MiMo Code's session store into the same hook stream Claude and
/// Codex send. The Xiaomi MiMo desktop engine loads no user plugins, so the
/// island watches `part` rows and synthesizes `HookEvent`s — every status,
/// tool label and completion then flows through one reducer, exactly as a
/// real hook would.
///
/// Reads are incremental: one `(time_created, id)` cursor over the tables'
/// time index, not a per-session rescan. The store is multi-GB.
@MainActor
final class MiMoStoreEventFeed {
    /// One synthesized hook for a store change.
    var onEvent: ((HookEvent) -> Void)?

    struct Cursor: Equatable, Sendable {
        var partsTime: Int64 = 0
        var partsId: String = ""
        var messagesTime: Int64 = 0
        var messagesId: String = ""
    }

    @ObservationIgnored private var cursor = Cursor()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var inFlight = false

    /// Poll interval. Fast enough for the status chip, cheap enough for a
    /// 2.5 GB database with a time cursor.
    private let interval: TimeInterval = 2.0

    func start() {
        stop()
        // Start at "now" so opening the island does not replay a day of
        // history; the desktop backfill already draws the recent cards.
        cursor = Cursor(
            partsTime: Int64(Date().timeIntervalSince1970 * 1000) - 15_000,
            messagesTime: Int64(Date().timeIntervalSince1970 * 1000) - 15_000
        )
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer.tolerance = 0.5
        self.timer = timer
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Read the newest rows once and emit a hook for each unseen one.
    func poll(dbPath: String = OpenCodeDiscovery.mimoDatabasePath()) {
        guard !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        let batch = Self.readNew(dbPath: dbPath, cursor: cursor)
        cursor = batch.cursor
        for event in batch.hooks {
            if let hook = HookEvent(json: event) {
                onEvent?(hook)
            }
        }
    }

    /// New user messages and tool parts past `cursor`, oldest first.
    static func readNew(
        dbPath: String,
        cursor: Cursor,
        limit: Int = 100
    ) -> (hooks: [[String: Any]], cursor: Cursor) {
        SQLiteReader.withSQLiteDatabase(at: dbPath) { db in
            var hooks: [[String: Any]] = []
            var next = cursor

            // User prompts first: they start the turn the parts belong to.
            if let statement = SQLiteReader.prepareSQLiteStatement(
                db: db,
                sql: """
                    SELECT id, session_id, data, time_created
                    FROM message
                    WHERE json_extract(data, '$.role') = 'user'
                      AND (time_created > ?
                           OR (time_created = ? AND id > ?))
                    ORDER BY time_created, id
                    LIMIT \(limit);
                    """
            ) {
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, cursor.messagesTime)
                SQLiteReader.bindSQLiteText(cursor.messagesId, to: statement, index: 2)
                sqlite3_bind_int64(statement, 3, cursor.messagesTime)
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let id = SQLiteReader.sqliteColumnString(statement, index: 0),
                          let storeId = SQLiteReader.sqliteColumnString(statement, index: 1),
                          let raw = SQLiteReader.sqliteColumnString(statement, index: 2)
                    else { continue }
                    next.messagesTime = sqlite3_column_int64(statement, 3)
                    next.messagesId = id
                    let data = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
                    let prompt = (data?["text"] as? String)
                        ?? (data?["prompt"] as? String)
                        ?? ((data?["input"] as? [String: Any])?["text"] as? String)
                        ?? ""
                    hooks.append([
                        "session_id": "mimo-" + storeId,
                        "_source": "mimo",
                        "hook_event_name": "UserPromptSubmit",
                        "prompt": prompt,
                    ])
                }
            }

            if let statement = SQLiteReader.prepareSQLiteStatement(
                db: db,
                sql: """
                    SELECT id, session_id, data, time_created
                    FROM part
                    WHERE (time_created > ?
                           OR (time_created = ? AND id > ?))
                    ORDER BY time_created, id
                    LIMIT \(limit);
                    """
            ) {
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, cursor.partsTime)
                SQLiteReader.bindSQLiteText(cursor.partsId, to: statement, index: 2)
                sqlite3_bind_int64(statement, 3, cursor.partsTime)
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let id = SQLiteReader.sqliteColumnString(statement, index: 0),
                          let storeId = SQLiteReader.sqliteColumnString(statement, index: 1),
                          let raw = SQLiteReader.sqliteColumnString(statement, index: 2)
                    else { continue }
                    next.partsTime = sqlite3_column_int64(statement, 3)
                    next.partsId = id
                    guard let data = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
                          let payload = hookPayload(storeId: storeId, row: (id, "", data, 0))
                    else { continue }
                    hooks.append(payload)
                }
            }
            return (hooks, next)
        } ?? ([], cursor)
    }

    /// One store `part` → one hook payload (or nil for parts the island has
    /// no hook for, like `reasoning`).
    nonisolated static func hookPayload(
        storeId: String,
        row: (id: String, messageId: String, data: [String: Any], time: Int64)
    ) -> [String: Any]? {
        let type = row.data["type"] as? String ?? ""
        let cardId = "mimo-" + storeId
        var payload: [String: Any] = [
            "session_id": cardId,
            "_source": "mimo",
        ]
        switch type {
        case "tool":
            let tool = (row.data["tool"] as? String) ?? "Tool"
            let callID = (row.data["callID"] as? String) ?? row.id
            let status = ((row.data["state"] as? [String: Any])?["status"] as? String) ?? ""
            let execution = (row.data["execution"] as? String) ?? ""
            payload["tool_name"] = tool
            payload["tool_use_id"] = callID
            if execution == "started" && status == "running" {
                payload["hook_event_name"] = "PreToolUse"
            } else if status == "error" {
                payload["hook_event_name"] = "PostToolUseFailure"
            } else {
                payload["hook_event_name"] = "PostToolUse"
            }
            return payload
        case "step-finish":
            payload["hook_event_name"] = "Stop"
            return payload
        default:
            // text / reasoning / step-start carry no island hook.
            return nil
        }
    }
}
