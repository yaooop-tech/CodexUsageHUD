import Darwin
import Foundation

enum AgentActivityState: String, Sendable {
    case idle
    case unread
    case thinking
    case attention
    case error

    func label(language: AppLanguage) -> String {
        switch (self, language) {
        case (.idle, .english): return "Idle"
        case (.unread, .english): return "Unread"
        case (.thinking, .english): return "Thinking"
        case (.attention, .english): return "Input"
        case (.error, .english): return "Error"
        case (.idle, .chinese): return "空闲"
        case (.unread, .chinese): return "未读完成"
        case (.thinking, .chinese): return "思考中"
        case (.attention, .chinese): return "需要确认"
        case (.error, .chinese): return "发生错误"
        }
    }
}

enum AgentActivitySourceState: Sendable, Equatable {
    case idle
    case completed
    case thinking
    case attention
    case error
}

enum AgentInteractionState: Sendable, Equatable {
    case idle
    case running
    case awaitingToolResult
    case awaitingPlanApproval
    case completed
    case error

    var sourceState: AgentActivitySourceState {
        switch self {
        case .idle: return .idle
        case .running: return .thinking
        case .awaitingToolResult, .awaitingPlanApproval: return .attention
        case .completed: return .completed
        case .error: return .error
        }
    }
}

struct AgentActivityReading: Sendable, Equatable {
    let provider: UsageProvider
    let state: AgentActivitySourceState
    let updatedAt: Date
}

struct AgentTaskActivity: Sendable, Equatable, Identifiable {
    let provider: UsageProvider
    let taskID: String
    let state: AgentActivitySourceState
    let updatedAt: Date
    /// A root Codex thread is the local proxy for one task window. Subagents
    /// inherit their parent's group so completion is emitted only once all of
    /// the work in that window has finished.
    let completionGroupID: String
    let isSubagent: Bool

    var id: String { "\(provider.rawValue):\(taskID)" }

    /// Progress events advance the last-seen time without changing what the
    /// HUD displays. Error and completion dates still identify distinct events.
    func matchesDisplayedActivity(_ other: Self) -> Bool {
        guard state == .thinking || state == .attention else { return self == other }
        return state == other.state && taskID == other.taskID
            && completionGroupID == other.completionGroupID && isSubagent == other.isSubagent
    }

    init(
        provider: UsageProvider,
        taskID: String,
        state: AgentActivitySourceState,
        updatedAt: Date,
        completionGroupID: String? = nil,
        isSubagent: Bool = false
    ) {
        self.provider = provider
        self.taskID = taskID
        self.state = state
        self.updatedAt = updatedAt
        self.completionGroupID = completionGroupID ?? taskID
        self.isSubagent = isSubagent
    }
}

struct CompletionEventID: Sendable, Hashable {
    let provider: UsageProvider
    let taskID: String
    let completedAt: Date
}

struct ProviderActivitySummary: Sendable, Equatable, Identifiable {
    let provider: UsageProvider
    let thinkingCount: Int
    let attentionCount: Int
    let errorCount: Int
    let unreadCompletionCount: Int

    var id: UsageProvider { provider }
    var activeTaskCount: Int { thinkingCount + attentionCount + errorCount }
    var hasActivity: Bool { activeTaskCount + unreadCompletionCount > 0 }

    func description(language: AppLanguage) -> String {
        var parts: [String] = []
        switch language {
        case .english:
            if thinkingCount > 0 { parts.append("\(thinkingCount) running") }
            if attentionCount > 0 { parts.append("\(attentionCount) needs input") }
            if errorCount > 0 { parts.append("\(errorCount) error") }
            if unreadCompletionCount > 0 { parts.append("\(unreadCompletionCount) completed unread") }
        case .chinese:
            if thinkingCount > 0 { parts.append("\(thinkingCount) 个运行中") }
            if attentionCount > 0 { parts.append("\(attentionCount) 个等待确认") }
            if errorCount > 0 { parts.append("\(errorCount) 个发生错误") }
            if unreadCompletionCount > 0 { parts.append("\(unreadCompletionCount) 个已完成未读") }
        }
        return parts.joined(separator: language == .chinese ? "，" : ", ")
    }
}

struct AgentActivitySummary: Sendable, Equatable {
    let providerSummaries: [UsageProvider: ProviderActivitySummary]

