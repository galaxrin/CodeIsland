import AppKit
import CodeIslandCore
import Foundation

/// Owns the MiMo quota snapshot and drives fetches through
/// `ClaudeQuotaScheduler`. Same event shape as `ClaudeQuotaMonitor`: Stop
/// hooks and panel expansion, at most one scheduled fetch.
@MainActor
@Observable
final class MiMoQuotaMonitor {
    private(set) var snapshot: MiMoQuotaSnapshot?
    private(set) var lastError: MiMoQuotaClientError?
    private(set) var scheduler: ClaudeQuotaScheduler
    private(set) var isExpanded = false

    @ObservationIgnored private var scheduledTask: Task<Void, Never>?
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored private let fetcher: @Sendable () async throws -> MiMoQuotaSnapshot
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []

    init(
        scheduler: ClaudeQuotaScheduler = ClaudeQuotaScheduler(),
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetcher: @escaping @Sendable () async throws -> MiMoQuotaSnapshot = { try await MiMoQuotaClient.fetch() }
    ) {
        self.scheduler = scheduler
        self.defaults = defaults
        self.now = now
        self.fetcher = fetcher
        self.wasEnabled = defaults.bool(forKey: SettingsKey.showMiMoQuota)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.settingsChanged() }
        })
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reschedule() }
            })
        }
        reschedule()
    }

    deinit {
        scheduledTask?.cancel()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        for o in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    }

    // MARK: Settings

    var isEnabled: Bool {
        defaults.bool(forKey: SettingsKey.showMiMoQuota)
    }

    /// Something on screen shows the numbers right now (chip or footer).
    var wantsLive: Bool { isEnabled && (chipVisible || isExpanded) }

    /// The collapsed chip is on (setting-wise) — keeps the idle tick alive.
    var chipVisible: Bool { isEnabled && defaults.bool(forKey: SettingsKey.mimoQuotaChip) }

    // MARK: Events

    func noteStop() {
        guard isEnabled else { return }
        scheduler.recordStop(now: now())
        reschedule()
    }

    func noteExpanded() {
        isExpanded = true
        guard isEnabled else { return }
        if scheduler.shouldFetchOnExpand(now: now()) {
            fetchNow()
        } else {
            reschedule()
        }
    }

    func noteCollapsed() {
        isExpanded = false
        reschedule()
    }

    @ObservationIgnored private var wasEnabled: Bool
    private func settingsChanged() {
        let enabled = isEnabled
        if enabled != wasEnabled {
            wasEnabled = enabled
            if !enabled {
                snapshot = nil
                lastError = nil
                scheduler = ClaudeQuotaScheduler(config: scheduler.config)
            }
        }
        reschedule()
    }

    // MARK: Scheduling

    private func reschedule() {
        scheduledTask?.cancel()
        scheduledTask = nil
        guard let fireAt = scheduler.nextFireTime(wantsLive: wantsLive, now: now()) else { return }
        let delay = max(0, fireAt.timeIntervalSince(now()))
        scheduledTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            self?.fireScheduled()
        }
    }

    private func fireScheduled() {
        guard MascotAnimationGate.shared.isAwake else { return }
        guard wantsLive else { return }
        fetchNow()
    }

    func fetchNow() {
        guard isEnabled, !inFlight, !RuntimeEnvironment.isIsolated else { return }
        inFlight = true
        scheduler.recordFetchStart(now: now())
        let fetcher = self.fetcher
        Task { [weak self] in
            let result: Result<MiMoQuotaSnapshot, Error>
            do { result = .success(try await fetcher()) } catch { result = .failure(error) }
            self?.apply(result)
        }
    }

    private func apply(_ result: Result<MiMoQuotaSnapshot, Error>) {
        inFlight = false
        guard isEnabled else { return }
        switch result {
        case .success(let snap):
            snapshot = snap
            lastError = nil
            scheduler.recordSuccess()
        case .failure(let error):
            let typed = (error as? MiMoQuotaClientError) ?? .transport(error.localizedDescription)
            lastError = typed
            scheduler.recordFailure(unauthorized: typed == .unauthorized || typed == .noCredential)
        }
        reschedule()
    }
}

extension MiMoQuotaMonitor {
    /// Debug harness / tests: inject a snapshot without any fetch.
    func applyPreview(_ snap: MiMoQuotaSnapshot) {
        snapshot = snap
        lastError = nil
    }
}
