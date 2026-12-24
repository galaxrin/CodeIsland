import Foundation

/// A MiMo Code subagent session: the store row's `parent_id` names the
/// session it works for, the way a declared child names its parent — but
/// read from `mimocode.db`, not said in the hook. Cards are keyed
/// `mimo-<store id>`, so the child's link is `mimo-<child>` under
/// `mimo-<parent>`. Agent Sub-Sessions then applies to it as to every
/// other kind (``SubsessionRouter``): its own linked card, a row of its
/// parent's, or hidden.
public enum MimoSubsession {
    /// The card-key prefix MiMo store sessions are filed under.
    public static let cardPrefix = "mimo-"

    /// The link a MiMo child's hook carries, nil for a root session (no
    /// `parent_id`) or a session this namespace does not manage.
    public static func link(
        in raw: [String: Any],
        context: SubsessionContext
    ) -> SubsessionLink? {
        guard let rawChildId = SubsessionRouter.sessionId(in: raw),
              rawChildId.hasPrefix(cardPrefix) else {
            return nil
        }
        let childCardId = HookEvent.cardSessionId(forRawSessionId: rawChildId, in: raw)
        guard childCardId.hasPrefix(cardPrefix) else { return nil }
        let storeId = String(childCardId.dropFirst(cardPrefix.count))
        guard let parentStoreId = context.mimoParentStoreId(of: storeId),
              !parentStoreId.isEmpty else {
            return nil
        }
        let parentCardId = cardPrefix + parentStoreId
        guard parentCardId != childCardId else { return nil }
        return SubsessionLink(
            kind: .mimo,
            childCardId: childCardId,
            agentId: childCardId,
            parentCardId: parentCardId,
            parentAgentId: parentCardId
        )
    }
}