    static let empty = AgentActivitySummary(providerSummaries: [
        .codex: ProviderActivitySummary(
            provider: .codex, thinkingCount: 0, attentionCount: 0,
            errorCount: 0, unreadCompletionCount: 0),
    ])

    private var codex: ProviderActivitySummary? { providerSummaries[.codex] }
    var thinkingCount: Int { codex?.thinkingCount ?? 0 }
    var attentionCount: Int { codex?.attentionCount ?? 0 }
    var errorCount: Int { codex?.errorCount ?? 0 }
    var activeTaskCount: Int { codex?.activeTaskCount ?? 0 }
    var unreadCompletionCount: Int { codex?.unreadCompletionCount ?? 0 }
    var shouldShowCompletionBadge: Bool { unreadCompletionCount > 0 && activeTaskCount > 0 }
    var activeProviderSummaries: [ProviderActivitySummary] {
        guard let codex, codex.hasActivity else { return [] }
        return [codex]
    }
    var hasActivity: Bool { activeTaskCount + unreadCompletionCount > 0 }
    var primaryState: AgentActivityState {
        if errorCount > 0 { return .error }
        if attentionCount > 0 { return .attention }
        if thinkingCount > 0 { return .thinking }
        if unreadCompletionCount > 0 { return .unread }
        return .idle
    }

    func description(language: AppLanguage) -> String {
        let value = codex?.description(language: language) ?? ""
        switch language {
        case .english: return value.isEmpty ? "No agent activity" : value
        case .chinese: return value.isEmpty ? "没有任务活动" : value
        }
    }
}

enum TaskCompletionAlert {
    /// One poll may discover more than one completed task window. Play one
    /// system alert for that poll rather than one sound per child task.
    static func shouldPlay(previous: AgentActivitySummary, current: AgentActivitySummary) -> Bool {
        current.unreadCompletionCount > previous.unreadCompletionCount
    }
}

struct AgentActivityReducer: Sendable {
    private var acknowledgedThrough: Date
    private var currentTasks: [String: AgentTaskActivity] = [:]
    // A turn is identified by its root completion. Its notification may
    // become eligible later, when the last child finishes.
    private var unreadCompletions: [CompletionEventID: Date] = [:]

    init(startedAt: Date) {
        acknowledgedThrough = startedAt
    }

    mutating func apply(_ activities: [UsageProvider: [AgentTaskActivity]]) -> AgentActivitySummary {
        let tasks = activities[.codex] ?? []
        currentTasks.removeAll(keepingCapacity: true)
        for task in tasks { currentTasks[task.taskID] = task }
        for (id, finishedAt) in completedCodexWindowEvents(tasks) where finishedAt > acknowledgedThrough {
            unreadCompletions[id] = max(unreadCompletions[id] ?? finishedAt, finishedAt)
        }
        return makeSummary()
    }

    mutating func acknowledge(provider _: UsageProvider, at date: Date) -> AgentActivitySummary {
        acknowledgedThrough = max(acknowledgedThrough, date)
        unreadCompletions = unreadCompletions.filter { $0.value > acknowledgedThrough }
        return makeSummary()
    }

    private func makeSummary() -> AgentActivitySummary {
        var running = 0
        var attention = 0
        var errors = 0
        for task in currentTasks.values {
            switch task.state {
            case .thinking: running += 1
            case .attention: attention += 1
            case .error where task.updatedAt > acknowledgedThrough: errors += 1
            default: break
            }
        }
        return AgentActivitySummary(providerSummaries: [
            .codex: ProviderActivitySummary(
                provider: .codex, thinkingCount: running, attentionCount: attention,
                errorCount: errors, unreadCompletionCount: unreadCompletions.count),
        ])
    }

    private func completedCodexWindowEvents(_ tasks: [AgentTaskActivity]) -> [(CompletionEventID, Date)] {
        guard tasks.contains(where: { $0.state == .completed && $0.updatedAt > acknowledgedThrough }) else {
            return []
        }
        return Dictionary(grouping: tasks, by: \.completionGroupID).compactMap { groupID, groupTasks in
            // A completed child is deliberately not a notification. The root
            // task must complete, and no task in the same Codex window may be
            // running, waiting for input, or errored.
            guard groupTasks.allSatisfy({ $0.state == .completed }),
                  let rootDate = groupTasks.lazy.filter({ !$0.isSubagent }).map(\.updatedAt).max(),
                  let latestDate = groupTasks.lazy.map(\.updatedAt).max() else {
                return nil
            }
            let id = CompletionEventID(
                provider: .codex,
                taskID: "window:\(groupID)",
                completedAt: rootDate)
            return (id, latestDate)
        }
    }
}

