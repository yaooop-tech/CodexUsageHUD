import Darwin
import CoreServices
import Foundation
import OSLog

private let codexSessionsEventCallback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
    guard let info else { return }
    let monitor = Unmanaged<AgentActivityMonitor>.fromOpaque(info).takeUnretainedValue()
    // Without UseCFTypes the callback supplies an array of UTF-8 C strings.
    // Copy changed paths before returning. Dropped events and directory moves
    // require a fresh inventory, just like the periodic fallback.
    let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    let rescan = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
    var files = Set<URL>()
    var needsInventory = count > 128
    if !needsInventory {
        for index in 0 ..< count {
            if flags[index] & rescan != 0 ||
                flags[index] & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0 {
                needsInventory = true
                break
            }
            let path = String(cString: names[index])
            if path.hasSuffix(".jsonl") {
                files.insert(URL(fileURLWithPath: path, isDirectory: false))
            }
        }
    }
    guard needsInventory || !files.isEmpty else { return }
    let changed = needsInventory ? nil : files
    // FSEventStream is explicitly assigned to DispatchQueue.main below. Handle
    // the coalesced event batch there instead of creating one MainActor task
    // per batch; under sustained writes those tasks can otherwise queue ahead
    // of the delayed scan.
    MainActor.assumeIsolated {
        monitor.codexSessionsDidChange(changed)
    }
}

/// Merge file events within a debounce interval. An inventory supersedes
/// individual paths, including events from the vnode being replaced.
struct ActivityChanges: Sendable, Equatable {
    var requiresInventory = false
    var codexFiles: Set<URL> = []
    var periodicCheck = false

    static let all = Self(requiresInventory: true)

    mutating func merge(_ other: Self) {
        if requiresInventory || other.requiresInventory {
            self = .all
        } else {
            periodicCheck = periodicCheck || other.periodicCheck
            codexFiles.formUnion(other.codexFiles)
        }
    }
}

struct ActivityReloadGate {
    private(set) var isScheduled = false
    private(set) var isReloading = false
    private var needsFollowUpReload = false

    mutating func schedule() -> Bool {
        if isReloading {
            needsFollowUpReload = true
            return false
        }
        guard !isScheduled else { return false }
        isScheduled = true
        return true
    }

    mutating func didFire() {
        isScheduled = false
        isReloading = true
    }

    mutating func didFinishReload() -> Bool {
        isReloading = false
        let shouldScheduleFollowUp = needsFollowUpReload
        needsFollowUpReload = false
        return shouldScheduleFollowUp
    }

    mutating func reset() {
        isScheduled = false
        isReloading = false
        needsFollowUpReload = false
    }
}

@MainActor
final class AgentActivityMonitor {
    typealias Handler = @MainActor ([UsageProvider: [AgentTaskActivity]]) -> Void

    private let startedAt: Date
    private let logger = Logger(subsystem: AppMetadata.bundleIdentifier, category: "activity-monitor")
    private var handler: Handler?
    private let fileSources = ActivityFileSources()
    private var debounceTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var codexSessionsStream: FSEventStreamRef?
    private let codexRoot: URL
    private let reader: AgentActivityReader
    private var lastReadings: [AgentTaskActivity]?
    private var pending = ActivityChanges()
    private var reloadGate = ActivityReloadGate()
    private(set) var isRunning = false

    init(startedAt: Date, codexRoot: URL = AgentActivityReader.codexSessionsRoot) {
        self.startedAt = startedAt
        self.codexRoot = codexRoot
        reader = AgentActivityReader(codexRoot: codexRoot)
    }

