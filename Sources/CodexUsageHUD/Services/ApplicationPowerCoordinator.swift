import AppKit
import IOKit.ps
import notify

@MainActor
final class ApplicationPowerCoordinator {
    enum SuspensionReason: Hashable {
        case systemSleep
        case screenSleep
        case sessionInactive
    }

    private var observers: [NSObjectProtocol] = []
    private var sourceToken: Int32?
    private var modeObserver: NSObjectProtocol?
    private var onEnergyChange: (@MainActor (Bool) -> Void)?
    private var lastEnergyMode: Bool?
    private var reasons = Set<SuspensionReason>()
    private var onSuspend: (@MainActor () -> Void)?
    private var onResume: (@MainActor () -> Void)?

    var permitsActiveWork: Bool {
        reasons.isEmpty
    }

    func start(
        onSuspend: @escaping @MainActor () -> Void,
        onResume: @escaping @MainActor () -> Void,
        onEnergyChange: (@MainActor (Bool) -> Void)? = nil
    ) {
        stop()
        self.onSuspend = onSuspend
        self.onResume = onResume
        self.onEnergyChange = onEnergyChange
        let center = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.willSleepNotification, reason: .systemSleep, suspended: true, center: center)
        observe(NSWorkspace.didWakeNotification, reason: .systemSleep, suspended: false, center: center)
        observe(NSWorkspace.screensDidSleepNotification, reason: .screenSleep, suspended: true, center: center)
        observe(NSWorkspace.screensDidWakeNotification, reason: .screenSleep, suspended: false, center: center)
        observe(NSWorkspace.sessionDidResignActiveNotification, reason: .sessionInactive, suspended: true, center: center)
        observe(NSWorkspace.sessionDidBecomeActiveNotification, reason: .sessionInactive, suspended: false, center: center)
        if onEnergyChange != nil {
            // Listen for plug/unplug events only, not every battery percentage change.
            var token: Int32 = 0
            if notify_register_dispatch(kIOPSNotifyPowerSource, &token, .main, { [weak self] token in
                MainActor.assumeIsolated {
                    guard self?.sourceToken == token else { return }
                    self?.updateEnergyMode()
                }
            }) == NOTIFY_STATUS_OK {
                sourceToken = token
            }
            modeObserver = NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateEnergyMode() }
            }
            updateEnergyMode()
        }
    }

    func stop() {
        if let sourceToken { notify_cancel(sourceToken) }
        if let modeObserver { NotificationCenter.default.removeObserver(modeObserver) }
        sourceToken = nil
        modeObserver = nil
        onEnergyChange = nil
        lastEnergyMode = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        reasons.removeAll()
        onSuspend = nil
        onResume = nil
    }

    static func conservesEnergy(source: String?, lowPowerMode: Bool) -> Bool {
        lowPowerMode || (source != nil && source != kIOPSACPowerValue)
    }

    private func updateEnergyMode() {
        guard let onEnergyChange else { return }
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let source = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let conserve = Self.conservesEnergy(source: source, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
        guard conserve != lastEnergyMode else { return }
        lastEnergyMode = conserve
        onEnergyChange(conserve)
    }

    private func observe(
        _ name: Notification.Name,
        reason: SuspensionReason,
        suspended: Bool,
        center: NotificationCenter
    ) {
        observers.append(center.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.update(reason: reason, suspended: suspended)
            }
        })
    }

    private func update(reason: SuspensionReason, suspended: Bool) {
        let wasPermitted = permitsActiveWork
        if suspended {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
        let isPermitted = permitsActiveWork
        guard wasPermitted != isPermitted else { return }
        if isPermitted {
            updateEnergyMode()
            onResume?()
        } else {
            onSuspend?()
        }
    }
}