actor AgentActivityReader {
    struct Snapshot: Sendable {
        let readings: [UsageProvider: [AgentTaskActivity]]
        let monitoredURLs: [URL: UsageProvider]?
    }

    private var codex = CodexActivityReader.Index()
    private var readings: [AgentTaskActivity]?
    private let codexRoot: URL

    static var codexSessionsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    init(codexRoot: URL = AgentActivityReader.codexSessionsRoot) {
        self.codexRoot = codexRoot
    }

    func scan(startedAt: Date, changes: ActivityChanges, now: Date = Date()) -> Snapshot {
        let needsInventory = readings == nil || changes.requiresInventory
        let checkAll = needsInventory || changes.periodicCheck
        let previousFiles = codex.monitoredFiles
        if checkAll || !changes.codexFiles.isEmpty {
            readings = codex.read(
                sessionsRoot: codexRoot,
                changedFiles: checkAll ? nil : changes.codexFiles,
                startedAt: startedAt,
                now: now,
                reuseInventory: changes.periodicCheck && !needsInventory
                    && changes.codexFiles.isSubset(of: previousFiles))
        }
        let current: [UsageProvider: [AgentTaskActivity]] = [.codex: readings ?? []]
        guard checkAll || codex.monitoredFiles != previousFiles else {
            return Snapshot(readings: current, monitoredURLs: nil)
        }
        // A replacement at the same path still needs a new vnode subscription.
        var urls = Dictionary(uniqueKeysWithValues: codex.monitoredFiles.map { ($0, UsageProvider.codex) })
        for url in CodexActivityReader.monitorDirectories(root: codexRoot, now: now) {
            urls[url] = .codex
        }
        return Snapshot(readings: current, monitoredURLs: urls)
    }
}

private struct ActivityFileVersion: Equatable, Sendable {
    let inode: UInt64
    let size: UInt64
    let modified: Date
    let isDirectory: Bool

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFREG else { return nil }
        inode = info.st_ino
        size = UInt64(info.st_size)
        modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
            + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        isDirectory = kind == S_IFDIR
    }
}

enum CodexActivityReader {
    // Reserve at least half the normal 256-descriptor macOS launch budget
    // for the rest of the app and system services.
    private static let watchLimit = 128

    private struct SessionMetadata: Sendable, Equatable {
        let completionGroupID: String?
        let isSubagent: Bool

        static let empty = SessionMetadata(completionGroupID: nil, isSubagent: false)
    }

    /// The monitor owns one index. A full scan reconciles moved/deleted logs,
    /// while a normal FSEvents batch only opens the logs that actually changed.
    struct Index: Sendable {
        private var rollouts: [String: Rollout] = [:]
        // Only directories and files outside the live index need a separate
        // version check to discover new, moved, or resumed sessions.
        private var discovery: [String: ActivityFileVersion] = [:]
        private(set) var monitoredFiles = Set<URL>()

