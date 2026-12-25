import AppKit
import Foundation
import Testing
@testable import CodexUsageHUD

struct AgentActivityTests {
    @Test func activityReloadGateDoesNotResetPendingScanDuringContinuousFileEvents() {
        var gate = ActivityReloadGate()

        let firstSchedule = gate.schedule()
        #expect(firstSchedule)
        for _ in 0 ..< 100 {
            let repeatedSchedule = gate.schedule()
            #expect(!repeatedSchedule)
        }
        gate.didFire()
        #expect(gate.isReloading)
        let shouldNotFollowUp = gate.didFinishReload()
        #expect(!shouldNotFollowUp)
        #expect(!gate.isReloading)
    }

    @Test func activityReloadGateCoalescesEventsDuringScanIntoOneFollowUp() {
        var gate = ActivityReloadGate()

        let firstSchedule = gate.schedule()
        #expect(firstSchedule)
        gate.didFire()
        for _ in 0 ..< 100 {
            let shouldNotSchedule = gate.schedule()
            #expect(!shouldNotSchedule)
        }
        let shouldFollowUp = gate.didFinishReload()
        #expect(shouldFollowUp)
        let shouldNotFollowUpTwice = gate.didFinishReload()
        #expect(!shouldNotFollowUpTwice)

        let followUpSchedule = gate.schedule()
        #expect(followUpSchedule)
        for _ in 0 ..< 100 {
            let shouldNotReschedule = gate.schedule()
            #expect(!shouldNotReschedule)
        }
        gate.didFire()
        let shouldNotScheduleAnother = gate.didFinishReload()
        #expect(!shouldNotScheduleAnother)

        gate.reset()
        let scheduleAfterReset = gate.schedule()
        #expect(scheduleAfterReset)
    }

