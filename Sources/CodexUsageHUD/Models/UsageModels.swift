import Foundation
import SwiftUI

enum UsageProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex

    var id: String { rawValue }
    var displayName: String { "Codex" }
}

enum UsageDataSource: String, Codable {
    case appServer
    case oauth

    var displayName: String { self == .appServer ? "App server" : "OAuth" }
}

enum FrontmostApplicationProvider {
    static func provider(for bundleIdentifier: String?) -> UsageProvider? {
        bundleIdentifier == "com.openai.codex" ? .codex : nil
    }
}

struct AccountReadResponse: Decodable, Sendable {
    let account: AccountInfo?
    let requiresOpenaiAuth: Bool
}

struct AccountInfo: Decodable, Equatable, Sendable {
    let type: String
    let email: String?
    let planType: String?
    var workspaceName: String?
    var workspaceID: String?
    var userID: String?
}

extension AccountReadResponse {
    private enum Key: String, CodingKey {
        case account, requiresOpenaiAuth, workspaceRouting, userId
    }

    private struct Workspace: Decodable { let chatgptAccountId: String? }

    // Older clients only return the nested account. Newer clients can
    // distinguish multiple workspaces for the same email and plan.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        var info = try values.decodeIfPresent(AccountInfo.self, forKey: .account)
        info?.workspaceID = try values.decodeIfPresent(Workspace.self, forKey: .workspaceRouting)?.chatgptAccountId
        info?.userID = try values.decodeIfPresent(String.self, forKey: .userId)
        self.init(account: info, requiresOpenaiAuth: try values.decode(Bool.self, forKey: .requiresOpenaiAuth))
    }
}

struct AccountRateLimitsResponse: Decodable, Sendable {
    let rateLimits: RateLimitSnapshot
    let rateLimitsByLimitId: [String: RateLimitSnapshot]?
    let rateLimitResetCredits: RateLimitResetCreditsSummary?
}

struct RateLimitResetCreditsSummary: Decodable, Sendable {
    let availableCount: Int64
}

struct RateLimitSnapshot: Decodable, Sendable {
    let limitId: String?
    let limitName: String?
    let primary: RateLimitWindow?
    let secondary: RateLimitWindow?
    let credits: CreditsSnapshot?
    let individualLimit: SpendControlLimitSnapshot?
    let spendControlReached: Bool?
    let planType: String?
    let rateLimitReachedType: String?
}

struct RateLimitWindow: Decodable, Sendable {
    let usedPercent: Double
    let windowDurationMins: Int64?
    let resetsAt: Int64?

    init(usedPercent: Double, windowDurationMins: Int64?, resetsAt: Int64?) {
        self.usedPercent = usedPercent
        self.windowDurationMins = windowDurationMins
        self.resetsAt = resetsAt
    }
}

struct CreditsSnapshot: Decodable, Sendable {
    let hasCredits: Bool
    let unlimited: Bool
    let balance: String?
}

struct SpendControlLimitSnapshot: Decodable, Sendable {
    let limit: String
    let used: String
    let remainingPercent: Int
    let resetsAt: Int64
}

struct AccountTokenUsageResponse: Decodable, Sendable {
    let summary: AccountTokenUsageSummary
    let dailyUsageBuckets: [AccountTokenUsageDailyBucket]?
}

struct AccountTokenUsageSummary: Decodable, Sendable {
    let lifetimeTokens: Int64?
    let peakDailyTokens: Int64?
    let longestRunningTurnSec: Int64?
    let currentStreakDays: Int64?
    let longestStreakDays: Int64?
}

struct AccountTokenUsageDailyBucket: Decodable, Identifiable, Sendable, Equatable {
    var id: String { startDate }
    let startDate: String
    let tokens: Int64
}