        mutating func read(
            sessionsRoot: URL,
            changedFiles: Set<URL>? = nil,
            startedAt: Date,
            now: Date,
            reuseInventory: Bool = false
        ) -> [AgentTaskActivity] {
            let paths: Set<String>
            var refreshWatches = false
            if let changedFiles {
                paths = Set(changedFiles.map(\.standardizedFileURL.path))
            } else if reuseInventory, discovery[sessionsRoot.path] != nil,
                      discovery.allSatisfy({ !Task.isCancelled && ActivityFileVersion($0.key) == $0.value }) {
                // Still verify every indexed file on the 60-second fallback.
                // Avoid recursively enumerating an unchanged directory tree.
                paths = Set(rollouts.keys)
            } else {
                guard !Task.isCancelled else { return [] }
                paths = recentRollouts(root: sessionsRoot, now: now, discovery: &discovery)
                guard !Task.isCancelled else { return [] }
                rollouts = rollouts.filter { paths.contains($0.key) }
                refreshWatches = true
            }
            let oldestRelevant = min(startedAt, now.addingTimeInterval(-3600))
            for path in paths {
                guard !Task.isCancelled else { return [] }
                let previous = rollouts[path]
                let version = ActivityFileVersion(path)
                // Most fallback checks and duplicate notifications stop here,
                // before building file URLs or writing to the rollout index.
                if let version, let previous, previous.fileID == version.inode,
                   previous.size == version.size, previous.modified == version.modified { continue }
                let url = URL(fileURLWithPath: path, isDirectory: false)
                let next = version.flatMap {
                    Rollout.updated(at: url, version: $0, previous: previous, oldestRelevant: oldestRelevant)
                }
                rollouts[path] = next
                if previous?.modified != next?.modified,
                   (next == nil || !monitoredFiles.contains(url)) { refreshWatches = true }
            }
            if refreshWatches {
                let ordered = rollouts.sorted { $0.value.modified > $1.value.modified }
                monitoredFiles = Set(ordered.prefix(watchLimit).map {
                    URL(fileURLWithPath: $0.key, isDirectory: false)
                })
            }

            return rollouts.compactMap { path, rollout in
                guard let reading = rollout.interaction.reading,
                      isRelevant(reading, startedAt: startedAt, now: now) else { return nil }
                return AgentTaskActivity(
                    provider: .codex,
                    taskID: path,
                    state: reading.state,
                    updatedAt: reading.updatedAt,
                    completionGroupID: rollout.metadata.completionGroupID,
                    isSubagent: rollout.metadata.isSubagent)
            }
        }
    }

    private struct Rollout: Sendable {
        let fileID: UInt64
        var size: UInt64 = 0
        var modified = Date.distantPast
        var offset: UInt64 = 0
        var metadata = SessionMetadata.empty
        var interaction = Interaction()

        static func updated(
            at url: URL, version: ActivityFileVersion, previous: Rollout?, oldestRelevant: Date
        ) -> Rollout? {
            guard !version.isDirectory else { return nil }
            let (fileID, size, modified) = (version.inode, version.size, version.modified)
            var next = Rollout(fileID: fileID)
            if let previous, fileID == previous.fileID, size > previous.size { next = previous }
            // Only watch older conversations for a future append. Do not
            // read their historical contents just to register a vnode.
            if previous == nil, modified < oldestRelevant {
                next.size = size
                next.offset = size
                next.modified = modified
                return next
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return previous }
            defer { try? handle.close() }
            do {
                if next.metadata == .empty {
                    let header = try handle.read(upToCount: 256 * 1024) ?? Data()
                    let meta = sessionMetadata(data: header)
                    next.metadata = SessionMetadata(
                        completionGroupID: meta.completionGroupID,
                        isSubagent: meta.isSubagent)
                }

                // Bound I/O even when a tool writes a multi-megabyte result.
                // Keep the last valid state through oversized or partial records.
                let limit: UInt64 = 96 * 1024
                let budget = next.offset == 0 ? limit : 2 * limit
                let start = size - next.offset > budget ? size - limit : next.offset
                if next.offset > 0, start > next.offset {
                    // A resumed conversation can append task_started and a
                    // large attachment together. Don't skip the turn boundary.
                    try handle.seek(toOffset: next.offset)
                    let prefix = try handle.read(upToCount: Int(limit)) ?? Data()
                    _ = next.interaction.consume(prefix)
                }
                try handle.seek(toOffset: start)
                let chunk = try handle.read(upToCount: Int(size - start)) ?? Data()
                guard chunk.count == Int(size - start) else { return previous }
                next.offset = start + next.interaction.consume(chunk)
                if next.interaction.reading == nil, start > 0 {
                    // On cold start the last 96 KiB can lie entirely inside
                    // one tool response. Try one larger, still bounded window.
                    let fallback = size > 1024 * 1024 ? size - 1024 * 1024 : 0
                    try handle.seek(toOffset: fallback)
                    let data = try handle.read(upToCount: Int(size - fallback)) ?? Data()
                    next.offset = fallback + next.interaction.consume(data)
                }
                next.size = size
                next.modified = modified
                return next
            } catch {
                return previous
            }
        }
    }

    static func read(sessionsRoot: URL, startedAt: Date, now: Date) -> [AgentTaskActivity] {
        var index = Index()
        return index.read(sessionsRoot: sessionsRoot, startedAt: startedAt, now: now)
    }

