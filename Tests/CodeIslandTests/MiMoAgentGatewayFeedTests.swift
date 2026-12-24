import XCTest
import CodeIslandCore
@testable import CodeIsland

/// Gateway busy markers promote an idle MiMo card to `.running` and settle
/// it back when the gateway clears — independent of the SQLite store feed.
@MainActor
final class MiMoAgentGatewayFeedTests: XCTestCase {
    func testApplyEmitsBusyEnterAndLeave() {
        let feed = MiMoAgentGatewayFeed(fetcher: { [] })
        var flips: [(String, Bool)] = []
        feed.onBusyChange = { flips.append(($0, $1)) }

        feed.apply([
            MiMoAgentGatewayContact(id: "ses_a", title: "A", busy: true, updatedAt: 1),
            MiMoAgentGatewayContact(id: "ses_b", title: "B", busy: false, updatedAt: 2),
        ])
        XCTAssertEqual(feed.busyCardIds, ["mimo-ses_a"])
        XCTAssertEqual(flips.count, 1)
        XCTAssertEqual(flips[0].0, "mimo-ses_a")
        XCTAssertTrue(flips[0].1)

        feed.apply([
            MiMoAgentGatewayContact(id: "ses_a", title: "A", busy: false, updatedAt: 3),
        ])
        XCTAssertEqual(feed.busyCardIds, [])
        XCTAssertEqual(flips.last?.0, "mimo-ses_a")
        XCTAssertEqual(flips.last?.1, false)
        // No flip for a card that never entered busy.
        XCTAssertEqual(flips.count, 2)
    }

    func testApplyPreviewMapsCardIdsToStoreIds() {
        let feed = MiMoAgentGatewayFeed(fetcher: { [] })
        feed.applyPreview(busyCardIds: ["mimo-ses_x", "ses_y"])
        XCTAssertEqual(feed.busyCardIds, ["mimo-ses_x", "mimo-ses_y"])
    }

    func testBusyPromotesIdleAndSettlesBack() {
        let feed = MiMoAgentGatewayFeed(fetcher: { [] })
        var sessions: [String: (status: AgentStatus, source: String)] = [
            "mimo-ses_a": (.idle, "mimo"),
            "mimo-ses_b": (.idle, "claude"),
            "mimo-ses_c": (.waitingApproval, "mimo"),
        ]
        var promoted: Set<String> = []

        feed.onBusyChange = { cardId, busy in
            guard var s = sessions[cardId], s.source == "mimo" else { return }
            if busy {
                // Only an idle card is promoted; waiting stays waiting.
                if s.status == .idle {
                    s.status = .running
                    sessions[cardId] = s
                    promoted.insert(cardId)
                }
            } else if promoted.contains(cardId), s.status == .running {
                s.status = .idle
                sessions[cardId] = s
                promoted.remove(cardId)
            }
        }

        feed.apply([
            MiMoAgentGatewayContact(id: "ses_a", title: "", busy: true, updatedAt: 0),
            MiMoAgentGatewayContact(id: "ses_b", title: "", busy: true, updatedAt: 0),
            MiMoAgentGatewayContact(id: "ses_c", title: "", busy: true, updatedAt: 0),
        ])
        XCTAssertEqual(sessions["mimo-ses_a"]?.status, .running)
        // Non-mimo card untouched.
        XCTAssertEqual(sessions["mimo-ses_b"]?.status, .idle)
        // Waiting is not clobbered by busy.
        XCTAssertEqual(sessions["mimo-ses_c"]?.status, .waitingApproval)

        feed.apply([
            MiMoAgentGatewayContact(id: "ses_a", title: "", busy: false, updatedAt: 0),
            MiMoAgentGatewayContact(id: "ses_c", title: "", busy: false, updatedAt: 0),
        ])
        XCTAssertEqual(sessions["mimo-ses_a"]?.status, .idle)
        XCTAssertEqual(sessions["mimo-ses_c"]?.status, .waitingApproval)
    }
}
