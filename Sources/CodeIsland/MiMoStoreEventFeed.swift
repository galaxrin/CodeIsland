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

    /// Pending-approval/question flip from the desktop L1 API: session id →
    /// `.waitingApproval` / `.waitingQuestion`, or nil when clear.
    var onWaiting: ((String, AgentStatus?) -> Void)?
    /// A desktop-api approval is waiting: card id + the engine's approval id.
    var onPendingPermission: ((String, String, String) -> Void)?

    struct Cursor: Equatable, Sendable {
        var partsTime: Int64 = 0
        var partsId: String = ""
        var messagesTime: Int64 = 0
        var messagesId: String = ""
    }

    @ObservationIgnored private var cursor = Cursor()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var inFlight = false
    /// Sessions whose desktop-api status was last seen waiting / clear.
    @ObservationIgnored private var waiting: [String: Bool] = [:]
    /// Last time the desktop L1 API was asked. Approvals do not need a
    /// sub-second answer, and every ask is a loopback round-trip.
    @ObservationIgnored private var lastWaitingAt = Date.distantPast

    /// Poll interval. 4s is enough for the status chip; a 2.5 GB store read
    /// on the main actor at 2s was dropping frames.
    private let interval: TimeInterval = 4.0

    func start() {
        stop()
        // Start at "now" so opening the island does not replay a day of
        // history; the desktop backfill already draws the recent cards.
        cursor = Cursor(
            partsTime: Int64(Date().timeIntervalSince1970 * 1000) - 15_000,
            messagesTime: Int64(Date().timeIntervalSince1970 * 1000) - 15_000
        )
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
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
    /// The SQLite read runs off the main actor — it is a multi-GB file and
    /// this timer fires while the notch is animating.
    func poll(dbPath: String = OpenCodeDiscovery.mimoDatabasePath()) {
        guard !inFlight else { return }
        inFlight = true
        let cursor = self.cursor
        Task.detached(priority: .utility) { [weak self] in
            let batch = Self.readNew(dbPath: dbPath, cursor: cursor)
            await MainActor.run {
                guard let self else { return }
                self.inFlight = false
                self.cursor = batch.cursor
                self.batchSessionIds = batch.hooks.compactMap { $0["session_id"] as? String }
                    .compactMap { $0.hasPrefix("mimo-") ? String($0.dropFirst(5)) : $0 }
                for event in batch.hooks {
                    if let hook = HookEvent(json: event) {
                        self.onEvent?(hook)
                    }
                }
                // Desktop L1 API is the only external view of pending approvals.
                if !batch.hooks.isEmpty {
                    self.pollWaiting()
                }
            }
        }
    }

    /// Flip cards to `.waitingApproval` / `.waitingQuestion` while the
    /// desktop API reports a pending interaction, and clear them when it
    /// does not. One request per recently-touched session, at most.
    private func pollWaiting() {
        // Approvals do not need sub-second latency; one ask per 10s.
        guard Date().timeIntervalSince(lastWaitingAt) >= 10 else { return }
        lastWaitingAt = Date()
        guard let cred = MiMoDesktopCredentials.load() else { return }
        // Only ask about sessions the store just moved — everything idle is
        // not worth a loopback round-trip.
        let touched = Set(batchSessionIds)
        guard !touched.isEmpty else { return }
        for storeId in touched {
            let cardId = "mimo-" + storeId
            Task { [weak self] in
                let status: MiMoDesktopSessionStatus?
                do {
                    status = try await MiMoDesktopApi.sessionStatus(
                        sessionId: storeId,
                        credentials: cred
                    )
                } catch {
                    status = nil
                }
                guard let self else { return }
                let was = self.waiting[storeId] ?? false
                let now = status?.hasPending ?? false
                self.waiting[storeId] = now
                if was != now {
                    self.onWaiting?(cardId, now ? .waitingApproval : nil)
                }
                // Surface each pending approval as a card the island can answer.
                if let status {
                    for perm in status.pendingPermissions {
                        let pid = (perm["id"] as? String)
                            ?? ((perm["tool"] as? [String: Any])?["callID"] as? String)
                            ?? ""
                        let tool = ((perm["tool"] as? [String: Any])?["name"] as? String) ?? "Tool"
                        guard !pid.isEmpty else { continue }
                        self.onPendingPermission?(cardId, pid, tool)
                    }
                }
            }
        }
    }

    /// Store ids seen in the last readNew batch (filled by poll).
    @ObservationIgnored private var batchSessionIds: [String] = []

    /// New user messages and tool parts past `cursor`, oldest first.
    nonisolated static func readNew(
        dbPath: String,
        cursor: Cursor,
        limit: Int = 100
    ) -> (hooks: [[String: Any]], cursor: Cursor) {
        return SQLiteReader.withCachedDatabase(at: dbPath) { db in
            var hooks: [[String: Any]] = []
            var next = cursor
            // Without a `session` table there is no `parent_id` to read —
            // and a joined query would fail to prepare against it.
            let joinsSession = hasSessionTable(db)
            let sessionJoin = joinsSession ? "LEFT JOIN session s ON s.id = " : ""
            let parentColumn = joinsSession ? ", s.parent_id" : ""

            // User prompts first: they start the turn the parts belong to.
            // A child session (`session.parent_id` set) is its parent's
            // business: its rows advance the cursor but never build a card.
            if let statement = SQLiteReader.prepareSQLiteStatement(
                db: db,
                sql: """
                    SELECT m.id, m.session_id, m.data, m.time_created\(parentColumn)
                    FROM message m
                    \(joinsSession ? sessionJoin + "m.session_id" : "")
                    WHERE json_extract(m.data, '$.role') = 'user'
                      AND (m.time_created > ?
                           OR (m.time_created = ? AND m.id > ?))
                    ORDER BY m.time_created, m.id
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
                    if joinsSession, hasParentColumn(statement, index: 4) { continue }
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
                    SELECT p.id, p.message_id, p.session_id, p.data, p.time_created\(parentColumn)
                    FROM part p
                    \(joinsSession ? sessionJoin + "p.session_id" : "")
                    WHERE (p.time_created > ?
                           OR (p.time_created = ? AND p.id > ?))
                    ORDER BY p.time_created, p.id
                    LIMIT \(limit);
                    """
            ) {
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, cursor.partsTime)
                SQLiteReader.bindSQLiteText(cursor.partsId, to: statement, index: 2)
                sqlite3_bind_int64(statement, 3, cursor.partsTime)
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let id = SQLiteReader.sqliteColumnString(statement, index: 0),
                          let messageId = SQLiteReader.sqliteColumnString(statement, index: 1),
                          let storeId = SQLiteReader.sqliteColumnString(statement, index: 2),
                          let raw = SQLiteReader.sqliteColumnString(statement, index: 3)
                    else { continue }
                    let time = sqlite3_column_int64(statement, 4)
                    next.partsTime = time
                    next.partsId = id
                    if joinsSession, hasParentColumn(statement, index: 5) { continue }
                    guard let data = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
                    else { continue }
                    let type = data["type"] as? String ?? ""
                    // Stop / StopFailure carry the turn's assistant reply, read
                    // from this part's own message (or the session's newest
                    // text before it) — a targeted lookup, not a table rescan.
                    let assistantText: String? = (type == "step-finish" || type == "retry")
                        ? latestAssistantText(db: db, sessionId: storeId, messageId: messageId, before: time)
                        : nil
                    guard let payload = hookPayload(
                        storeId: storeId,
                        row: (id, messageId, data, time),
                        lastAssistantText: assistantText
                    ) else { continue }
                    hooks.append(payload)
                }
            }
            return (hooks, next)
        } ?? ([], cursor)
    }

    /// Whether the store has MiMo's/OpenCode's `session` row table: without
    /// it there is no `parent_id` to skip children by.
    private nonisolated static func hasSessionTable(_ db: OpaquePointer) -> Bool {
        guard let statement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'session' LIMIT 1;"
        ) else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }

    /// Whether the joined `session.parent_id` names a parent: the row is a
    /// subagent child's, not a card of its own. NULL / empty reads as root.
    private nonisolated static func hasParentColumn(
        _ statement: OpaquePointer,
        index: Int32
    ) -> Bool {
        guard let parent = SQLiteReader.sqliteColumnString(statement, index: index) else {
            return false
        }
        return !parent.isEmpty
    }

    /// One store `part` → one hook payload (or nil for parts the island has
    /// no hook for, like `reasoning`).
    nonisolated static func hookPayload(
        storeId: String,
        row: (id: String, messageId: String, data: [String: Any], time: Int64),
        lastAssistantText: String? = nil
    ) -> [String: Any]? {
        let type = row.data["type"] as? String ?? ""
        let cardId = "mimo-" + storeId
        var payload: [String: Any] = [
            "session_id": cardId,
            "_source": "mimo",
        ]
        // What Claude/Codex put on Stop: the turn's newest assistant reply.
        if type == "step-finish" || type == "retry",
           let text = lastAssistantText, !text.isEmpty {
            payload["last_assistant_message"] = text
        }
        switch type {
        case "tool":
            let tool = (row.data["tool"] as? String) ?? "Tool"
            let callID = (row.data["callID"] as? String) ?? row.id
            let state = row.data["state"] as? [String: Any]
            let status = (state?["status"] as? String) ?? ""
            let execution = (row.data["execution"] as? String) ?? ""
            // An unanswered question is the agent blocked on the user: the
            // island's question card, shaped like the AskUserQuestion
            // PermissionRequest Claude/OpenCode hooks send (answered in MiMo
            // Desktop — nothing waits on a reply here).
            if tool == "question", status == "pending" || status == "running" {
                let questions = ((state?["input"] as? [String: Any])?["questions"] as? [[String: Any]] ?? [])
                    .map { question -> [String: Any] in
                        // The store spells Claude's `multiSelect` flag `multiple`.
                        guard let multiple = question["multiple"] as? Bool else { return question }
                        var normalized = question
                        normalized["multiSelect"] = multiple
                        return normalized
                    }
                payload["hook_event_name"] = "PermissionRequest"
                payload["tool_name"] = "AskUserQuestion"
                payload["tool_use_id"] = callID
                payload["tool_input"] = ["questions": questions]
                return payload
            }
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
            // A finish on anything but "stop" / "tool-calls" (content-filter,
            // length, other) ended the turn on an error — Claude's StopFailure.
            let reason = row.data["reason"] as? String
            if let reason, reason != "stop", reason != "tool-calls" {
                payload["hook_event_name"] = "StopFailure"
                payload["error"] = reason
            } else {
                payload["hook_event_name"] = "Stop"
            }
            return payload
        case "retry":
            // A provider retry the engine reported: a failed turn's detail,
            // as Claude's StopFailure carries it.
            payload["hook_event_name"] = "StopFailure"
            payload["error"] = (row.data["kind"] as? String) ?? "retry"
            if let detail = (row.data["message"] as? String) ?? lastAssistantText,
               !detail.isEmpty {
                payload["last_assistant_message"] = detail
            }
            return payload
        default:
            // text / reasoning / step-start carry no island hook.
            return nil
        }
    }

    /// The newest non-empty assistant reply at or before `before` — first in
    /// the part's own message (a step-finish closes the message holding its
    /// reply), then the session's newest assistant text before it.
    nonisolated static func latestAssistantText(
        db: OpaquePointer,
        sessionId: String,
        messageId: String,
        before: Int64
    ) -> String? {
        sameMessageText(db: db, sessionId: sessionId, messageId: messageId, before: before)
            ?? sessionText(db: db, sessionId: sessionId, before: before)
    }

    private nonisolated static func sameMessageText(
        db: OpaquePointer,
        sessionId: String,
        messageId: String,
        before: Int64
    ) -> String? {
        guard let statement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: """
                SELECT json_extract(data, '$.text')
                FROM part
                WHERE session_id = ? AND message_id = ?
                  AND json_extract(data, '$.type') = 'text'
                  AND time_created <= ?
                  AND trim(COALESCE(json_extract(data, '$.text'), '')) != ''
                ORDER BY time_created DESC, id DESC
                LIMIT 1;
                """
        ) else { return nil }
        defer { sqlite3_finalize(statement) }
        SQLiteReader.bindSQLiteText(sessionId, to: statement, index: 1)
        SQLiteReader.bindSQLiteText(messageId, to: statement, index: 2)
        sqlite3_bind_int64(statement, 3, before)
        return sqlite3_step(statement) == SQLITE_ROW
            ? SQLiteReader.sqliteColumnString(statement, index: 0)
            : nil
    }

    private nonisolated static func sessionText(
        db: OpaquePointer,
        sessionId: String,
        before: Int64
    ) -> String? {
        guard let statement = SQLiteReader.prepareSQLiteStatement(
            db: db,
            sql: """
                SELECT json_extract(p.data, '$.text')
                FROM part p
                JOIN message m ON m.id = p.message_id
                WHERE p.session_id = ?
                  AND json_extract(m.data, '$.role') = 'assistant'
                  AND json_extract(p.data, '$.type') = 'text'
                  AND p.time_created <= ?
                  AND trim(COALESCE(json_extract(p.data, '$.text'), '')) != ''
                ORDER BY p.time_created DESC, p.id DESC
                LIMIT 1;
                """
        ) else { return nil }
        defer { sqlite3_finalize(statement) }
        SQLiteReader.bindSQLiteText(sessionId, to: statement, index: 1)
        sqlite3_bind_int64(statement, 2, before)
        return sqlite3_step(statement) == SQLITE_ROW
            ? SQLiteReader.sqliteColumnString(statement, index: 0)
            : nil
    }
}
