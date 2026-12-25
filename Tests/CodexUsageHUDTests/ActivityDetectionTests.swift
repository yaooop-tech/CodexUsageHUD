import Foundation
import Testing
@testable import CodexUsageHUD

struct ActivityDetectionTests {
    private let now = Date()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)

    @Test func codexChangesRefreshOnlyAffectedLogsAndMergeWithoutLoss() async throws {
        let first = try rollout("first", events: [event("task_started")])
        defer { try? FileManager.default.removeItem(at: root) }
        let second = try rollout("second", events: [event("task_started")])
        let unrelated = root.appendingPathComponent("status.json")
        try Data(event("task_started").utf8).write(to: unrelated)
        let reader = AgentActivityReader(codexRoot: root)
        let start = now.addingTimeInterval(-60)
        let initial = await reader.scan(startedAt: start, changes: .all, now: now)
        #expect(initial.readings.count == 1)
        #expect(initial.readings[.codex]?.count == 2)
        #expect(initial.monitoredURLs?[first.standardizedFileURL] == .codex)
        #expect(initial.monitoredURLs?[second.standardizedFileURL] == .codex)
        #expect(initial.monitoredURLs?[unrelated.standardizedFileURL] == nil)

        try append(event("task_complete") + "\n", to: first)
        try append(event("task_complete") + "\n", to: second)
        var batch = ActivityChanges(codexFiles: [first])
        let partial = await reader.scan(startedAt: start, changes: batch, now: now)
        #expect(partial.readings[.codex]?.filter { $0.state == .completed }.count == 1)
        #expect(partial.readings[.codex]?.filter { $0.state == .thinking }.count == 1)
        #expect(partial.monitoredURLs == nil)

        batch.merge(.init(codexFiles: [second]))
        #expect(batch.codexFiles == [first, second])
        let merged = await reader.scan(startedAt: start, changes: batch, now: now)
        #expect(merged.readings[.codex]?.filter { $0.state == .completed }.count == 2)
        batch.merge(.all)
        batch.merge(.init(codexFiles: [second]))
        #expect(batch == .all)
    }

    @Test func mixedActivityOnlyUsesCompletionBadgeUntilAllTasksFinish() throws {
        let running = try rollout("first", events: [event("task_started")])
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try rollout("second", events: [event("task_complete")])
        _ = try rollout("third", events: [event("task_complete")])
        var index = CodexActivityReader.Index()
        var reducer = AgentActivityReducer(startedAt: now.addingTimeInterval(-60))

        let mixed = reducer.apply([.codex: read(&index)])
        #expect(mixed.primaryState == .thinking)
        #expect(mixed.thinkingCount == 1)
        #expect(mixed.unreadCompletionCount == 2)
        #expect(mixed.shouldShowCompletionBadge)

        try append(event("task_complete") + "\n", to: running)
        let finished = reducer.apply([.codex: read(&index, changed: [running])])
        #expect(finished.primaryState == .unread)
        #expect(finished.unreadCompletionCount == 3)
        #expect(!finished.shouldShowCompletionBadge)
        #expect(reducer.acknowledge(provider: .codex, at: now) == .empty)
    }

    @Test func progressUpdatesKeepTheHUDQuietButNewCompletionsAndErrorsRemainVisible() {
        func activity(_ state: AgentActivitySourceState, seconds: TimeInterval = 0) -> AgentTaskActivity {
            AgentTaskActivity(
                provider: .codex, taskID: "one", state: state, updatedAt: now.addingTimeInterval(seconds))
        }
        #expect(activity(.thinking).matchesDisplayedActivity(activity(.thinking, seconds: 1)))
        #expect(activity(.attention).matchesDisplayedActivity(activity(.attention, seconds: 1)))
        #expect(!activity(.thinking).matchesDisplayedActivity(activity(.attention)))
        #expect(!activity(.thinking).matchesDisplayedActivity(activity(.completed)))
        #expect(!activity(.completed).matchesDisplayedActivity(activity(.completed, seconds: 1)))
        #expect(!activity(.error).matchesDisplayedActivity(activity(.error, seconds: 1)))
    }

    @Test func periodicCheckFindsReopenedOldLogsAndNewDirectories() throws {
        let archived = try rollout("outside-watch-budget", events: [])
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-86_400)], ofItemAtPath: archived.path)
        for number in 0 ..< 128 {
            _ = try rollout("recent-\(number)", events: [])
        }
        var index = CodexActivityReader.Index()
        #expect(read(&index).isEmpty)
        #expect(!index.monitoredFiles.contains(archived))
        let start = now.addingTimeInterval(-60)
        try append(event("task_started") + "\n", to: archived)
        let resumed = index.read(sessionsRoot: root, startedAt: start, now: now, reuseInventory: true)
        #expect(resumed.first?.state == .thinking)
        // No directory changes. Simulate missing a vnode event on an open file.
        try append(event("turn_aborted") + "\n", to: archived)
        let aborted = index.read(sessionsRoot: root, startedAt: start, now: now, reuseInventory: true)
        #expect(aborted.isEmpty)
        try Data((event("task_complete") + "\n").utf8).write(to: archived, options: .atomic)
        let completed = index.read(sessionsRoot: root, startedAt: start, now: now, reuseInventory: true)
        #expect(completed.first?.state == .completed)
        let day = root.appendingPathComponent("new-day")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try Data(event("task_started").utf8).write(to: day.appendingPathComponent("new.jsonl"))
        let discovered = index.read(sessionsRoot: root, startedAt: start, now: now, reuseInventory: true)
        #expect(discovered.count == 2)
        #expect(discovered.contains { $0.state == .thinking })
    }

    @MainActor @Test func replacementRearmsCodexLog() async throws {
        let file = try rollout("root", events: [])
        defer { try? FileManager.default.removeItem(at: root) }
        let watchers = ActivityFileSources()
        defer { watchers.stop() }
        var inventories = 0
        for _ in 0 ..< 2 {
            watchers.update([file: .codex]) { if $0.requiresInventory { inventories += 1 } }
            let before = inventories
            try Data(event("task_started").utf8).write(to: file, options: .atomic)
            let deadline = ContinuousClock.now + .seconds(2)
            while inventories == before && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(inventories == before + 1)
        }
    }

    @MainActor @Test func monitorRestartsWithFreshStateAndNoStaleCallback() async throws {
        let file = try rollout("root", events: [event("task_started")])
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = AgentActivityMonitor(startedAt: now.addingTimeInterval(-60), codexRoot: root)
        defer { monitor.stop() }
        var previous: [AgentActivitySourceState] = []
        monitor.start { if let state = $0[.codex]?.first?.state { previous.append(state) } }
        let initialDeadline = ContinuousClock.now + .seconds(2)
        while previous.isEmpty && ContinuousClock.now < initialDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(previous == [.thinking])
        monitor.stop()
        #expect(!monitor.isRunning)

        try append(event("task_complete") + "\n", to: file)
        var resumed: [AgentActivitySourceState] = []
        monitor.start { if let state = $0[.codex]?.first?.state { resumed.append(state) } }
        let resumeDeadline = ContinuousClock.now + .seconds(2)
        while resumed.isEmpty && ContinuousClock.now < resumeDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(previous == [.thinking])
        #expect(resumed == [.completed])
    }

    @MainActor @Test func openWriterSignalsEveryStateBeforeClosing() async throws {
        let file = try rollout("root", events: [])
        defer { try? FileManager.default.removeItem(at: root) }
        // The conversation predates this HUD session and the normal one-hour
        // activity window. Reopening it must still trigger live notifications.
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-30 * 86_400)], ofItemAtPath: file.path)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.seekToEnd()

        var index = CodexActivityReader.Index()
        #expect(read(&index).isEmpty)
        #expect(index.monitoredFiles.contains { $0.path == file.standardizedFileURL.path })
        let watchers = ActivityFileSources()
        defer { watchers.stop() }
        var changes = 0
        var state: AgentActivitySourceState?
        let urls = Dictionary(uniqueKeysWithValues: index.monitoredFiles.map { ($0, UsageProvider.codex) })
        watchers.update(urls) { changeset in
            state = read(&index, changed: changeset.codexFiles).first?.state
            changes += 1
        }
        for (kind, expected) in [("task_started", AgentActivitySourceState.thinking), ("task_complete", .completed)] {
            let previous = changes
            try writer.write(contentsOf: Data((event(kind) + "\n").utf8))
            let deadline = ContinuousClock.now + .seconds(2)
            while (changes == previous || state != expected) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(changes > previous)
            #expect(state == expected)
        }
    }

    @Test func partialAndLargeOutputsDoNotFlickerOrMissCompletion() throws {
        let file = try rollout("root", events: [event("task_started")])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = CodexActivityReader.Index()
        #expect(read(&index).first?.state == .thinking)

        let completion = event("task_complete")
        let split = completion.index(completion.startIndex, offsetBy: 28)
        try append(largeOutput + "\n" + completion[..<split], to: file)
        #expect(read(&index, changed: [file]).first?.state == .thinking)
        try append(String(completion[split...]) + "\n", to: file)
        #expect(read(&index, changed: [file]).first?.state == .completed)
        #expect(read(&index).first?.state == .completed)
    }

    @Test func coldStartFindsTaskBehindLargeToolOutput() throws {
        _ = try rollout("root", events: [event("task_started"), largeOutput])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = CodexActivityReader.Index()
        #expect(read(&index).first?.state == .thinking)
        #expect(index.read(
            sessionsRoot: root, changedFiles: [],
            startedAt: now.addingTimeInterval(-60), now: now.addingTimeInterval(3_601)).isEmpty)
    }

    @Test func aResumedTaskAndLargeOutputInTheSameBatchRemainVisible() throws {
        let file = try rollout("root", events: [event("task_complete")])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = CodexActivityReader.Index()
        #expect(read(&index).first?.state == .completed)
        try append(event("task_started") + "\n" + largeOutput + "\n", to: file)
        #expect(read(&index, changed: [file]).first?.state == .thinking)
    }

    @Test func incrementalUpdatesKeepSiblingsAndWaitForTheLastNestedChild() throws {
        let parent = try rollout("root", events: [event("task_started")])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = CodexActivityReader.Index()
        var reducer = AgentActivityReducer(startedAt: now.addingTimeInterval(-60))
        #expect(reducer.apply([.codex: read(&index)]).thinkingCount == 1)

        let child = try rollout("child", parent: "root", events: [event("task_started")])
        let nested = try rollout("nested", parent: "child", events: [event("task_started")])
        let all = read(&index, changed: [child, nested])
        #expect(Set(all.map(\.completionGroupID)) == ["root"])
        #expect(all.filter(\.isSubagent).count == 2)
        #expect(reducer.apply([.codex: all]).thinkingCount == 3)

        let complete = event("task_complete") + "\n"
        try append(complete, to: parent)
        try append(complete, to: child)
        let pending = reducer.apply([.codex: read(&index, changed: [parent, child])])
        #expect(pending.thinkingCount == 1)
        #expect(pending.unreadCompletionCount == 0)
        try append(complete, to: nested)
        let done = reducer.apply([.codex: read(&index, changed: [nested])])
        #expect(done.thinkingCount == 0)
        #expect(done.unreadCompletionCount == 1)
        try FileManager.default.removeItem(at: nested)
        #expect(read(&index, changed: [nested]).count == 2)
    }

    @Test func terminalStatesSurviveLateTokenCounts() throws {
        for terminal in ["task_complete", "turn_aborted"] {
            let log = [event("task_started"), event(terminal), event("token_count")].joined(separator: "\n")
            let result = try #require(CodexActivityReader.classify(data: Data(log.utf8)))
            #expect(result.state == (terminal == "task_complete" ? .completed : .idle))
        }
    }

    @Test func pendingInputSurvivesLargeOutputAndResolvesByCallID() throws {
        let request = response(#""type":"function_call","name":"request_user_input","call_id":"1""#)
        let file = try rollout("root", events: [event("task_started"), request])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = CodexActivityReader.Index()
        #expect(read(&index).first?.state == .attention)
        try append(largeOutput + "\n" + event("token_count") + "\n", to: file)
        #expect(read(&index, changed: [file]).first?.state == .attention)
        try append(response(#""type":"function_call_output","call_id":"1""#) + "\n", to: file)
        #expect(read(&index, changed: [file]).first?.state == .thinking)
        try append(event("turn_aborted") + "\n", to: file)
        #expect(read(&index, changed: [file]).isEmpty)
    }

    private func read(
        _ index: inout CodexActivityReader.Index,
        changed: Set<URL>? = nil
    ) -> [AgentTaskActivity] {
        index.read(sessionsRoot: root, changedFiles: changed, startedAt: now.addingTimeInterval(-60), now: now)
    }

    private func event(_ type: String) -> String {
        #"{"timestamp":"\#(now.ISO8601Format())","type":"event_msg","payload":{"type":"\#(type)"}}"#
    }

    private func response(_ payload: String) -> String {
        #"{"timestamp":"\#(now.ISO8601Format())","type":"response_item","payload":{\#(payload)}}"#
    }

    private var largeOutput: String {
        response(#""type":"custom_tool_call_output","output":"\#(String(repeating: "x", count: 300_000))""#)
    }

    private func rollout(_ id: String, parent: String? = nil, events: [String]) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(id + ".jsonl")
        let source = parent.map { #","thread_source":"subagent","parent_thread_id":"\#($0)""# } ?? ""
        let metadata = #"{"type":"session_meta","payload":{"session_id":"root","id":"\#(id)"\#(source)}}"#
        let lines = ([metadata] + events + [""]).joined(separator: "\n")
        try Data(lines.utf8).write(to: file)
        return file
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
}
