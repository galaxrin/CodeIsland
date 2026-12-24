import Foundation
import CodeIslandCore

/// Lightweight poll of agent-gateway `/v1/contacts` for busy markers.
/// The store feed only sees SQLite parts; a turn the desktop marks busy
/// without local parts still needs a running chip. Separate 5s timer so
/// the 2s store cursor is not held up by a loopback HTTP hop.
@MainActor
final class MiMoAgentGatewayFeed {
    /// Card ids (`mimo-ses_…`) the gateway currently reports busy.
    private(set) var busyCardIds: Set<String> = []

    /// Busy-card flip: true when a card entered busy, false when it left.
    /// AppState promotes idle → running on true, and settles its own
    /// promotion on false (hooks still own real Stop).
    var onBusyChange: ((String, Bool) -> Void)?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored private var knownBusy: Set<String> = []
    @ObservationIgnored private let fetcher: @Sendable () async throws -> [MiMoAgentGatewayContact]

    /// Poll interval. Lighter than the store feed: one POST, tiny body.
    private let interval: TimeInterval = 5.0

    init(
        fetcher: @escaping @Sendable () async throws -> [MiMoAgentGatewayContact] = {
            try await MiMoAgentGateway.contacts()
        }
    ) {
        self.fetcher = fetcher
    }

    func start() {
        stop()
        guard !RuntimeEnvironment.isIsolated, !RuntimeEnvironment.isRunningTests else { return }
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

    func poll() {
        guard !inFlight else { return }
        inFlight = true
        let fetcher = self.fetcher
        Task { [weak self] in
            let contacts: [MiMoAgentGatewayContact]
            do {
                contacts = try await fetcher()
            } catch {
                // Cred file rotated / desktop restarting: keep last markers.
                self?.inFlight = false
                return
            }
            guard let self else { return }
            self.inFlight = false
            self.apply(contacts)
        }
    }

    /// Diff gateway busy set against the last applied one.
    func apply(_ contacts: [MiMoAgentGatewayContact]) {
        let next = Set(MiMoAgentGateway.busyStoreIds(from: contacts).map(MiMoAgentGateway.cardId(forStoreId:)))
        busyCardIds = next
        for cardId in next.subtracting(knownBusy) {
            onBusyChange?(cardId, true)
        }
        for cardId in knownBusy.subtracting(next) {
            onBusyChange?(cardId, false)
        }
        knownBusy = next
    }

    /// Tests: inject a busy set without HTTP.
    func applyPreview(busyCardIds: Set<String>) {
        let contacts = busyCardIds.sorted().map {
            MiMoAgentGatewayContact(id: String($0.dropFirst($0.hasPrefix("mimo-") ? 5 : 0)), title: "", busy: true, updatedAt: 0)
        }
        apply(contacts)
    }
}
