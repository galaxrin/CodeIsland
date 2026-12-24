import XCTest
@testable import CodeIslandCore

/// A MiMo store child (`session.parent_id`) links `mimo-<child>` under
/// `mimo-<parent>`; a root store session is nobody's child.
final class MimoSubsessionTests: XCTestCase {
    private let childRaw: [String: Any] = [
        "session_id": "mimo-ses_child",
        "_source": "mimo",
        "hook_event_name": "PreToolUse",
        "tool_name": "bash",
        "tool_use_id": "c1",
    ]

    func testChildLinksUnderItsStoreParent() throws {
        let context = StubSubsessionContext(mimoParents: ["ses_child": "ses_root"])
        let link = try XCTUnwrap(MimoSubsession.link(in: childRaw, context: context))
        XCTAssertEqual(link.kind, .mimo)
        XCTAssertEqual(link.childCardId, "mimo-ses_child")
        XCTAssertEqual(link.agentId, "mimo-ses_child")
        XCTAssertEqual(link.parentCardId, "mimo-ses_root")
        XCTAssertEqual(link.parentAgentId, "mimo-ses_root")
    }

    func testRootStoreSessionProducesNoLink() {
        let context = StubSubsessionContext(mimoParents: [:])
        XCTAssertNil(MimoSubsession.link(in: childRaw, context: context))
    }

    func testNonMimoSessionIdProducesNoLink() {
        let context = StubSubsessionContext(mimoParents: ["ses_child": "ses_root"])
        var raw = childRaw
        raw["session_id"] = "ses_child"
        XCTAssertNil(MimoSubsession.link(in: raw, context: context))
    }

    /// Show separately keeps the child on its own card, linked (quiet, not
    /// an orphan top-level card); Merge folds it into the parent's card.
    func testPlacementsFollowAgentSubSessionsMode() throws {
        let context = StubSubsessionContext(mimoParents: ["ses_child": "ses_root"])
        let link = try XCTUnwrap(MimoSubsession.link(in: childRaw, context: context))
        XCTAssertEqual(
            SubsessionRouter.placement(for: link, mode: .separate, cards: [:], isBlockingRequest: { false }),
            .ownCard(linkedTo: "mimo-ses_root")
        )
        let parent = subsessionCard(source: "mimo")
        XCTAssertEqual(
            SubsessionRouter.placement(
                for: link, mode: .merge,
                cards: ["mimo-ses_root": parent], isBlockingRequest: { false }
            ),
            .fold(into: "mimo-ses_root")
        )
        XCTAssertEqual(
            SubsessionRouter.placement(for: link, mode: .hide, cards: [:], isBlockingRequest: { false }),
            .hidden
        )
    }

    /// The whole chain: a mimo child's hook resolves through
    /// ``SubsessionRouter/link(in:context:)`` like every other kind.
    func testRouterChainResolvesMimoChild() throws {
        let context = StubSubsessionContext(mimoParents: ["ses_child": "ses_root"])
        let link = try XCTUnwrap(SubsessionRouter.link(in: childRaw, context: context))
        XCTAssertEqual(link.kind, .mimo)
        XCTAssertEqual(link.parentCardId, "mimo-ses_root")
    }
}