    static func sessionMetadata(data: Data) -> (completionGroupID: String?, isSubagent: Bool) {
        guard let line = data.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: false).first,
              let root = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              root["type"] as? String == "session_meta",
              let payload = root["payload"] as? [String: Any] else {
            return (nil, false)
        }

        let subagent = (payload["source"] as? [String: Any])?["subagent"]
        let spawn = (subagent as? [String: Any])?["thread_spawn"] as? [String: Any]
        let parentThreadID = nonEmptyString(payload["parent_thread_id"])
            ?? nonEmptyString(spawn?["parent_thread_id"])
        let sessionID = nonEmptyString(payload["session_id"])
        let threadID = nonEmptyString(payload["thread_id"]) ?? nonEmptyString(payload["id"])
        let threadSource = (payload["thread_source"] as? String)?.lowercased()
        let isSubagent = threadSource == "subagent"
            || subagent != nil
            || (parentThreadID != nil && threadSource != "user")
        // Current rollouts give children their own id and the root's session_id.
        // Older logs may only identify the immediate parent.
        let sharedSession = isSubagent && threadID != nil && threadID != sessionID ? sessionID : nil
        let ownID = threadID ?? sessionID
        return (isSubagent ? sharedSession ?? parentThreadID ?? ownID : ownID, isSubagent)
    }

    static func classify(data: Data) -> AgentActivityReading? {
        var interaction = Interaction()
        _ = interaction.consume(data)
        return interaction.reading
    }

    private struct Interaction: Sendable {
        var interactionState: AgentInteractionState = .idle
        var updatedAt: Date?
        var isPlanTurn = false
        var awaitsPlanApproval = false
        var pendingInteractionCallIDs = Set<String>()

        var reading: AgentActivityReading? {
            guard let updatedAt else { return nil }
            return AgentActivityReading(provider: .codex, state: interactionState.sourceState, updatedAt: updatedAt)
        }

        mutating func consume(_ data: Data) -> UInt64 {
            for line in data.split(separator: 0x0A) {
                guard let root = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    // Replay a partially written final line on the next append.
                    if line.endIndex == data.endIndex { return UInt64(line.startIndex - data.startIndex) }
                    continue
                }
                guard let timestamp = date(root["timestamp"]) else { continue }
                apply(root, timestamp: timestamp)
            }
            return UInt64(data.count)
        }

        private mutating func apply(_ root: [String: Any], timestamp: Date) {
            let envelopeType = root["type"] as? String
            let payload = root["payload"] as? [String: Any] ?? [:]
            if envelopeType == "event_msg", let event = payload["type"] as? String {
                switch event {
                case "task_started":
                    isPlanTurn = payload["collaboration_mode_kind"] as? String == "plan"
                    awaitsPlanApproval = false
                    pendingInteractionCallIDs.removeAll()
                    interactionState = .running
                    updatedAt = timestamp
                case "token_count" where interactionState == .completed ||
                    (interactionState == .idle && updatedAt != nil):
                    // Usage bookkeeping can arrive after the terminal event.
                    break
                case "agent_reasoning", "agent_message", "token_count",
                     "patch_apply_begin", "web_search_begin", "mcp_tool_call_begin":
                    interactionState = pendingInteractionCallIDs.isEmpty && !awaitsPlanApproval
                        ? .running
                        : awaitsPlanApproval ? .awaitingPlanApproval : .awaitingToolResult
                    updatedAt = timestamp
                case "task_complete":
                    if awaitsPlanApproval {
                        interactionState = .awaitingPlanApproval
                    } else if !pendingInteractionCallIDs.isEmpty {
                        interactionState = .awaitingToolResult
                    } else {
                        interactionState = .completed
                    }
                    updatedAt = timestamp
                case "turn_aborted", "task_cancelled", "task_canceled":
                    pendingInteractionCallIDs.removeAll()
                    awaitsPlanApproval = false
                    interactionState = .idle
                    updatedAt = timestamp
                default:
                    break
                }
            } else if envelopeType == "response_item" {
                let itemType = payload["type"] as? String ?? ""
                let name = (payload["name"] as? String ?? payload["tool_name"] as? String ?? "").lowercased()
                let callID = payload["call_id"] as? String

                if itemType == "function_call", isUserInteractionTool(name) {
                    pendingInteractionCallIDs.insert(callID ?? "pending:\(timestamp.timeIntervalSince1970)")
                    interactionState = .awaitingToolResult
                    updatedAt = timestamp
                } else if itemType == "function_call_output", let callID {
                    pendingInteractionCallIDs.remove(callID)
                    interactionState = awaitsPlanApproval
                        ? .awaitingPlanApproval
                        : pendingInteractionCallIDs.isEmpty ? .running : .awaitingToolResult
                    updatedAt = timestamp
                } else if itemType == "message" {
                    let role = payload["role"] as? String
                    if role == "assistant", isPlanTurn, containsProposedPlan(payload) {
                        awaitsPlanApproval = true
                        interactionState = .awaitingPlanApproval
                        updatedAt = timestamp
                    } else if role == "user" {
                        awaitsPlanApproval = false
                        pendingInteractionCallIDs.removeAll()
                        interactionState = .running
                        updatedAt = timestamp
                    }
                } else if itemType.hasSuffix("_output") || itemType.contains("call") || itemType == "reasoning" {
                    interactionState = awaitsPlanApproval
                        ? .awaitingPlanApproval
                        : pendingInteractionCallIDs.isEmpty ? .running : .awaitingToolResult
                    updatedAt = timestamp
                }
                if payload["error"] != nil {
                    interactionState = .error
                    updatedAt = timestamp
                }
            }
        }
    }

    private static func isUserInteractionTool(_ name: String) -> Bool {
        name.contains("request_user_input")
            || name.contains("approval")
            || name.contains("ask_user")
    }

    private static func containsProposedPlan(_ payload: [String: Any]) -> Bool {
        let content = payload["content"] as? [[String: Any]] ?? []
        return content.contains { item in
            (item["text"] as? String)?.contains("<proposed_plan>") == true
        }
    }

    private static func isRelevant(_ reading: AgentActivityReading, startedAt: Date, now: Date) -> Bool {
        switch reading.state {
        case .thinking, .attention: return now.timeIntervalSince(reading.updatedAt) < 60 * 60
        case .completed: return reading.updatedAt >= startedAt
        case .error: return reading.updatedAt >= startedAt && now.timeIntervalSince(reading.updatedAt) < 30 * 60
        case .idle: return false
        }
    }

    static func monitorURLs(root: URL, now: Date) -> [URL] {
        var versions: [String: ActivityFileVersion] = [:]
        let files = recentRollouts(root: root, now: now, discovery: &versions)
        return monitorDirectories(root: root, now: now) + files.map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    static func monitorDirectories(root: URL, now: Date) -> [URL] {
        [root] + recentDayFolders(root: root, now: now)
    }

    private static func recentRollouts(
        root: URL, now: Date, discovery: inout [String: ActivityFileVersion]
    ) -> Set<String> {
        discovery = [:]
        guard let rootVersion = ActivityFileVersion(root.path),
              let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        discovery[root.path] = rootVersion
        var files: [(path: String, version: ActivityFileVersion)] = []
        while let url = enumerator.nextObject() as? URL {
            guard !Task.isCancelled else { return [] }
            let path = url.standardizedFileURL.path
            guard let version = ActivityFileVersion(path) else { continue }
            if version.isDirectory {
                discovery[path] = version
            } else if url.pathExtension == "jsonl" {
                files.append((path, version))
            }
        }

        // Conversation folders are dated by creation, not by the latest turn.
        let cutoff = now.addingTimeInterval(-3600)
        var paths = Set<String>()
        for file in files.sorted(by: { $0.version.modified > $1.version.modified }) {
            if paths.count < watchLimit || file.version.modified >= cutoff {
                paths.insert(file.path)
            } else {
                discovery[file.path] = file.version
            }
        }
        return paths
    }

    private static func recentDayFolders(root: URL, now: Date) -> [URL] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy/MM/dd"

        var folders: [URL] = []
        for offset in 0 ... 3 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let folder = root.appendingPathComponent(formatter.string(from: date), isDirectory: true)
            if FileManager.default.fileExists(atPath: folder.path) {
                folders.append(folder)
            }
        }
        return folders
    }

    private static func date(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        return parseActivityDate(string)
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty else { return nil }
        return value
    }
}

private func parseActivityDate(_ value: String) -> Date? {
    let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    if let date = try? fractional.parse(value) { return date }
    return try? Date.ISO8601FormatStyle().parse(value)
}