struct UsageSnapshot {
    let provider: UsageProvider
    let account: AccountInfo?
    let requiresOpenaiAuth: Bool
    let rateLimit: RateLimitSnapshot?
    let resetCredits: Int64?
    let tokenUsage: AccountTokenUsageResponse?
    let source: UsageDataSource
    let sourceUpdatedAt: Date?
    let sourceError: String?
    let fetchedAt: Date
    let tokenUpdatedAt: Date?
    let resetUpdatedAt: Date?
    let accountUpdatedAt: Date?

    init(
        provider: UsageProvider,
        account: AccountInfo?,
        requiresOpenaiAuth: Bool,
        rateLimit: RateLimitSnapshot?,
        resetCredits: Int64?,
        tokenUsage: AccountTokenUsageResponse?,
        source: UsageDataSource,
        sourceUpdatedAt: Date?,
        sourceError: String?,
        fetchedAt: Date,
        tokenUpdatedAt: Date? = nil,
        resetUpdatedAt: Date? = nil,
        accountUpdatedAt: Date? = nil)
    {
        self.provider = provider
        self.account = account
        self.requiresOpenaiAuth = requiresOpenaiAuth
        self.rateLimit = rateLimit
        self.resetCredits = resetCredits
        self.tokenUsage = tokenUsage
        self.source = source
        self.sourceUpdatedAt = sourceUpdatedAt
        self.sourceError = sourceError
        self.fetchedAt = fetchedAt
        self.tokenUpdatedAt = tokenUpdatedAt ?? (tokenUsage == nil ? nil : sourceUpdatedAt)
        self.resetUpdatedAt = resetUpdatedAt ?? (resetCredits == nil ? nil : sourceUpdatedAt)
        self.accountUpdatedAt = accountUpdatedAt ?? (account == nil ? nil : sourceUpdatedAt)
    }

    var planLabel: String {
        rateLimit?.planType ?? account?.planType ?? "unknown"
    }

    var accountEmail: String? {
        account?.email
    }

    var primaryWindow: UsageWindow? {
        displayWindows.first { $0.kind == .fiveHour }?.window
    }

    var secondaryWindow: UsageWindow? {
        displayWindows.first { $0.kind == .weekly }?.window
    }

    var displayWindows: [UsageDisplayWindow] {
        let positional = [UsageWindow(source: rateLimit?.primary), UsageWindow(source: rateLimit?.secondary)]
        let knownKinds = positional.compactMap { window -> UsageWindowKind? in
            guard let window else { return nil }
            if window.isFiveHourWindow { return .fiveHour }
            if window.isWeeklyWindow { return .weekly }
            return nil
        }

        var result: [UsageDisplayWindow] = []
        for (index, window) in positional.enumerated() {
            guard let window else { continue }
            let kind: UsageWindowKind
            if window.isFiveHourWindow {
                kind = .fiveHour
            } else if window.isWeeklyWindow {
                kind = .weekly
            } else if knownKinds.contains(.weekly) {
                // If the weekly window was promoted into the primary slot,
                // the remaining unlabelled window is the short usage window.
                kind = .fiveHour
            } else if knownKinds.contains(.fiveHour) {
                // Likewise, keep the second unlabelled window visible as the
                // weekly window instead of silently de-duplicating it.
                kind = .weekly
            } else {
                kind = index == 0 ? .fiveHour : .weekly
            }
            if !result.contains(where: { $0.kind == kind }) {
                result.append(UsageDisplayWindow(kind: kind, window: window))
            }
        }
        return result.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
    }

    var collapsedDisplayWindows: [UsageDisplayWindow] { displayWindows }

    var individualRemainingPercent: Double? {
        rateLimit?.individualLimit.map { Double($0.remainingPercent) }
    }

    var tightestRemainingPercent: Double? {
        (displayWindows.map(\.window.remainingPercent) + [individualRemainingPercent])
            .compactMap { $0 }
            .min()
    }

    var isLimitReached: Bool {
        rateLimit?.rateLimitReachedType != nil
            || rateLimit?.spendControlReached == true
            || tightestRemainingPercent == 0
    }