    @Test func codexClassifiesThinkingAttentionCompletionAbortAndError() throws {
        let thinking = try #require(CodexActivityReader.classify(data: lines([
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            event("2026-07-18T13:00:01.000Z", type: "agent_reasoning"),
        ])))
        #expect(thinking.state == .thinking)

        let attention = try #require(CodexActivityReader.classify(data: lines([
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            response("2026-07-18T13:00:02.000Z", type: "function_call", name: "request_user_input"),
        ])))
        #expect(attention.state == .attention)

        let completed = try #require(CodexActivityReader.classify(data: lines([
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            event("2026-07-18T13:00:03.000Z", type: "task_complete"),
        ])))
        #expect(completed.state == .completed)

        let aborted = try #require(CodexActivityReader.classify(data: lines([
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            event("2026-07-18T13:00:04.000Z", type: "turn_aborted"),
        ])))
        #expect(aborted.state == .idle)

        let failed = try #require(CodexActivityReader.classify(data: lines([
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            responseError("2026-07-18T13:00:05.000Z"),
        ])))
        #expect(failed.state == .error)
    }


    @Test func codexCompletionWaitsForEachTaskWindowToFinish() {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        var reducer = AgentActivityReducer(startedAt: startedAt)
        let windowID = "window-1"

        let subagentOnly = reducer.apply([
            .codex: [task(
                .codex,
                "child",
                .completed,
                startedAt.addingTimeInterval(1),
                groupID: windowID,
                isSubagent: true)],
        ])
        #expect(subagentOnly.primaryState == .idle)
        #expect(subagentOnly.unreadCompletionCount == 0)

        let rootStillRunning = reducer.apply([
            .codex: [
                task(.codex, "root", .thinking, startedAt.addingTimeInterval(2), groupID: windowID),
                task(.codex, "child", .completed, startedAt.addingTimeInterval(1), groupID: windowID, isSubagent: true),
            ],
        ])
        #expect(rootStillRunning.primaryState == .thinking)
        #expect(rootStillRunning.unreadCompletionCount == 0)

        let completedWindow = reducer.apply([
            .codex: [
                task(.codex, "root", .completed, startedAt.addingTimeInterval(3), groupID: windowID),
                task(.codex, "child", .completed, startedAt.addingTimeInterval(1), groupID: windowID, isSubagent: true),
            ],
        ])
        #expect(completedWindow.primaryState == .unread)
        #expect(completedWindow.unreadCompletionCount == 1)
        #expect(!completedWindow.shouldShowCompletionBadge)
        #expect(TaskCompletionAlert.shouldPlay(previous: rootStillRunning, current: completedWindow))
        #expect(!TaskCompletionAlert.shouldPlay(previous: completedWindow, current: completedWindow))
    }

    @Test func disappearingChildLogDoesNotDuplicateAnUnreadRootTurn() {
        let start = Date(timeIntervalSince1970: 1_500)
        var reducer = AgentActivityReducer(startedAt: start)
        let root = task(.codex, "root", .completed, start.addingTimeInterval(1), groupID: "one")
        let child = task(.codex, "child", .completed, start.addingTimeInterval(3), groupID: "one", isSubagent: true)
        let both = reducer.apply([.codex: [root, child]])
        #expect(both.unreadCompletionCount == 1)
        let afterRemoval = reducer.apply([.codex: [root]])
        #expect(afterRemoval.unreadCompletionCount == 1)
        #expect(!TaskCompletionAlert.shouldPlay(previous: both, current: afterRemoval))
        #expect(reducer.apply([.codex: [root, child]]).unreadCompletionCount == 1)
        #expect(reducer.acknowledge(provider: .codex, at: start.addingTimeInterval(4)).unreadCompletionCount == 0)
        #expect(reducer.apply([.codex: [root]]).unreadCompletionCount == 0)
        let next = task(.codex, "root", .completed, start.addingTimeInterval(5), groupID: "one")
        #expect(reducer.apply([.codex: [next]]).unreadCompletionCount == 1)

        var duringWork = AgentActivityReducer(startedAt: start)
        _ = duringWork.acknowledge(provider: .codex, at: start.addingTimeInterval(2))
        #expect(duringWork.apply([.codex: [root, child]]).unreadCompletionCount == 1)
    }

    @Test func reducerKeepsCompletionIndependentFromDominantActiveState() {
        let startedAt = Date(timeIntervalSince1970: 2_000)
        var reducer = AgentActivityReducer(startedAt: startedAt)
        let activities: [UsageProvider: [AgentTaskActivity]] = [
            .codex: [
                task(.codex, "running", .thinking, startedAt.addingTimeInterval(1)),
                task(.codex, "done", .completed, startedAt.addingTimeInterval(2)),
                task(.codex, "question", .attention, startedAt.addingTimeInterval(3)),
            ]
        ]

        let first = reducer.apply(activities)
        #expect(first.primaryState == .attention)
        #expect(first.thinkingCount == 1)
        #expect(first.attentionCount == 1)
        #expect(first.unreadCompletionCount == 1)
        #expect(first.shouldShowCompletionBadge)
        #expect(reducer.apply(activities).unreadCompletionCount == 1)

        let withError = reducer.apply(activities.merging([
            .codex: [task(.codex, "failed", .error, startedAt.addingTimeInterval(4))],
        ]) { old, new in old + new })
        #expect(withError.primaryState == .error)
        #expect(withError.unreadCompletionCount == 1)
    }

    @Test func reducerAcknowledgesCompletionsAndUsesActivationWatermark() {
        let startedAt = Date(timeIntervalSince1970: 3_000)
        var reducer = AgentActivityReducer(startedAt: startedAt)
        let completions: [UsageProvider: [AgentTaskActivity]] = [
            .codex: [task(.codex, "first", .completed, startedAt.addingTimeInterval(2)),
                     task(.codex, "second", .completed, startedAt.addingTimeInterval(3))]
        ]

        #expect(reducer.apply(completions).unreadCompletionCount == 2)
        let afterCodexActivation = reducer.acknowledge(provider: .codex, at: startedAt.addingTimeInterval(4))
        #expect(afterCodexActivation.unreadCompletionCount == 0)

        let foregroundCompletion = reducer.apply([
            .codex: [task(.codex, "completed-while-frontmost", .completed, startedAt.addingTimeInterval(5))],
        ])
        #expect(foregroundCompletion.unreadCompletionCount == 1)

        let afterReturning = reducer.acknowledge(provider: .codex, at: startedAt.addingTimeInterval(6))
        #expect(afterReturning.unreadCompletionCount == 0)

        _ = reducer.acknowledge(provider: .codex, at: startedAt.addingTimeInterval(8))
        let discoveredAfterActivation = reducer.apply([
            .codex: [task(.codex, "polled-late", .completed, startedAt.addingTimeInterval(7))],
        ])
        #expect(discoveredAfterActivation.providerSummaries[.codex]?.unreadCompletionCount == 0)
    }

    @Test func reducerAcknowledgesExistingErrorsButShowsLaterErrors() {
        let startedAt = Date(timeIntervalSince1970: 3_500)
        var reducer = AgentActivityReducer(startedAt: startedAt)
        let firstError = task(.codex, "failed", .error, startedAt.addingTimeInterval(1))

        #expect(reducer.apply([.codex: [firstError]]).primaryState == .error)
        #expect(reducer.acknowledge(provider: .codex, at: startedAt.addingTimeInterval(2)).primaryState == .idle)
        #expect(reducer.apply([.codex: [firstError]]).primaryState == .idle)

        let laterError = task(.codex, "failed-again", .error, startedAt.addingTimeInterval(3))
        #expect(reducer.apply([.codex: [firstError, laterError]]).primaryState == .error)
    }

    @Test func codexReaderReturnsConcurrentRollouts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let day = root.appendingPathComponent("2026/07/18", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = try #require(parse("2026-07-18T13:00:10.000Z"))
        let taskWindowID = "root-task"
        let running = day.appendingPathComponent("running.jsonl")
        let completed = day.appendingPathComponent("completed.jsonl")
        try write(lines([
            sessionMeta(sessionID: taskWindowID),
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            event("2026-07-18T13:00:01.000Z", type: "agent_reasoning"),
        ]), to: running, date: now)
        try write(lines([
            sessionMeta(sessionID: taskWindowID, parentThreadID: taskWindowID, threadSource: "subagent"),
            event("2026-07-18T13:00:00.000Z", type: "task_started"),
            event("2026-07-18T13:00:02.000Z", type: "task_complete"),
        ]), to: completed, date: now)

        let activities = CodexActivityReader.read(sessionsRoot: root, startedAt: now.addingTimeInterval(-20), now: now)
        let states = Dictionary(uniqueKeysWithValues: activities.map { ($0.taskID, $0.state) })
        #expect(states[running.path] == .thinking)
        #expect(states[completed.path] == .completed)
        let rootTask = try #require(activities.first { $0.taskID == running.path })
        let childTask = try #require(activities.first { $0.taskID == completed.path })
        #expect(rootTask.completionGroupID == taskWindowID)
        #expect(!rootTask.isSubagent)
        #expect(childTask.completionGroupID == taskWindowID)
        #expect(childTask.isSubagent)
    }

    @Test func codexReaderFindsActiveSessionInItsOriginalOlderDateFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let originalDay = root.appendingPathComponent("2026/10/10", isDirectory: true)
        try FileManager.default.createDirectory(at: originalDay, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = try #require(parse("2026-10-14T13:00:10.000Z"))
        let session = originalDay.appendingPathComponent("long-lived-thread.jsonl")
        try write(lines([
            sessionMeta(sessionID: "long-lived-thread"),
            event("2026-10-14T13:00:00.000Z", type: "task_started"),
            event("2026-10-14T13:00:01.000Z", type: "agent_reasoning"),
        ]), to: session, date: now.addingTimeInterval(-1))

        let activities = CodexActivityReader.read(
            sessionsRoot: root,
            startedAt: now.addingTimeInterval(-60),
            now: now)
        let monitored = CodexActivityReader.monitorURLs(root: root, now: now)

        #expect(activities.first(where: { $0.taskID == session.path })?.state == .thinking)
        #expect(monitored.contains(where: {
            $0.resolvingSymlinksInPath().path == session.resolvingSymlinksInPath().path
        }))
    }

    @Test func codexSessionMetadataGroupsSubagentsWithTheirRootTask() {
        let root = CodexActivityReader.sessionMetadata(data: Data(#"{"type":"session_meta","payload":{"session_id":"root-task","thread_source":"user"}}"#.utf8))
        #expect(root.completionGroupID == "root-task")
        #expect(!root.isSubagent)

        let subagent = CodexActivityReader.sessionMetadata(data: Data(#"{"type":"session_meta","payload":{"session_id":"root-task","parent_thread_id":"root-task","thread_source":"subagent","source":{"subagent":{"other":"guardian"}}}}"#.utf8))
        #expect(subagent.completionGroupID == "root-task")
        #expect(subagent.isSubagent)
    }

    @Test func planCompletionWaitsForImplementationApprovalUntilNextTurn() throws {
        let awaitingApproval = try #require(CodexActivityReader.classify(data: lines([
            taskStarted("2026-07-18T13:00:00.000Z", mode: "plan"),
            proposedPlan("2026-07-18T13:00:01.000Z"),
            event("2026-07-18T13:00:02.000Z", type: "task_complete"),
        ])))
        #expect(awaitingApproval.state == .attention)

        let implementationStarted = try #require(CodexActivityReader.classify(data: lines([
            taskStarted("2026-07-18T13:00:00.000Z", mode: "plan"),
            proposedPlan("2026-07-18T13:00:01.000Z"),
            event("2026-07-18T13:00:02.000Z", type: "task_complete"),
            taskStarted("2026-07-18T13:00:03.000Z", mode: nil),
        ])))
        #expect(implementationStarted.state == .thinking)
    }

    @Test func pendingUserInputIsNotOverwrittenByTaskCompletion() throws {
        let pending = try #require(CodexActivityReader.classify(data: lines([
            taskStarted("2026-07-18T13:00:00.000Z", mode: nil),
            functionCall("2026-07-18T13:00:01.000Z", name: "request_user_input", callID: "call-1"),
            event("2026-07-18T13:00:02.000Z", type: "task_complete"),
        ])))
        #expect(pending.state == .attention)

        let resolved = try #require(CodexActivityReader.classify(data: lines([
            taskStarted("2026-07-18T13:00:00.000Z", mode: nil),
            functionCall("2026-07-18T13:00:01.000Z", name: "request_user_input", callID: "call-1"),
            functionCallOutput("2026-07-18T13:00:02.000Z", callID: "call-1"),
            event("2026-07-18T13:00:03.000Z", type: "task_complete"),
        ])))
        #expect(resolved.state == .completed)
    }

    @Test func activityPhasesSelectTheSameThemeInBothLayouts() {
        #expect(ActivityVisualTheme(state: .idle) == nil)
        #expect(ActivityVisualTheme(state: .thinking) == .thinking)
        #expect(ActivityVisualTheme(state: .attention) == .attention)
        #expect(ActivityVisualTheme(state: .error) == .error)
        #expect(ActivityVisualTheme(state: .unread) == .completion)
    }

    @Test func activityLabelsCoverBothLanguages() {
        #expect(AgentActivityState.unread.label(language: .english) == "Unread")
        #expect(AgentActivityState.thinking.label(language: .english) == "Thinking")
        #expect(AgentActivityState.attention.label(language: .english) == "Input")
        #expect(AgentActivityState.thinking.label(language: .chinese) == "思考中")
        #expect(AgentActivityState.attention.label(language: .chinese) == "需要确认")
        #expect(AgentActivityState.error.label(language: .english) == "Error")
    }

    @Test func aSingleResultAndCombinedStateNeverDuplicateTheCount() {
        for theme in [ActivityVisualTheme.completion, .thinking, .attention, .error] {
            for count in [1, 2, 9, 10, 99, 122] {
                let view = RailActivityPresentation(theme: theme, unread: count)
                let numbers = [view.centerCount, view.badge].compactMap { $0 }
                #expect(numbers == [count > 99 ? "99+" : String(count)])
            }
        }
    }

    @Test func activeThemesHaveDistinctSpinningColors() {
        for light in [false, true] {
            let colors = [ActivityVisualTheme.thinking, .attention, .error, .completion]
                .map { $0.ringColors(light: light).head }
            for i in colors.indices {
                for j in colors.indices where i != j { #expect(colors[i] != colors[j]) }
            }
        }
    }

    @Test func retiringStylePreferencePreservesOtherAppearanceAndPlacementSettings() throws {
        let name = "CodexUsageHUDTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("light", forKey: DefaultsKey.theme)
        defaults.set("chinese", forKey: DefaultsKey.language)
        defaults.set(215, forKey: DefaultsKey.railMidY)
        defaults.set("left", forKey: DefaultsKey.snapEdge)
        for oldStyle in ["classic", "compact"] {
            defaults.set(oldStyle, forKey: "appearance.rail.style")
            AppPreferencesMigration.apply(to: defaults)
            #expect(defaults.object(forKey: "appearance.rail.style") == nil)
            #expect(defaults.string(forKey: DefaultsKey.theme) == "light")
            #expect(defaults.string(forKey: DefaultsKey.language) == "chinese")
            #expect(defaults.integer(forKey: DefaultsKey.railMidY) == 215)
            #expect(defaults.string(forKey: DefaultsKey.snapEdge) == "left")
        }
    }

    @Test func retiredActivityEffectPreferenceIsCleared() throws {
        #expect(L10n.text(.restoreSevenDaysCompact, language: .chinese) == "近7日")
        #expect(L10n.text(.restoreSevenDaysCompact, language: .english) == "7D")

        let suiteName = "CodexUsageHUDTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("pulsingLight", forKey: "appearance.activity.effect")
        AppPreferencesMigration.apply(to: defaults)
        #expect(defaults.object(forKey: "appearance.activity.effect") == nil)
    }

    @Test func tokenUsageTrendKeepsHistoryAndCalculatesRecentSevenDaySummary() {
        let buckets = (1 ... 9).reversed().map { day in
            AccountTokenUsageDailyBucket(
                startDate: String(format: "2026-07-%02d", day),
                tokens: Int64(day * 100))
        }
        let trend = TokenUsageTrend(
            buckets: buckets,
            referenceDate: ISO8601DateFormatter().date(from: "2026-07-10T12:00:00Z")!)

        #expect(trend.points.count == 9)
        #expect(trend.points.first?.sourceDate == "2026-07-01")
        #expect(trend.points.last?.sourceDate == "2026-07-09")
        #expect(trend.total == 4_200)
        #expect(trend.dailyAverage == 600)
        #expect(trend.peakPoint?.tokens == 900)
        #expect(trend.canDrawChart)
    }

    @Test func tokenChartViewportZoomsPansClampsAndResets() {
        let buckets = (1 ... 20).map { day in
            AccountTokenUsageDailyBucket(
                startDate: String(format: "2026-07-%02d", day),
                tokens: Int64(day * 100))
        }
        let trend = TokenUsageTrend(
            buckets: buckets,
            referenceDate: ISO8601DateFormatter().date(from: "2026-07-21T12:00:00Z")!)
        var viewport = TokenChartViewport(trend: trend)

        #expect(viewport.visibleDays == 7)
        #expect(viewport.isDefault)

        viewport.zoom(scale: 2, anchorFraction: 0.5)
        #expect(viewport.visibleDays == 3.5)
        #expect(!viewport.isDefault)

        let zoomedLeading = viewport.leadingDate
        viewport.pan(from: zoomedLeading, translation: 1000, plotWidth: 100)
        #expect(viewport.leadingDate == viewport.firstDate)

        viewport.zoom(scale: 0.01, anchorFraction: 0.5)
        #expect(viewport.visibleDays == 20)
        #expect(viewport.leadingDate == viewport.firstDate)

        viewport.reset()
        #expect(viewport.visibleDays == 7)
        #expect(viewport.isDefault)

        let renderWindow = TokenChartRenderWindow(
            points: trend.points,
            leadingDate: viewport.leadingDate,
            trailingDate: viewport.trailingDate)
        #expect(renderWindow.yDomain.lowerBound < 0)
        #expect(renderWindow.yDomain.upperBound > 2_000)
    }

    @Test func tokenChartPresetRangesAlignToLatestAvailableDay() {
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let endDate = formatter.date(from: "2026-07-28")!
        let buckets = (0 ..< 200).map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: endDate)!
            return AccountTokenUsageDailyBucket(
                startDate: formatter.string(from: date),
                tokens: Int64(offset))
        }
        let trend = TokenUsageTrend(
            buckets: buckets,
            referenceDate: calendar.date(byAdding: .day, value: 1, to: endDate)!)
        var viewport = TokenChartViewport(trend: trend)

        viewport.select(.oneMonth)
        let oneMonthStart = calendar.date(byAdding: .month, value: -1, to: viewport.lastDate)!
        let oneMonthDays = calendar.dateComponents(
            [.day],
            from: oneMonthStart,
            to: viewport.lastDate).day! + 1
        #expect(viewport.visibleDays == Double(oneMonthDays))
        #expect(viewport.matches(.oneMonth))
        #expect(abs(viewport.trailingDate.timeIntervalSince(viewport.lastDate)) < 1)

        viewport.select(.sixMonths)
        let sixMonthStart = calendar.date(byAdding: .month, value: -6, to: viewport.lastDate)!
        let sixMonthDays = calendar.dateComponents(
            [.day],
            from: sixMonthStart,
            to: viewport.lastDate).day! + 1
        #expect(viewport.visibleDays == Double(sixMonthDays))
        #expect(viewport.matches(.sixMonths))

        viewport.select(.all)
        #expect(viewport.visibleDays == 200)
        #expect(viewport.leadingDate == viewport.firstDate)
        viewport.select(.yearToDate)
        let year = calendar.component(.year, from: viewport.lastDate)
        let yearStart = calendar.date(
            from: DateComponents(year: year, month: 1, day: 1))!
        let yearToDateDays = calendar.dateComponents(
            [.day],
            from: yearStart,
            to: viewport.lastDate).day! + 1
        #expect(viewport.visibleDays == min(200, Double(yearToDateDays)))
        #expect(TokenChartRange.displayOrder == [
            .all,
            .yearToDate,
            .sixMonths,
            .oneMonth,
            .sevenDays,
        ])
        #expect(TokenChartRange.oneMonth.label(language: .chinese) == "1月")
        #expect(TokenChartRange.yearToDate.label(language: .chinese) == "YTD")
    }

    @Test func collapsedWindowRestoresSavedBottomRailPosition() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let railHeight: CGFloat = 230
        let savedBottomMidY = visible.minY + railHeight / 2
        let expandedWindowMidY = visible.minY + 430 / 2

        let restored = HUDWindowPlacement.collapsedRailMidY(
            savedRailMidY: savedBottomMidY,
            currentWindowMidY: expandedWindowMidY,
            visibleFrame: visible,
            railHeight: railHeight)

        #expect(restored == savedBottomMidY)
        #expect(restored < expandedWindowMidY)
    }

    @Test func hudWindowMotionRespondsToDistanceAndReduceMotion() {
        let collapse = HUDWindowMotion.duration(isCollapsed: true, reducesMotion: false)
        let expand = HUDWindowMotion.duration(isCollapsed: false, reducesMotion: false)
        let near = HUDWindowMotion.snapDuration(distance: 8, reducesMotion: false)
        let far = HUDWindowMotion.snapDuration(distance: 1_200, reducesMotion: false)
        #expect(collapse > 0 && collapse < expand)
        #expect(expand <= 0.32)
        #expect(near > 0 && near < far && far <= 0.32)
        #expect(HUDWindowMotion.duration(isCollapsed: true, reducesMotion: true) == 0)
        #expect(HUDWindowMotion.duration(isCollapsed: false, reducesMotion: true) == 0)
        #expect(HUDWindowMotion.snapDuration(distance: 100, reducesMotion: true) == 0)
    }

    @Test func hudWindowDragMapsSwiftUICoordinatesToScreenOrigin() {
        let movedOrigin = HUDWindowPlacement.originAfterDrag(
            startOrigin: CGPoint(x: 120, y: 240),
            translation: CGSize(width: 36, height: -52))

        #expect(movedOrigin == CGPoint(x: 156, y: 292))
    }

    @Test func hudWindowHorizontalResizeKeepsAttachedEdgeStationary() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let insets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        let collapsedWidth: CGFloat = 68
        let expandedWidth: CGFloat = 364

        let leftCollapsedX = HUDWindowPlacement.anchoredX(
            edge: .left,
            width: collapsedWidth,
            visibleFrame: visible,
            contentInsets: insets)
        let leftExpandedX = HUDWindowPlacement.anchoredX(
            edge: .left,
            width: expandedWidth,
            visibleFrame: visible,
            contentInsets: insets)
        #expect(leftCollapsedX == leftExpandedX)

        let rightCollapsedX = HUDWindowPlacement.anchoredX(
            edge: .right,
            width: collapsedWidth,
            visibleFrame: visible,
            contentInsets: insets)
        let rightExpandedX = HUDWindowPlacement.anchoredX(
            edge: .right,
            width: expandedWidth,
            visibleFrame: visible,
            contentInsets: insets)
        #expect(rightCollapsedX + collapsedWidth == rightExpandedX + expandedWidth)
    }

    @Test func hudWindowTransitionPreservesBothFramesAtEitherScreenEdge() {
        let visible = CGRect(x: -1440, y: -700, width: 1440, height: 900)
        for edge in [HUDSnapEdge.left, .right] {
            let rail = HUDWindowPlacement.frame(
                size: CGSize(width: 48, height: 228), edge: edge, midY: -560, visible: visible)
            let detail = HUDWindowPlacement.frame(
                size: CGSize(width: 360, height: 430), edge: edge, midY: rail.midY, visible: visible)
            let canvas = rail.union(detail)
            let start = HUDWindowPlacement.contentRect(window: rail, canvas: canvas, shoulder: HUDPanelConfiguration.railShoulder)
            let end = HUDWindowPlacement.contentRect(window: detail, canvas: canvas, shoulder: 0)
            #expect(start.size == CGSize(width: 48, height: 180))
            #expect(end.size == detail.size)
            #expect(start.minX + canvas.minX == rail.minX)
            #expect(canvas.maxY - start.midY == rail.midY)
            #expect(edge == .left ? start.minX == end.minX : start.maxX == end.maxX)
            #expect(visible.contains(canvas))
        }
    }

    @Test func tokenChartInteractionPolicySeparatesTrackpadAndMouseInput() {
        #expect(TokenChartInteractionPolicy.scroll(
            precise: true,
            deltaX: 12,
            deltaY: 1) == .pan(12))
        #expect(TokenChartInteractionPolicy.scroll(
            precise: true,
            deltaX: 0,
            deltaY: 12) == .passThrough)
        let mouse = TokenChartInteractionPolicy.scroll(
            precise: false,
            deltaX: 0,
            deltaY: 2)
        guard case .zoom(let scale) = mouse else {
            Issue.record("Mouse wheel should zoom")
            return
        }
        #expect(scale > 1)
    }

    @Test func tokenChartMagnificationUsesIncrementalNativeGestureDeltas() {
        #expect(TokenChartMagnificationPolicy.scale(for: 0.2) == 1.2)
        #expect(TokenChartMagnificationPolicy.scale(for: -0.2) == 0.8)
        #expect(TokenChartMagnificationPolicy.scale(for: 2) == 1.25)
        #expect(TokenChartMagnificationPolicy.scale(for: -2) == 0.75)
    }

    @MainActor
    @Test func tokenChartInputLifecycleReinstallsOneMagnificationRecognizer() throws {
        let view = TokenChartInputView(frame: NSRect(x: 0, y: 0, width: 320, height: 90))
        let initial = try #require(view.magnificationRecognizerForTesting)
        #expect(view.gestureRecognizers.count == 1)

        view.reinstallMagnificationRecognizer()
        let reinstalled = try #require(view.magnificationRecognizerForTesting)
        #expect(view.gestureRecognizers.count == 1)
        #expect(initial !== reinstalled)

        view.invalidateInputLifecycle()
        #expect(view.gestureRecognizers.isEmpty)
        #expect(view.magnificationRecognizerForTesting == nil)
    }

    @Test func tokenChartRenderWindowClipsOutsidePointsAndInterpolatesBoundaries() throws {
        let buckets = (1 ... 10).map { day in
            AccountTokenUsageDailyBucket(
                startDate: String(format: "2026-07-%02d", day),
                tokens: day == 10 ? 1_000_000 : Int64(day * 100))
        }
        let trend = TokenUsageTrend(
            buckets: buckets,
            referenceDate: ISO8601DateFormatter().date(from: "2026-07-11T12:00:00Z")!)
        let third = try #require(trend.points.first { $0.sourceDate == "2026-07-03" })
        let eighth = try #require(trend.points.first { $0.sourceDate == "2026-07-08" })
        let exact = TokenChartRenderWindow(
            points: trend.points,
            leadingDate: third.date,
            trailingDate: eighth.date)

        #expect(exact.points.first?.date == third.date)
        #expect(exact.points.last?.date == eighth.date)
        #expect(exact.points.allSatisfy { $0.date >= third.date && $0.date <= eighth.date })
        #expect(exact.points.map(\.tokens).max() == 800)
        #expect(exact.yDomain.upperBound > 800)
        #expect(exact.yDomain.upperBound < 1_000_000)

        let fractionalLeading = third.date.addingTimeInterval(12 * 60 * 60)
        let fractional = TokenChartRenderWindow(
            points: trend.points,
            leadingDate: fractionalLeading,
            trailingDate: eighth.date)
        #expect(fractional.points.first?.date == fractionalLeading)
        #expect(fractional.points.first?.tokens == 350)
        #expect(fractional.points.allSatisfy {
            $0.date >= fractionalLeading && $0.date <= eighth.date
        })
    }

    @Test func tokenChartViewportKeepsRapidZoomAndPanInsideHistory() {
        let buckets = (1 ... 28).map { day in
            AccountTokenUsageDailyBucket(
                startDate: String(format: "2026-07-%02d", day),
                tokens: Int64((day % 6) * 1_000))
        }
        let trend = TokenUsageTrend(
            buckets: buckets,
            referenceDate: ISO8601DateFormatter().date(from: "2026-07-29T12:00:00Z")!)
        var viewport = TokenChartViewport(trend: trend)

        for index in 0 ..< 160 {
            viewport.zoom(
                scale: index.isMultiple(of: 2) ? 1.31 : 0.73,
                anchorFraction: Double(index % 11) / 10)
            viewport.pan(
                by: index.isMultiple(of: 3) ? 240 : -180,
                plotWidth: 320)
            #expect(viewport.leadingDate >= viewport.firstDate)
            #expect(viewport.trailingDate <= viewport.lastDate.addingTimeInterval(0.5))

            let rendered = TokenChartRenderWindow(
                points: trend.points,
                leadingDate: viewport.leadingDate,
                trailingDate: viewport.trailingDate)
            #expect(rendered.points.allSatisfy {
                $0.date >= viewport.leadingDate && $0.date <= viewport.trailingDate
            })
            #expect(rendered.yDomain.lowerBound < 0)
        }
    }

    @Test func tokenUsageTrendUsesStatFallbackForSparseOrMissingData() {
        let referenceDate = ISO8601DateFormatter().date(from: "2026-07-04T12:00:00Z")!
        let sparse = TokenUsageTrend(
            buckets: [
                AccountTokenUsageDailyBucket(startDate: "2026-07-01", tokens: 100),
                AccountTokenUsageDailyBucket(startDate: "invalid", tokens: 900),
                AccountTokenUsageDailyBucket(startDate: "2026-07-03", tokens: -50),
            ],
            referenceDate: referenceDate)
        #expect(sparse.points.count == 7)
        #expect(sparse.points.map(\.tokens) == [0, 0, 0, 0, 100, 0, 0])
        #expect(sparse.total == 100)
        #expect(sparse.dailyAverage == 14)
        #expect(sparse.canDrawChart)
        #expect(sparse.rangeLabel == "6/27–7/3")

        let empty = TokenUsageTrend(buckets: nil, referenceDate: referenceDate)
        #expect(empty.points.count == 7)
        #expect(empty.points.allSatisfy { $0.tokens == 0 })
        #expect(empty.total == nil)
        #expect(empty.dailyAverage == nil)
        #expect(empty.canDrawChart)
    }

    @Test func hudDateFormattersUseSlashSeparators() {
        let date = ISO8601DateFormatter().date(from: "2026-08-05T12:31:00Z")!
        #expect(!HUDFormatters.fullResetText(date).contains("-"))
        #expect(HUDFormatters.fullResetText(date).contains("/"))
        #expect(!HUDFormatters.compactFullResetText(date).contains("-"))
        #expect(!HUDFormatters.railResetParts(date).date.contains("-"))
    }

    @MainActor
    @Test func powerCoordinatorSuspendsUntilEveryPowerReasonClears() async {
        let coordinator = ApplicationPowerCoordinator()
        var suspensionCount = 0
        var resumeCount = 0
        coordinator.start(
            onSuspend: { suspensionCount += 1 },
            onResume: { resumeCount += 1 })
        defer { coordinator.stop() }

        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        await Task.yield()
        #expect(!coordinator.permitsActiveWork)
        #expect(suspensionCount == 1)

        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        await Task.yield()
        #expect(!coordinator.permitsActiveWork)
        #expect(resumeCount == 0)

        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        #expect(coordinator.permitsActiveWork)
        #expect(resumeCount == 1)
    }

    private func event(_ timestamp: String, type: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"\#(type)"}}"#
    }

    private func taskStarted(_ timestamp: String, mode: String?) -> String {
        let modeValue = mode.map { #","collaboration_mode_kind":"\#($0)""# } ?? ""
        return #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"task_started"\#(modeValue)}}"#
    }

    private func response(_ timestamp: String, type: String, name: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"response_item","payload":{"type":"\#(type)","name":"\#(name)"}}"#
    }

    private func functionCall(_ timestamp: String, name: String, callID: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"response_item","payload":{"type":"function_call","name":"\#(name)","call_id":"\#(callID)"}}"#
    }

    private func functionCallOutput(_ timestamp: String, callID: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"response_item","payload":{"type":"function_call_output","call_id":"\#(callID)"}}"#
    }

    private func proposedPlan(_ timestamp: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"<proposed_plan>Plan</proposed_plan>"}]}}"#
    }

    private func sessionMeta(
        sessionID: String,
        parentThreadID: String? = nil,
        threadSource: String = "user"
    ) -> String {
        let parent = parentThreadID.map { #","parent_thread_id":"\#($0)""# } ?? ""
        return #"{"type":"session_meta","payload":{"session_id":"\#(sessionID)","thread_source":"\#(threadSource)"\#(parent)}}"#
    }

    private func responseError(_ timestamp: String) -> String {
        #"{"timestamp":"\#(timestamp)","type":"response_item","payload":{"type":"function_call_output","error":{"message":"failed"}}}"#
    }

    private func lines(_ values: [String]) -> Data {
        Data(values.joined(separator: "\n").utf8)
    }

    private func task(
        _ provider: UsageProvider,
        _ id: String,
        _ state: AgentActivitySourceState,
        _ date: Date,
        groupID: String? = nil,
        isSubagent: Bool = false
    ) -> AgentTaskActivity {
        AgentTaskActivity(
            provider: provider,
            taskID: id,
            state: state,
            updatedAt: date,
            completionGroupID: groupID,
            isSubagent: isSubagent)
    }

    private func parse(_ value: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)
    }

    private func write(_ value: String, to url: URL, date: Date) throws {
        try Data(value.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func write(_ value: Data, to url: URL, date: Date) throws {
        try value.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
}
