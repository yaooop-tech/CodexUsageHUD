import AppKit
import Foundation
import OSLog
import UserNotifications

@MainActor
final class UsageViewModel: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var lastError: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var activitySummary: AgentActivitySummary = .empty
    @Published private(set) var permitsActiveWork = true
    @Published private(set) var conservesEnergy = false
    private(set) var loadingWindow = UserDefaults.standard.string(forKey: DefaultsKey.lastSingleWindow)
        .flatMap(UsageWindowKind.init(rawValue:))
    private(set) var codexTokenTrend = TokenUsageTrend(buckets: nil)
    private let logger = Logger(subsystem: AppMetadata.bundleIdentifier, category: "usage")
    private let codexService = UsageService()
    private var refreshTask: Task<Void, Never>?
    private var refreshTimerTask: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var applicationClickMonitor: Any?
    private var hasStarted = false
    private var limitReported = false
    private let activityMonitor: AgentActivityMonitor
    private let powerCoordinator = ApplicationPowerCoordinator()
    private var activityReducer: AgentActivityReducer
    private var frontmostProvider: UsageProvider?

#if DEBUG
    private let demoScenario: DemoPresentation.Scenario?
#endif

    init() {
        let startedAt = Date()
        activityMonitor = AgentActivityMonitor(startedAt: startedAt)
        activityReducer = AgentActivityReducer(startedAt: startedAt)
#if DEBUG
        demoScenario = DemoPresentation.scenarioFromEnvironment
        if let demoScenario {
            let presentation = DemoPresentation(scenario: demoScenario)
            let sample = presentation.snapshot
            snapshot = sample
            codexTokenTrend = TokenUsageTrend(buckets: sample.tokenUsage?.dailyUsageBuckets)
            activitySummary = presentation.activitySummary
        }
#endif
    }

    func start() {
#if DEBUG
        if demoScenario != nil { return }
#endif
        guard !hasStarted else { return }
        hasStarted = true
        powerCoordinator.start(
            onSuspend: { [weak self] in self?.suspendForPowerState() },
            onResume: { [weak self] in self?.resumeAfterPowerState() },
            onEnergyChange: { [weak self] conserve in
                guard let self, self.conservesEnergy != conserve else { return }
                self.conservesEnergy = conserve
            })
        startActivityMonitor()
        startApplicationMonitor()
        updateForeground(NSWorkspace.shared.frontmostApplication, acknowledgesActivity: false)
        refreshNow()
    }

    func refreshNow() {
#if DEBUG
        if demoScenario != nil { return }
#endif
        guard permitsActiveWork, !isRefreshing, hasStarted else { return }
        refreshTimerTask?.cancel()
        isRefreshing = true
        refreshTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.refreshCodex()
            guard !Task.isCancelled, self.permitsActiveWork else { return }
            self.isRefreshing = false
            self.refreshTask = nil
            self.scheduleNextRefresh()
        }
    }

    func refreshSettingsChanged() {
        guard hasStarted, !isRefreshing else { return }
        scheduleNextRefresh()
    }

    func shutdown() {
        hasStarted = false
        suspendForPowerState()
        powerCoordinator.stop()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    private func refreshCodex() async {
        do {
            let fetched = try await codexService.fetchSnapshot(previous: snapshot)
            // Most refreshes only change quota. Rebuild the chart when daily
            // buckets, the local date or the time zone actually change.
            let buckets = fetched.tokenUsage?.dailyUsageBuckets
            let previous = snapshot
            let resetAccountState = fetched.isSignedOut || (previous?.account != nil
                && !UsageService.sameAccount(fetched.account, previous?.account))
            if previous?.tokenUsage?.dailyUsageBuckets != buckets
                || codexTokenTrend.calendar.timeZone != .current
                || !codexTokenTrend.calendar.isDateInToday(previous?.fetchedAt ?? .distantPast) {
                let trend = await Task.detached(priority: .utility) {
                    TokenUsageTrend(buckets: buckets)
                }.value
                guard !Task.isCancelled, permitsActiveWork else { return }
                codexTokenTrend = trend
            }
            guard !Task.isCancelled, permitsActiveWork else { return }
            if resetAccountState { limitReported = false }
            let windows = fetched.displayWindows
            let single = windows.count == 1 ? windows.first?.kind : nil
            if !windows.isEmpty || resetAccountState, single != loadingWindow {
                loadingWindow = single
                UserDefaults.standard.set(single?.rawValue, forKey: DefaultsKey.lastSingleWindow)
            }
            snapshot = fetched
            lastError = nil
            if !fetched.quotaIsStale(interval: refreshSeconds) {
                handleLimitNotification(snapshot: fetched)
            }
        } catch {
            guard !Task.isCancelled, permitsActiveWork else { return }
            lastError = error.localizedDescription
            logger.error("Codex usage refresh failed")
        }
    }

    var refreshSeconds: TimeInterval {
        let value = UserDefaults.standard.double(forKey: DefaultsKey.refreshSeconds)
        return min(1_800, max(120, value))
    }

    var staleQuota: Bool {
        lastError != nil || snapshot?.quotaIsStale(interval: refreshSeconds) == true
    }

    private func scheduleNextRefresh(after delay: TimeInterval? = nil) {
        refreshTimerTask?.cancel()
        guard permitsActiveWork, hasStarted else { return }
        let now = Date()
        // A single coalescible wake-up also covers a reset before the next poll.
        let reset = snapshot?.displayWindows.compactMap { $0.window.resetsAt }
            .filter { $0 > now }.min()?.timeIntervalSince(now)
        let interval = delay ?? min(refreshSeconds, (reset ?? refreshSeconds) + 2)
        let slack: Duration = conservesEnergy ? .seconds(5) : .seconds(1)
        refreshTimerTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(interval), tolerance: slack)
            } catch { return }
            self?.refreshNow()
        }
    }

    private func startApplicationMonitor() {
        guard activationObserver == nil else {
            return
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                self?.updateForeground(application, acknowledgesActivity: true)
            }
        }
    }

    private func updateApplicationClickMonitor() {
        let foreground = frontmostProvider.flatMap { activitySummary.providerSummaries[$0] }
        let needsMonitor = permitsActiveWork &&
            ((foreground?.unreadCompletionCount ?? 0) > 0 || (foreground?.errorCount ?? 0) > 0)
        if needsMonitor, applicationClickMonitor == nil {
            applicationClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    let application = NSWorkspace.shared.frontmostApplication
                    guard let provider = FrontmostApplicationProvider.provider(for: application?.bundleIdentifier) else {
                        return
                    }
                    self?.acknowledgeActivity(for: provider)
                }
            }
        } else if !needsMonitor {
            stopApplicationClickMonitor()
        }
    }

    private func stopApplicationClickMonitor() {
        if let applicationClickMonitor {
            NSEvent.removeMonitor(applicationClickMonitor)
        }
        applicationClickMonitor = nil
    }

    private func acknowledgeActivity(for provider: UsageProvider, at date: Date = Date()) {
        let summary = activityReducer.acknowledge(provider: provider, at: date)
        guard summary != activitySummary else { return }
        activitySummary = summary
        updateApplicationClickMonitor()
    }

    private func updateForeground(_ application: NSRunningApplication?, acknowledgesActivity: Bool) {
        let activatedProvider = FrontmostApplicationProvider.provider(for: application?.bundleIdentifier)
        if acknowledgesActivity,
           let activatedProvider,
           frontmostProvider != activatedProvider {
            acknowledgeActivity(for: activatedProvider)
        }
        frontmostProvider = activatedProvider
        updateApplicationClickMonitor()
    }

    private func startActivityMonitor() {
        guard permitsActiveWork else { return }
        activityMonitor.start { [weak self] readings in
            self?.applyActivityReadings(readings)
        }
    }

    private func applyActivityReadings(_ readings: [UsageProvider: [AgentTaskActivity]]) {
        let previousSummary = activitySummary
        let updatedSummary = activityReducer.apply(readings)
        guard previousSummary != updatedSummary else { return }
        activitySummary = updatedSummary
#if DEBUG
        if previousSummary.primaryState != updatedSummary.primaryState
            || previousSummary.thinkingCount != updatedSummary.thinkingCount
            || previousSummary.attentionCount != updatedSummary.attentionCount {
            logger.info(
                "Task activity changed: \(previousSummary.primaryState.rawValue, privacy: .public) -> \(updatedSummary.primaryState.rawValue, privacy: .public); running: \(updatedSummary.thinkingCount, privacy: .public); waiting: \(updatedSummary.attentionCount, privacy: .public)")
        }
#endif
        if TaskCompletionAlert.shouldPlay(previous: previousSummary, current: updatedSummary) {
            // This uses the user's selected macOS alert sound and needs no
            // notification permission or bundled audio asset.
            NSSound.beep()
        }
        updateApplicationClickMonitor()
    }

    private func suspendForPowerState() {
        guard permitsActiveWork else { return }
        permitsActiveWork = false
        refreshTimerTask?.cancel()
        refreshTimerTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
        activityMonitor.stop()
        stopApplicationClickMonitor()
        CodexAppServerClient.shared.stop()
    }

    private func resumeAfterPowerState() {
        guard !permitsActiveWork, hasStarted else { return }
        permitsActiveWork = true
        startActivityMonitor()
        updateApplicationClickMonitor()
        let age = Date().timeIntervalSince(snapshot?.fetchedAt ?? .distantPast)
        scheduleNextRefresh(after: staleQuota ? 1 : max(1, refreshSeconds - age))
    }

    private func handleLimitNotification(snapshot: UsageSnapshot) {
        let provider = snapshot.provider
        if snapshot.isLimitReached, !limitReported {
            limitReported = true
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "\(provider.displayName) usage limit reached"
                content.body = "Codex Usage HUD detected a \(provider.displayName) rate limit state."
                let identifier = "\(provider.rawValue)-limit-\(UUID().uuidString)"
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                )
            }
        } else if !snapshot.isLimitReached {
            limitReported = false
        }
    }
}
