import XCTest
import SQLite3
import CodeIslandCore
@testable import CodeIsland

/// MiMo's store is replayed as hook events so its status pipeline is the
/// same one Claude's and Codex's hooks feed.
final class MiMoStoreEventFeedTests: XCTestCase {
    func testRunningToolBecomesPreToolUse() {
        let payload = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (
                id: "p1",
                messageId: "m1",
                data: [
                    "type": "tool",
                    "execution": "started",
                    "tool": "bash",
                    "callID": "call_1",
                    "state": ["status": "running"],
                ],
                time: 1
            )
        )
        let event = try! XCTUnwrap(payload.flatMap(HookEvent.init(json:)))
        XCTAssertEqual(event.eventName, "PreToolUse")
        XCTAssertEqual(event.sessionId, "mimo-ses_a")
        XCTAssertEqual(event.toolName, "bash")
        XCTAssertEqual(event.toolUseId, "call_1")
    }

    func testFinishedToolBecomesPostToolUse() {
        let ok = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (
                id: "p2",
                messageId: "m1",
                data: ["type": "tool", "execution": "started", "tool": "bash",
                       "callID": "c", "state": ["status": "completed"]],
                time: 2
            )
        )
        XCTAssertEqual(ok?["hook_event_name"] as? String, "PostToolUse")

        let failed = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (
                id: "p3",
                messageId: "m1",
                data: ["type": "tool", "tool": "bash", "callID": "c",
                       "state": ["status": "error"]],
                time: 3
            )
        )
        XCTAssertEqual(failed?["hook_event_name"] as? String, "PostToolUseFailure")
    }

    func testStepFinishBecomesStop() {
        let payload = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (id: "p4", messageId: "m1", data: ["type": "step-finish"], time: 4)
        )
        XCTAssertEqual(payload?["hook_event_name"] as? String, "Stop")
        XCTAssertEqual(payload?["_source"] as? String, "mimo")
    }

    func testReasoningAndTextProduceNoHook() {
        XCTAssertNil(MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (id: "p5", messageId: "m1", data: ["type": "reasoning"], time: 5)
        ))
        XCTAssertNil(MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (id: "p6", messageId: "m1", data: ["type": "text"], time: 6)
        ))
    }

    func testRetryPartBecomesStopFailure() {
        let payload = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (
                id: "p7",
                messageId: "m1",
                data: ["type": "retry", "attempt": 1, "kind": "network",
                       "message": "Connection reset by server"],
                time: 7
            )
        )
        XCTAssertEqual(payload?["hook_event_name"] as? String, "StopFailure")
        XCTAssertEqual(payload?["error"] as? String, "network")
        XCTAssertEqual(payload?["last_assistant_message"] as? String, "Connection reset by server")
    }

    func testFailedStepFinishBecomesStopFailure() {
        let payload = MiMoStoreEventFeed.hookPayload(
            storeId: "ses_a",
            row: (id: "p8", messageId: "m1",
                  data: ["type": "step-finish", "reason": "content-filter"], time: 8),
            lastAssistantText: "partial reply"
        )
        XCTAssertEqual(payload?["hook_event_name"] as? String, "StopFailure")
        XCTAssertEqual(payload?["error"] as? String, "content-filter")
        XCTAssertEqual(payload?["last_assistant_message"] as? String, "partial reply")
    }

    /// The stop hook carries the turn's newest assistant reply: the text part
    /// in the step-finish's own message, or — when that message held none —
    /// the session's newest assistant text before it. A retry or a failed
    /// finish reports StopFailure, as Claude's hooks do.
    @MainActor
    func testReadNewCarriesAssistantTextAndFailures() throws {
        let dbPath = NSTemporaryDirectory() + "codeisland-mimo-feed-\(UUID().uuidString).db"
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT);
            CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL,
                                  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                                  data TEXT NOT NULL);
            CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT NOT NULL, session_id TEXT NOT NULL,
                               time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL,
                               data TEXT NOT NULL);
            INSERT INTO message VALUES ('msg_a', 'ses_a', 100, 100, '{"role":"assistant"}');
            INSERT INTO message VALUES ('msg_b', 'ses_a', 350, 350, '{"role":"assistant"}');
            INSERT INTO part VALUES ('t1', 'msg_a', 'ses_a', 100, 100, '{"type":"text","text":"first reply"}');
            INSERT INTO part VALUES ('t2', 'msg_a', 'ses_a', 200, 200, '{"type":"text","text":"second reply"}');
            INSERT INTO part VALUES ('s1', 'msg_a', 'ses_a', 300, 300, '{"type":"step-finish","reason":"stop"}');
            INSERT INTO part VALUES ('s2', 'msg_b', 'ses_a', 400, 400, '{"type":"step-finish","reason":"stop"}');
            INSERT INTO part VALUES ('r1', 'msg_b', 'ses_a', 500, 500,
                '{"type":"retry","attempt":1,"kind":"network","message":"Connection reset by server"}');
            INSERT INTO part VALUES ('f1', 'msg_b', 'ses_a', 600, 600, '{"type":"step-finish","reason":"content-filter"}');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)

        let hooks = MiMoStoreEventFeed.readNew(dbPath: dbPath, cursor: .init()).hooks
        XCTAssertEqual(hooks.count, 4)

        // Text parts themselves emit nothing; the stop after them carries the reply.
        XCTAssertEqual(hooks[0]["hook_event_name"] as? String, "Stop")
        XCTAssertEqual(hooks[0]["last_assistant_message"] as? String, "second reply")

        // A finish whose own message had no text falls back to the session's
        // newest assistant reply before it.
        XCTAssertEqual(hooks[1]["hook_event_name"] as? String, "Stop")
        XCTAssertEqual(hooks[1]["last_assistant_message"] as? String, "second reply")

        XCTAssertEqual(hooks[2]["hook_event_name"] as? String, "StopFailure")
        XCTAssertEqual(hooks[2]["error"] as? String, "network")
        XCTAssertEqual(hooks[2]["last_assistant_message"] as? String, "Connection reset by server")

        XCTAssertEqual(hooks[3]["hook_event_name"] as? String, "StopFailure")
        XCTAssertEqual(hooks[3]["error"] as? String, "content-filter")
        XCTAssertEqual(hooks[3]["last_assistant_message"] as? String, "second reply")
    }

    func testSyntheticPreToolUseDrivesTheSameReducerAsClaude() {
        // The point of the feed: one hook shape, one status transition.
        var sessions = ["mimo-ses_a": SessionSnapshot()]
        sessions["mimo-ses_a"]?.status = .idle
        let event = HookEvent(json: [
            "hook_event_name": "PreToolUse",
            "session_id": "mimo-ses_a",
            "_source": "mimo",
            "tool_name": "bash",
            "tool_use_id": "call_1",
        ])!
        _ = reduceHookEvent(sessions: &sessions, event: event, maxHistory: 20)
        XCTAssertEqual(sessions["mimo-ses_a"]?.status, .running)
        XCTAssertEqual(sessions["mimo-ses_a"]?.currentTool, "bash")
    }

    private func questionRow(status: String) -> (id: String, messageId: String, data: [String: Any], time: Int64) {
        (
            id: "p_q",
            messageId: "m1",
            data: [
                "type": "tool",
                "tool": "question",
                "callID": "call_q",
                "state": [
                    "status": status,
                    "input": ["questions": [[
                        "header": "启动调试",
                        "question": "怎么跑？",
                        "multiple": true,
                        "options": [["label": "方案A", "description": "推荐"]],
                    ]]],
                ],
            ],
            time: 9
        )
    }

    func testPendingQuestionBecomesAskUserQuestionPermissionRequest() {
        let payload = MiMoStoreEventFeed.hookPayload(storeId: "ses_a", row: questionRow(status: "pending"))
        let event = try! XCTUnwrap(payload.flatMap(HookEvent.init(json:)))
        XCTAssertEqual(event.eventName, "PermissionRequest")
        XCTAssertEqual(event.sessionId, "mimo-ses_a")
        XCTAssertEqual(event.toolName, "AskUserQuestion")
        XCTAssertEqual(event.toolUseId, "call_q")
        let questions = try! XCTUnwrap(event.toolInput?["questions"] as? [[String: Any]])
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(questions[0]["question"] as? String, "怎么跑？")
        XCTAssertEqual(questions[0]["header"] as? String, "启动调试")
        // The store's `multiple` reaches the reducer as Claude's `multiSelect`.
        XCTAssertEqual(questions[0]["multiSelect"] as? Bool, true)
        let options = questions[0]["options"] as? [[String: Any]]
        XCTAssertEqual(options?.first?["label"] as? String, "方案A")
        XCTAssertEqual(options?.first?["description"] as? String, "推荐")
    }

    func testRunningQuestionIsNotPreToolUse() {
        let payload = MiMoStoreEventFeed.hookPayload(storeId: "ses_a", row: questionRow(status: "running"))
        XCTAssertEqual(payload?["hook_event_name"] as? String, "PermissionRequest")
        XCTAssertEqual(payload?["tool_name"] as? String, "AskUserQuestion")
    }

    func testAnsweredQuestionStaysPostToolUse() {
        // Completed / error question parts clear the wait like any tool call.
        let ok = MiMoStoreEventFeed.hookPayload(storeId: "ses_a", row: questionRow(status: "completed"))
        XCTAssertEqual(ok?["hook_event_name"] as? String, "PostToolUse")
        let failed = MiMoStoreEventFeed.hookPayload(storeId: "ses_a", row: questionRow(status: "error"))
        XCTAssertEqual(failed?["hook_event_name"] as? String, "PostToolUseFailure")
    }

    @MainActor
    func testDisplayOnlyQuestionQueuesCardAndAnswersWithoutReply() {
        let appState = AppState()
        let payload = MiMoStoreEventFeed.hookPayload(storeId: "ses_a", row: questionRow(status: "pending"))
        let event = try! XCTUnwrap(payload.flatMap(HookEvent.init(json:)))
        // What the feed's onEvent does for a question payload.
        appState.handleAskUserQuestion(event, resolution: .displayOnly)
        XCTAssertEqual(appState.questionQueue.count, 1)
        XCTAssertEqual(appState.sessions["mimo-ses_a"]?.status, .waitingQuestion)
        XCTAssertEqual(appState.pendingQuestion(forSession: "mimo-ses_a")?.question.header, "启动调试")

        // Answering only closes the card — no hook socket is resumed, nothing
        // is written back; the real answer happens in MiMo Desktop.
        appState.answerQuestionMulti([
            (question: "怎么跑？", answer: "方案A"),
        ])
        XCTAssertTrue(appState.questionQueue.isEmpty)
    }
}
