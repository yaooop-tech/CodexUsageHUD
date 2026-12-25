import Foundation
import Testing
@testable import CodexUsageHUD

struct OAuthUsageParsingTests {
    @Test func usageSessionDoesNotShareHTTPStateBetweenAccounts() {
        let configuration = CodexOAuthUsageService.usageConfiguration()
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuration.httpCookieStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.urlCredentialStorage == nil)
    }

    @Test func mapsFrontmostApplicationsToCodex() {
        #expect(FrontmostApplicationProvider.provider(for: "com.openai.codex") == .codex)
        #expect(FrontmostApplicationProvider.provider(for: "com.apple.Safari") == nil)
    }

    @Test func outOfRangeNumbersNeverBecomeBalancesOrCrashTheFallback() throws {
        for invalid in ["nan", "inf", "1e300"] {
            #expect(OAuthJSON.epoch(invalid) == nil)
            let root: [String: Any] = ["primary": ["used_percent": 34, "reset_after_seconds": invalid,
                                                 "window_duration_mins": invalid] as [String: Any]]
            let result = try #require(CodexOAuthUsageService.rateLimit(from: root))
            #expect(result.primary?.resetsAt == nil && result.primary?.windowDurationMins == nil)
        }
        for invalid in [true, "inf", "nan"] as [Any] {
            #expect(OAuthJSON.double(["value": invalid], keys: ["value"]) == nil)
        }
    }

    @Test func parsesCodexUsageWindows() throws {
        let data = Data(#"""
        {
          "plan_type": "plus",
          "rate_limit": {
            "primary_window": {"used_percent": 25, "limit_window_seconds": 18000, "reset_at": 1783731600},
            "secondary_window": {"used_percent": 60, "limit_window_seconds": 604800, "reset_at": 1784246400}
          }
        }
        """#.utf8)
        let root = try OAuthJSON.dictionary(data)
        let result = try #require(CodexOAuthUsageService.rateLimit(from: root))

        #expect(result.primary?.usedPercent == 25)
        #expect(result.primary?.windowDurationMins == 300)
        #expect(result.secondary?.usedPercent == 60)
        #expect(result.planType == "plus")
    }

    @Test func supportsCurrentAppServerRateLimitContract() throws {
        let data = Data(#"""
        {
          "rateLimits": {
            "limitId": "codex",
            "primary": {"usedPercent": 25, "windowDurationMins": 15, "resetsAt": 1783731600},
            "secondary": null,
            "spendControlReached": true
          },
          "rateLimitsByLimitId": {
            "codex": {
              "limitId": "codex",
              "primary": {"usedPercent": 25, "windowDurationMins": 15, "resetsAt": 1783731600},
              "secondary": null,
              "spendControlReached": true
            }
          },
          "rateLimitResetCredits": null
        }
        """#.utf8)
        let response = try JSONDecoder().decode(AccountRateLimitsResponse.self, from: data)
        let limit = try #require(response.rateLimitsByLimitId?["codex"])
        let snapshot = UsageSnapshot(
            provider: .codex,
            account: nil,
            requiresOpenaiAuth: false,
            rateLimit: limit,
            resetCredits: nil,
            tokenUsage: nil,
            source: .appServer,
            sourceUpdatedAt: Date(),
            sourceError: nil,
            fetchedAt: Date()
        )

        #expect(limit.spendControlReached == true)
        #expect(snapshot.isLimitReached)
        #expect(snapshot.statusText == "Limit reached")
    }

    @Test func usesCurrentAppServerStartupContract() throws {
        #expect(CodexAppServerClient.appServerArguments == [
            "-s", "read-only", "-a", "never", "app-server", "--listen", "stdio://"
        ])

        let message = try CodexAppServerClient.encodedMessage(method: "initialized")
        let object = try #require(JSONSerialization.jsonObject(with: message) as? [String: Any])
        #expect(object["method"] as? String == "initialized")
        #expect(object["id"] == nil)
        #expect(object["jsonrpc"] == nil)
    }

    @Test func searchesCodexCLIInsideTheCurrentAppBundleLayout() {
        let app = URL(fileURLWithPath: "/Applications/ChatGPT.app", isDirectory: true)
        let paths = CodexExecutableLocator.bundledPaths(for: app).map(\.path)

        #expect(paths.contains("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"))
        #expect(paths.contains("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"))
        #expect(paths.contains("/Applications/ChatGPT.app/Contents/Resources/codex"))
    }

    @Test func selectsAnExecutableCodexCandidate() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-locator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let unavailable = directory.appendingPathComponent("missing-codex")
        let executable = directory.appendingPathComponent("codex")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        #expect(CodexExecutableLocator.firstExecutable(in: [unavailable, executable, executable]) == executable)
        #expect(CodexExecutableLocator.firstExecutable(in: [executable],
            validate: CodexExecutableLocator.isOpenAIBinary) == nil)
    }

    @Test func decodesCurrentFiveHourAndWeeklyAppServerWindows() throws {
        let data = Data(#"""
        {
          "rateLimits": {
            "limitId": "codex",
            "primary": {"usedPercent": 73, "windowDurationMins": 300, "resetsAt": 1791835200},
            "secondary": {"usedPercent": 25, "windowDurationMins": 10080, "resetsAt": 1792105200}
          },
          "rateLimitsByLimitId": {
            "codex": {
              "limitId": "codex",
              "primary": {"usedPercent": 73, "windowDurationMins": 300, "resetsAt": 1791835200},
              "secondary": {"usedPercent": 25, "windowDurationMins": 10080, "resetsAt": 1792105200}
            }
          },
          "rateLimitResetCredits": {"availableCount": 2}
        }
        """#.utf8)
        let response = try JSONDecoder().decode(AccountRateLimitsResponse.self, from: data)
        let limit = try #require(response.rateLimitsByLimitId?["codex"])
        let snapshot = UsageSnapshot(
            provider: .codex,
            account: nil,
            requiresOpenaiAuth: false,
            rateLimit: limit,
            resetCredits: response.rateLimitResetCredits?.availableCount,
            tokenUsage: nil,
            source: .appServer,
            sourceUpdatedAt: Date(),
            sourceError: nil,
            fetchedAt: Date())

        #expect(snapshot.displayWindows.map(\.kind) == [.fiveHour, .weekly])
        #expect(snapshot.primaryWindow?.remainingPercent == 27)
        #expect(snapshot.secondaryWindow?.remainingPercent == 75)
    }

    @Test func preservedSnapshotRetainsLastSuccessfulTimestamp() {
        let successfulAt = Date(timeIntervalSinceNow: -601)
        let original = UsageSnapshot(
            provider: .codex,
            account: nil,
            requiresOpenaiAuth: false,
            rateLimit: nil,
            resetCredits: nil,
            tokenUsage: nil,
            source: .appServer,
            sourceUpdatedAt: successfulAt,
            sourceError: nil,
            fetchedAt: successfulAt
        )
        let preserved = original.preservingData(sourceError: "temporary failure")

        #expect(preserved.sourceUpdatedAt == successfulAt)
        #expect(preserved.sourceError == "temporary failure")
        #expect(preserved.isSourceStale)
    }

    @Test func codexMergeKeepsTokenDataWhenQuotaUsesOAuthFallback() throws {
        let now = Date()
        let quota = makeSnapshot(
            primary: nil,
            secondary: RateLimitWindow(
                usedPercent: 20,
                windowDurationMins: 10_080,
                resetsAt: nil),
            source: .oauth)
        let tokenUsage = AccountTokenUsageResponse(
            summary: AccountTokenUsageSummary(
                lifetimeTokens: 1_036_546_867,
                peakDailyTokens: 94_592_750,
                longestRunningTurnSec: nil,
                currentStreakDays: nil,
                longestStreakDays: nil),
            dailyUsageBuckets: [
                AccountTokenUsageDailyBucket(startDate: "2026-07-28", tokens: 5_125_623),
            ])

        let merged = UsageService.merge(
            quota: quota,
            account: nil,
            tokenUsage: tokenUsage,
            previous: nil,
            warnings: ["Rate limits: temporary failure"],
            fetchedAt: now)

        #expect(merged.source == .oauth)
        #expect(merged.secondaryWindow?.remainingPercent == 80)
        #expect(merged.tokenUsage?.summary.lifetimeTokens == 1_036_546_867)
        #expect(merged.tokenUsage?.dailyUsageBuckets?.count == 1)
        #expect(merged.sourceError == "Rate limits: temporary failure")
    }

    @Test func switchesToWeeklyOnlyWhenFiveHourWindowIsMissing() {
        let snapshot = makeSnapshot(primary: nil, secondary: RateLimitWindow(
            usedPercent: 40,
            windowDurationMins: 10_080,
            resetsAt: nil
        ))

        #expect(snapshot.displayWindows.map(\.kind) == [.weekly])
        #expect(snapshot.collapsedDisplayWindows.count == 1)
        #expect(snapshot.secondaryWindow?.remainingPercent == 60)
    }

    @Test func recognizesWeeklyWindowWhenAPIPlacesItInPrimaryPosition() {
        let snapshot = makeSnapshot(primary: RateLimitWindow(
            usedPercent: 4,
            windowDurationMins: 10_080,
            resetsAt: nil
        ), secondary: nil)

        #expect(snapshot.displayWindows.map(\.kind) == [.weekly])
        #expect(snapshot.primaryWindow == nil)
        #expect(snapshot.secondaryWindow?.remainingPercent == 96)
    }

    @Test func keepsBothWindowsWhenWeeklyIsPrimaryAndShortWindowIsUnlabelled() {
        let snapshot = makeSnapshot(
            primary: RateLimitWindow(usedPercent: 40, windowDurationMins: 10_080, resetsAt: nil),
            secondary: RateLimitWindow(usedPercent: 20, windowDurationMins: nil, resetsAt: nil)
        )

        #expect(snapshot.displayWindows.map(\.kind) == [.fiveHour, .weekly])
        #expect(snapshot.collapsedDisplayWindows.count == 2)
        #expect(snapshot.primaryWindow?.remainingPercent == 80)
        #expect(snapshot.secondaryWindow?.remainingPercent == 60)
    }

    @Test func keepsBothWindowsWhenFiveHourIsKnownAndWeeklyIsUnlabelled() {
        let snapshot = makeSnapshot(
            primary: RateLimitWindow(usedPercent: 40, windowDurationMins: nil, resetsAt: nil),
            secondary: RateLimitWindow(usedPercent: 20, windowDurationMins: 300, resetsAt: nil)
        )

        #expect(snapshot.displayWindows.map(\.kind) == [.fiveHour, .weekly])
        #expect(snapshot.collapsedDisplayWindows.count == 2)
        #expect(snapshot.primaryWindow?.remainingPercent == 80)
        #expect(snapshot.secondaryWindow?.remainingPercent == 60)
    }

    @Test func returnsToDefaultModeWhenFiveHourWindowReappears() {
        let snapshot = makeSnapshot(
            primary: RateLimitWindow(usedPercent: 20, windowDurationMins: 300, resetsAt: nil),
            secondary: RateLimitWindow(usedPercent: 40, windowDurationMins: 10_080, resetsAt: nil)
        )

        #expect(snapshot.displayWindows.map(\.kind) == [.fiveHour, .weekly])
        #expect(snapshot.primaryWindow?.remainingPercent == 80)
    }

    private func makeSnapshot(
        primary: RateLimitWindow?,
        secondary: RateLimitWindow?,
        source: UsageDataSource = .appServer
    ) -> UsageSnapshot {
        UsageSnapshot(
            provider: .codex,
            account: nil,
            requiresOpenaiAuth: false,
            rateLimit: RateLimitSnapshot(
                limitId: "codex",
                limitName: nil,
                primary: primary,
                secondary: secondary,
                credits: nil,
                individualLimit: nil,
                spendControlReached: nil,
                planType: "plus",
                rateLimitReachedType: nil
            ),
            resetCredits: nil,
            tokenUsage: nil,
            source: source,
            sourceUpdatedAt: Date(),
            sourceError: nil,
            fetchedAt: Date()
        )
    }
}