    func start(handler: @escaping Handler) {
        self.handler = handler
        guard !isRunning else { return }
        isRunning = true
        startCodexSessionsMonitor()
        scheduleReload(.all, delay: .zero)
        fallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60), tolerance: .seconds(5))
                } catch {
                    return
                }
                guard let self, self.isRunning else { return }
                let healthy = self.codexSessionsStream != nil
                if !healthy { self.startCodexSessionsMonitor() }
                self.scheduleReload(healthy ? ActivityChanges(periodicCheck: true) : .all, delay: .zero)
            }
        }
    }

    func stop() {
        isRunning = false
        handler = nil
        lastReadings = nil
        debounceTask?.cancel()
        debounceTask = nil
        fallbackTask?.cancel()
        fallbackTask = nil
        reloadTask?.cancel()
        reloadTask = nil
        pending = ActivityChanges()
        reloadGate.reset()
        stopCodexSessionsMonitor()
        fileSources.stop()
    }

    private func scheduleReload(_ changes: ActivityChanges, delay: Duration = .milliseconds(100)) {
        guard isRunning else { return }
        pending.merge(changes)
        guard reloadGate.schedule() else { return }
        debounceTask = Task { [weak self] in
            if delay != .zero {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard let self, self.isRunning, !Task.isCancelled else { return }
            self.reloadGate.didFire()
            self.debounceTask = nil
            self.reload()
        }
    }

    fileprivate func codexSessionsDidChange(_ changed: Set<URL>?) {
        scheduleReload(changed.map { ActivityChanges(codexFiles: $0) } ?? .all)
    }

    private func startCodexSessionsMonitor() {
        guard codexSessionsStream == nil else { return }
        let root = codexRoot
        guard FileManager.default.fileExists(atPath: root.path) else {
            logger.error("Codex sessions directory is unavailable for recursive monitoring")
            return
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil)
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            codexSessionsEventCallback,
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.10,
            flags) else {
            logger.error("Could not create recursive Codex sessions monitor")
            return
        }

        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            logger.error("Could not start recursive Codex sessions monitor")
            return
        }
        codexSessionsStream = stream
        logger.info("Started recursive Codex sessions monitor")
    }

    private func stopCodexSessionsMonitor() {
        guard let stream = codexSessionsStream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        codexSessionsStream = nil
    }

    private func reload() {
        guard isRunning else { return }
        let startedAt = startedAt
        let changes = pending
        pending = ActivityChanges()
        reloadTask = Task(priority: .utility) { [weak self, reader] in
            let snapshot = await reader.scan(startedAt: startedAt, changes: changes)
            guard let self, self.isRunning, !Task.isCancelled else { return }
            // FSEvents, vnode registration and a writer can report the same
            // append. Avoid rerunning the reducer for an unchanged snapshot.
            let current = snapshot.readings[.codex] ?? []
            if self.lastReadings?.elementsEqual(current, by: { $0.matchesDisplayedActivity($1) }) != true {
                self.lastReadings = current
                self.handler?(snapshot.readings)
                guard self.isRunning, !Task.isCancelled else { return }
            }
            if let urls = snapshot.monitoredURLs {
                self.fileSources.update(urls) { [weak self] changes in
                    self?.scheduleReload(changes)
                }
            }
            self.reloadTask = nil
            if self.reloadGate.didFinishReload() {
                self.scheduleReload(ActivityChanges(), delay: .zero)
            }
        }
    }
}

/// Keep each vnode subscription alive until that file is removed or replaced.
/// A recursive directory event can arrive only when a long-lived writer closes.
@MainActor
final class ActivityFileSources {
    private var sources: [URL: (descriptor: Int32, source: DispatchSourceFileSystemObject)] = [:]

    func update(_ urls: [URL: UsageProvider], onChange: @escaping @MainActor (ActivityChanges) -> Void) {
        for url in Set(sources.keys).subtracting(urls.keys) {
            sources.removeValue(forKey: url)?.source.cancel()
        }

        for url in urls.keys where sources[url] == nil {
            let descriptor = open(url.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let isCodexLog = url.pathExtension == "jsonl"
            let changed = isCodexLog ? ActivityChanges(codexFiles: [url]) : .all
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke],
                queue: .main)
            source.setEventHandler { [weak self] in
                guard let self, let entry = self.sources[url], entry.descriptor == descriptor else { return }
                if !entry.source.data.intersection([.rename, .delete, .revoke]).isEmpty {
                    self.sources.removeValue(forKey: url)?.source.cancel()
                    onChange(.all)
                } else {
                    onChange(changed)
                }
            }
            if isCodexLog {
                // Catch an append between the initial read and vnode registration.
                source.setRegistrationHandler { [weak self] in
                    guard self?.sources[url]?.descriptor == descriptor else { return }
                    onChange(changed)
                }
            }
            source.setCancelHandler { close(descriptor) }
            sources[url] = (descriptor, source)
            source.resume()
        }
    }

    func stop() {
        sources.values.forEach { $0.source.cancel() }
        sources.removeAll(keepingCapacity: true)
    }
}