    var severity: UsageSeverity {
        guard !isLimitReached, let remaining = tightestRemainingPercent else {
            return isLimitReached ? .critical : .unknown
        }
        if remaining <= 10 {
            return .critical
        }
        if remaining <= 20 {
            return .warning
        }
        return .normal
    }

    var statusText: String {
        if isLimitReached {
            return "Limit reached"
        }
        guard let remaining = tightestRemainingPercent else {
            return "No data"
        }
        return "\(UsagePercentFormatter.string(remaining))% left"
    }

    // A stale token chart does not invalidate a fresh quota or vice versa.
    var isSourceStale: Bool { quotaIsStale() }

    func quotaIsStale(now: Date = .now, interval: TimeInterval = 120) -> Bool {
        guard let updated = sourceUpdatedAt else { return true }
        return updated < fetchedAt || now.timeIntervalSince(updated) > max(600, interval + 30)
            || displayWindows.contains { ($0.window.resetsAt ?? .distantFuture) <= now }
    }

    var tokenIsCached: Bool { tokenUsage != nil && tokenUpdatedAt != fetchedAt }
    var resetIsCached: Bool { resetCredits != nil && resetUpdatedAt != fetchedAt }
    var accountIsCached: Bool { account != nil && accountUpdatedAt != fetchedAt }

    func preservingData(sourceError: String, fetchedAt: Date = Date()) -> UsageSnapshot {
        UsageSnapshot(
            provider: provider,
            account: account,
            requiresOpenaiAuth: requiresOpenaiAuth,
            rateLimit: rateLimit,
            resetCredits: resetCredits,
            tokenUsage: tokenUsage,
            source: source,
            sourceUpdatedAt: sourceUpdatedAt,
            sourceError: sourceError,
            fetchedAt: fetchedAt,
            tokenUpdatedAt: tokenUpdatedAt, resetUpdatedAt: resetUpdatedAt,
            accountUpdatedAt: accountUpdatedAt
        )
    }
}

struct UsageWindow: Sendable, Equatable {
    let usedPercent: Double
    let remainingPercent: Double
    let durationMinutes: Int64?
    let resetsAt: Date?

    init?(source: RateLimitWindow?) {
        guard let source else {
            return nil
        }
        usedPercent = source.usedPercent
        remainingPercent = max(0, min(100, 100 - source.usedPercent))
        durationMinutes = source.windowDurationMins
        if let epoch = source.resetsAt {
            resetsAt = Date(timeIntervalSince1970: TimeInterval(epoch))
        } else {
            resetsAt = nil
        }
    }

    init(usedPercent: Double, durationMinutes: Int64?, resetsAt: Date?) {
        self.usedPercent = max(0, min(100, usedPercent))
        self.remainingPercent = max(0, min(100, 100 - usedPercent))
        self.durationMinutes = durationMinutes
        self.resetsAt = resetsAt
    }

    var isFiveHourWindow: Bool {
        guard let durationMinutes else { return false }
        return (4 * 60)...(6 * 60) ~= durationMinutes
    }

    var isWeeklyWindow: Bool {
        guard let durationMinutes else { return false }
        return (6 * 24 * 60)...(8 * 24 * 60) ~= durationMinutes
    }

}

enum UsageWindowKind: String, Codable, CaseIterable, Sendable {
    case fiveHour
    case weekly

    var sortOrder: Int { self == .fiveHour ? 0 : 1 }
}

struct UsageDisplayWindow: Identifiable, Sendable {
    var id: String { kind.rawValue }
    let kind: UsageWindowKind
    let window: UsageWindow
}

enum UsagePercentFormatter {
    static func string(_ value: Double) -> String {
        let clamped = max(0, min(100, value))
        if abs(clamped.rounded() - clamped) < 0.05 {
            return String(Int(clamped.rounded()))
        }
        return String(format: "%.1f", clamped)
    }
}

enum UsageSeverity {
    case normal
    case warning
    case critical
    case unknown

    var tint: Color {
        switch self {
        case .normal:
            return .green
        case .warning:
            return .yellow
        case .critical:
            return .red
        case .unknown:
            return .secondary
        }
    }
}
