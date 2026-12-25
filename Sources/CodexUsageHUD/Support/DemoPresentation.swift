#if DEBUG
import Foundation

/// Local-only presentation fixtures used to capture public documentation images.
/// This code is excluded from production builds and never reads account data.
struct DemoPresentation {
    enum Scenario: String {
        case stale
        case idle
        case dualWindows
        case weeklyOnly
        case weeklyOnlyCollapsed
        case running
        case runningWithCompletion
        case needsConfirmation
        case singleTaskCompleted
        case settings
    }

    static var scenarioFromEnvironment: Scenario? {
        ProcessInfo.processInfo.environment["CODEX_USAGE_HUD_DEMO"].flatMap(Scenario.init(rawValue:))
    }

    let scenario: Scenario
    private let now = Date()

    init(scenario: Scenario) {
        self.scenario = scenario
    }

    var snapshot: UsageSnapshot {
        let windows: (RateLimitWindow?, RateLimitWindow?)
        switch scenario {
        case .weeklyOnly, .weeklyOnlyCollapsed:
            windows = (RateLimitWindow(usedPercent: 42, windowDurationMins: 10_080, resetsAt: Int64(now.addingTimeInterval(4 * 86_400).timeIntervalSince1970)), nil)
        default:
            windows = (
                RateLimitWindow(usedPercent: 36, windowDurationMins: 300, resetsAt: Int64(now.addingTimeInterval(2 * 3_600).timeIntervalSince1970)),
                RateLimitWindow(usedPercent: 63, windowDurationMins: 10_080, resetsAt: Int64(now.addingTimeInterval(4 * 86_400).timeIntervalSince1970)))
        }

        return UsageSnapshot(
            provider: .codex,
            account: AccountInfo(type: "chatgpt", email: nil, planType: "Pro"),
            requiresOpenaiAuth: false,
            rateLimit: RateLimitSnapshot(
                limitId: "codex",
                limitName: "Codex",
                primary: windows.0,
                secondary: windows.1,
                credits: nil,
                individualLimit: nil,
                spendControlReached: nil,
                planType: "Pro",
                rateLimitReachedType: nil),
            resetCredits: 2,
            tokenUsage: AccountTokenUsageResponse(
                summary: AccountTokenUsageSummary(lifetimeTokens: 12_800_000, peakDailyTokens: 1_140_000, longestRunningTurnSec: nil, currentStreakDays: 7, longestStreakDays: 12),
                dailyUsageBuckets: [780, 920, 610, 1_140, 860, 1_020, 740].enumerated().map { offset, value in
                    let day = Calendar.current.date(byAdding: .day, value: offset - 6, to: now) ?? now
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd"
                    return AccountTokenUsageDailyBucket(startDate: formatter.string(from: day), tokens: Int64(value * 1000))
                }),
            source: .appServer,
            sourceUpdatedAt: scenario == .stale ? now.addingTimeInterval(-840) : now,
            sourceError: nil,
            fetchedAt: now)
    }

    var activitySummary: AgentActivitySummary {
        let values: [UsageProvider: ProviderActivitySummary]
        switch scenario {
        case .running:
            values = [
                .codex: ProviderActivitySummary(provider: .codex, thinkingCount: 2, attentionCount: 0, errorCount: 0, unreadCompletionCount: 0),
            ]
        case .runningWithCompletion:
            values = [
                .codex: ProviderActivitySummary(provider: .codex, thinkingCount: 1, attentionCount: 0, errorCount: 0, unreadCompletionCount: 2),
            ]
        case .needsConfirmation:
            values = [
                .codex: ProviderActivitySummary(provider: .codex, thinkingCount: 0, attentionCount: 1, errorCount: 0, unreadCompletionCount: 0),
            ]
        case .singleTaskCompleted:
            values = [
                .codex: ProviderActivitySummary(provider: .codex, thinkingCount: 0, attentionCount: 0, errorCount: 0, unreadCompletionCount: 1),
            ]
        default:
            values = AgentActivitySummary.empty.providerSummaries
        }
        return AgentActivitySummary(providerSummaries: values)
    }
}
#endif
