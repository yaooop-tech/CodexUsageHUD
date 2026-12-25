import AppKit
import SwiftUI
import Testing
@testable import CodexUsageHUD

struct HUDDetailTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private let owner = AccountInfo(type: "chatgpt", email: "owner@example.org", planType: "pro")

    private func sample(at time: Date, credits: Int64? = 2, reset: Date? = nil) -> UsageSnapshot {
        let quota = RateLimitSnapshot(
            limitId: "codex", limitName: nil, primary: RateLimitWindow(
                usedPercent: 63, windowDurationMins: 10080,
                resetsAt: Int64((reset ?? time.addingTimeInterval(8000)).timeIntervalSince1970)),
            secondary: nil, credits: nil, individualLimit: nil, spendControlReached: nil,
            planType: "pro", rateLimitReachedType: nil)
        let summary = AccountTokenUsageSummary(lifetimeTokens: 2_400_000_000, peakDailyTokens: 9_000,
            longestRunningTurnSec: nil, currentStreakDays: 1, longestStreakDays: 2)
        return UsageSnapshot(provider: .codex, account: owner, requiresOpenaiAuth: false,
            rateLimit: quota, resetCredits: credits,
            tokenUsage: AccountTokenUsageResponse(summary: summary, dailyUsageBuckets: nil),
            source: .appServer, sourceUpdatedAt: time, sourceError: nil, fetchedAt: time)
    }

    @Test func separateQuotaRecoveryFromCreditAndAccountRecovery() {
        let previous = sample(at: now)
        let later = now.addingTimeInterval(12)
        let quota = UsageSnapshot(provider: .codex, account: nil, requiresOpenaiAuth: false,
            rateLimit: previous.rateLimit, resetCredits: nil, tokenUsage: nil,
            source: .oauth, sourceUpdatedAt: later, sourceError: nil, fetchedAt: later)
        let partial = UsageService.merge(quota: quota, account: nil, tokenUsage: nil, previous: previous,
                                         warnings: ["Offline"], fetchedAt: later)
        #expect(!partial.quotaIsStale(now: later))
        #expect(partial.tokenIsCached && partial.accountIsCached && partial.resetIsCached)
        #expect(partial.resetCredits == 2 && partial.tokenUpdatedAt == now)
        let tokenOnly = UsageService.merge(quota: previous, account: nil, tokenUsage: previous.tokenUsage,
                                           previous: previous, warnings: ["Quota error"], fetchedAt: later)
        #expect(tokenOnly.quotaIsStale(now: later))
        #expect(!tokenOnly.tokenIsCached && tokenOnly.resetIsCached)
        #expect(HUDFormatters.tokenCount(previous.tokenUsage?.summary.lifetimeTokens) == "2.4B")
    }

    @Test func staleQuotaAccountsForLongRefreshPreferenceAndResetBoundary() {
        let old = sample(at: now)
        #expect(old.quotaIsStale(now: now.addingTimeInterval(601)))
        #expect(!old.quotaIsStale(now: now.addingTimeInterval(601), interval: 1800))
        #expect(old.quotaIsStale(now: now.addingTimeInterval(1831), interval: 1800))
        #expect(sample(at: now, reset: now).quotaIsStale(now: now))
        #expect(old.preservingData(sourceError: "offline", fetchedAt: now.addingTimeInterval(1)).quotaIsStale(now: now))
    }

    @Test func noOldQuotaWhenAnAccountChanges() {
        let old = sample(at: now)
        let next = AccountInfo(type: "chatgpt", email: "different@example.org", planType: "pro")
        #expect(UsageService.compatibleCache(old, with: .init(account: next, requiresOpenaiAuth: true)) == nil)
        #expect(UsageService.compatibleCache(old, with: .init(account: nil, requiresOpenaiAuth: true)) == nil)
        #expect(UsageService.compatibleCache(old, with: .init(account: owner, requiresOpenaiAuth: true)) != nil)
        #expect(UsageProvider.allCases == [.codex])
    }

    @Test func upgradeRetiresThePrivateSubscriptionNoteOnly() throws {
        let suite = "CodexUsageHUDTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["account": "sample", "renewal": "2026-03-09"], forKey: "subscription.apple.review")
        defaults.set(300, forKey: DefaultsKey.refreshSeconds)
        AppPreferencesMigration.apply(to: defaults)
        AppPreferencesMigration.apply(to: defaults)
        #expect(defaults.object(forKey: "subscription.apple.review") == nil)
        #expect(defaults.integer(forKey: DefaultsKey.refreshSeconds) == 300)
    }

    @Test func emptySectionsNeverBecomeDeadDisclosures() {
        let rail = HUDRailModel(provider: .codex, snapshot: sample(at: now), stale: false)
        let noHistory = HUDDetailModel(rail: rail, activity: .empty, language: .english, tokensOpen: true,
            accountOpen: true, accountEmail: " ", hasTokenHistory: false)
        #expect(!noHistory.tokensOpen && !noHistory.accountOpen && noHistory.accountEmail == nil)
        let withEmail = HUDDetailModel(rail: rail, activity: .empty, language: .chinese, tokensOpen: true,
            accountOpen: true, accountEmail: owner.email, hasTokenHistory: false)
        #expect(withEmail.accountOpen && !withEmail.tokensOpen)
        #expect(withEmail.naturalHeight == noHistory.naturalHeight + 34 + HUDDetailModel.emailHeight - HUDDetailModel.syncHeight)
    }

    @Test @MainActor func missingQuotaUsesACompactMessageInsteadOfEmptyLimits() {
        let signedOut = UsageSnapshot(provider: .codex, account: nil, requiresOpenaiAuth: true, rateLimit: nil,
            resetCredits: nil, tokenUsage: nil, source: .appServer, sourceUpdatedAt: nil, sourceError: nil, fetchedAt: now)
        let login = HUDRailModel(provider: .codex, snapshot: signedOut)
        let unavailable = HUDRailModel(provider: .codex, snapshot: nil, refreshFailed: true)
        #expect(login.missingQuota == .signIn && unavailable.missingQuota == .unavailable)
        #expect(HUDRailModel(provider: .codex, snapshot: nil).missingQuota == nil)
        for rail in [login, unavailable] {
            for language in AppLanguage.allCases {
                let model = HUDDetailModel(rail: rail, activity: .empty, language: language, tokensOpen: false,
                    accountOpen: false, accountEmail: nil, hasTokenHistory: false)
                #expect(model.quotas.isEmpty && model.rail.stale)
                #expect(!rail.description(language: language).contains("%"))
                for horizontal in [false, true] {
                    let view = HUDRailView(model: rail, horizontal: horizontal, activity: .empty, language: language,
                        light: false, permitsActiveWork: false, lowPower: false, reducesMotion: true, onExpand: {})
                    let host = NSHostingView(rootView: view)
                    #expect(host.fittingSize == (horizontal ? rail.horizontalContentSize : rail.contentSize))
                }
            }
        }
    }

    @Test func creditReadoutDistinguishesMissingCachedAndZero() {
        let missing = HUDRailModel(provider: .codex, snapshot: sample(at: now, credits: nil), refreshFailed: true)
        #expect(!missing.creditsCached && missing.creditDescription(language: .english).contains("Unavailable"))
        let zero = HUDRailModel(provider: .codex, snapshot: sample(at: now, credits: 0))
        #expect(zero.visibleCredits == "0" && !zero.creditsCached)
        let cached = HUDRailModel(provider: .codex, snapshot: sample(at: now, credits: 100), refreshFailed: true)
        #expect(cached.visibleCredits == "99+" && cached.creditDescription(language: .chinese).contains("100（缓存）"))
    }

    @Test @MainActor func compactAndDetailAgreeForMixedWorkAndSmallScreens() {
        _ = NSApplication.shared
        let activity = AgentActivitySummary(providerSummaries: [.codex:
            ProviderActivitySummary(provider: .codex, thinkingCount: 1, attentionCount: 0,
                                   errorCount: 0, unreadCompletionCount: 2)])
        let presentation = RailActivityPresentation(theme: .init(state: activity.primaryState), unread: 2)
        #expect(presentation.center == .mark && presentation.badge == "2")
        let rail = HUDRailModel(provider: .codex, snapshot: sample(at: now), stale: false)
        for language in AppLanguage.allCases {
            let model = HUDDetailModel(rail: rail, activity: activity, language: language,
                                       tokensOpen: true, accountOpen: true, accountEmail: owner.email,
                                       hasTokenHistory: true, availableHeight: 460)
            #expect(model.statuses.map(\.id) == [.thinking, .unread])
            #expect(model.statuses.first?.label.contains("1") == true)
            #expect(model.statuses.last?.label.contains("2") == true)
            #expect(model.size.height == 448)
            #expect(model.naturalHeight > model.size.height)
        }
    }

    @Test @MainActor func borderlessWindowAcceptsKeysOnlyWhenExpanded() {
        _ = NSApplication.shared
        let hud = HUDWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 260),
                            styleMask: .borderless, backing: .buffered, defer: false)
        hud.isReleasedWhenClosed = false
        defer { hud.close() }
        #expect(!hud.canBecomeKey)
        hud.acceptsKeyboard = true
        #expect(hud.canBecomeKey && !hud.styleMask.contains(.titled))
        for edge in HUDSnapEdge.allCases { #expect(NSImage(systemSymbolName: edge.collapseSymbol, accessibilityDescription: nil) != nil) }
        #expect(HUDSnapEdge.bottom.collapseSymbol == "chevron.down")
        #expect(HUDSnapEdge.top.collapseSymbol == "chevron.up")
    }

    @Test func loadingRetainsWeeklyWidthWithoutSavingAPhantomBalance() {
        let loading = HUDRailModel(provider: .codex, snapshot: nil, loadingWindow: .weekly)
        let actual = HUDRailModel(provider: .codex, snapshot: sample(at: now))
        #expect(loading.items.map(\.kind) == [.weekly])
        #expect(loading.items.first?.window == nil)
        #expect(loading.horizontalContentSize == actual.horizontalContentSize)
        #expect(loading.contentSize == actual.contentSize)
        #expect(loading.resetCredits == nil)
        let visible = CGRect(x: 0, y: 59, width: 1728, height: 1025)
        let rail = HUDPanelConfiguration(contentSize: loading.horizontalContentSize, collapsed: true,
                                         light: false, reducesMotion: false, edge: .bottom)
        let frame = HUDWindowPlacement.frame(size: rail.windowSize, edge: .bottom, midY: 500, visible: visible, midX: 1598)
        #expect(frame.midX == 1598)
    }

    @Test func dottedRingHasRoundIsolatedMarksWithNoOverflow() {
        let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let path = DottedQuotaRing().path(in: bounds)
        var count = 0
        path.forEach { element in if case .closeSubpath = element { count += 1 } }
        #expect(count == DottedQuotaRing.count)
        #expect(bounds.contains(path.boundingRect))
        #expect(!path.contains(CGPoint(x: 16, y: 16)))
    }
}
