import XCTest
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
}
