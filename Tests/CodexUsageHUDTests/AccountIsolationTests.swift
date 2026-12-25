import Foundation
import Testing
@testable import CodexUsageHUD

struct AccountIsolationTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private let owner = AccountInfo(type: "chatgpt", email: "a@example.org", planType: "pro")
    private let next = AccountInfo(type: "chatgpt", email: "b@example.org", planType: "pro")

    private func tokens(_ count: Int64) -> AccountTokenUsageResponse {
        let summary = AccountTokenUsageSummary(lifetimeTokens: count, peakDailyTokens: nil,
            longestRunningTurnSec: nil, currentStreakDays: nil, longestStreakDays: nil)
        return AccountTokenUsageResponse(summary: summary, dailyUsageBuckets: [
            .init(startDate: "2026-01-01", tokens: count)
        ])
    }

    private var old: UsageSnapshot {
        let quota = RateLimitSnapshot(limitId: "codex", limitName: nil,
            primary: .init(usedPercent: 100, windowDurationMins: 300, resetsAt: nil),
            secondary: nil, credits: nil, individualLimit: nil, spendControlReached: nil,
            planType: "pro", rateLimitReachedType: nil)
        return UsageSnapshot(provider: .codex, account: owner, requiresOpenaiAuth: true,
            rateLimit: quota, resetCredits: 3, tokenUsage: tokens(9000), source: .appServer,
            sourceUpdatedAt: now.addingTimeInterval(-10), sourceError: nil, fetchedAt: now.addingTimeInterval(-10))
    }

    private func recover(account: AccountInfo, freshTokens: AccountTokenUsageResponse? = nil) throws -> UsageSnapshot {
        let response = AccountReadResponse(account: account, requiresOpenaiAuth: true)
        let quota = try #require(UsageService.quotaAfterFailure(previous: old, account: response, at: now))
        return UsageService.merge(quota: quota, account: response, tokenUsage: freshTokens, previous: old,
                                  warnings: ["Rate limits unavailable", "OAuth unavailable"], fetchedAt: now)
    }

    @Test func twoWorkspacesWithTheSameEmailAndPlanAreSeparate() throws {
        let message = Data(#"""
        {
            "account": {"type":"chatgpt", "email":"test@example.com", "planType":"pro", "workspaceName":"One"},
            "userId":"sample-user", "workspaceRouting":{"chatgptAccountId":"sample-workspace"},
            "requiresOpenaiAuth":true
        }
        """#.utf8)
        let original = try #require(JSONDecoder().decode(AccountReadResponse.self, from: message).account)
        #expect(original.workspaceID == "sample-workspace" && original.userID == "sample-user")
        #expect(UsageService.sameAccount(original, original))
        var second = original
        second.workspaceID = "second"
        #expect(!UsageService.sameAccount(second, original))
        second = original
        second.userID = "another-user"
        #expect(!UsageService.sameAccount(second, original))
        let legacy = Data(#"{"account":{"type":"chatgpt","email":"test@example.com","planType":"pro"},"requiresOpenaiAuth":true}"#.utf8)
        let info = try #require(JSONDecoder().decode(AccountReadResponse.self, from: legacy).account)
        #expect(UsageService.sameAccount(info, info))
        #expect(!UsageService.sameAccount(info, original))
    }

    @Test func switchWhileBothQuotaSourcesFailClearsPreviousData() throws {
        let result = try recover(account: next)
        #expect(result.accountEmail == next.email && !result.isSignedOut)
        #expect(result.accountUpdatedAt == now && !result.accountIsCached)
        #expect(result.sourceUpdatedAt == nil && result.quotaIsStale(now: now))
        #expect(result.displayWindows.isEmpty && !result.isLimitReached)
        #expect(result.resetCredits == nil && result.resetUpdatedAt == nil)
        #expect(result.tokenUsage == nil && result.tokenUpdatedAt == nil)
    }

    @Test func newAccountCanKeepItsOwnFreshTokenUsage() throws {
        let result = try recover(account: next, freshTokens: tokens(42))
        #expect(result.tokenUsage?.dailyUsageBuckets?.first?.tokens == 42)
        #expect(result.tokenUpdatedAt == now && !result.tokenIsCached)
        #expect(result.rateLimit == nil && result.resetCredits == nil)
    }

    @Test func signedOutSnapshotCannotCarryQuotaOrTokenData() throws {
        let response = AccountReadResponse(account: nil, requiresOpenaiAuth: true)
        let result = try #require(UsageService.quotaAfterFailure(previous: old, account: response, at: now))
        #expect(result.isSignedOut && result.account == nil && result.accountUpdatedAt == nil)
        #expect(result.rateLimit == nil && result.resetCredits == nil && result.tokenUsage == nil)
        #expect(result.quotaIsStale(now: now))
        #expect(UsageService.compatibleCache(result, with: .init(account: next, requiresOpenaiAuth: true)) == nil)
    }

    @Test func sameAccountKeepsTheLastSuccessfulTimestamps() throws {
        let result = try recover(account: owner)
        #expect(result.sourceUpdatedAt == old.sourceUpdatedAt && result.quotaIsStale(now: now))
        #expect(result.resetCredits == 3 && result.resetIsCached)
        #expect(result.tokenUsage?.summary.lifetimeTokens == 9000 && result.tokenIsCached)
        #expect(!result.accountIsCached)
    }

    @Test func planChangesAndMissingIdentitiesCannotReuseThePreviousCache() throws {
        let changed = AccountInfo(type: "chatgpt", email: owner.email, planType: "plus")
        let result = try recover(account: changed)
        #expect(result.rateLimit == nil && result.tokenUsage == nil && result.resetCredits == nil)
        let unknown = AccountInfo(type: "chatgpt", email: nil, planType: "pro")
        #expect(!UsageService.sameAccount(unknown, unknown))
        #expect(UsageService.quotaAfterFailure(previous: nil, account: nil, at: now) == nil)
    }
}
