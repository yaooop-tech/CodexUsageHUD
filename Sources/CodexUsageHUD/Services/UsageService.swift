import Foundation

struct UsageService {
    private let client = CodexAppServerClient.shared
    private let oauth = CodexOAuthUsageService()

    func fetchSnapshot(previous: UsageSnapshot?) async throws -> UsageSnapshot {
        // The app-server accepts concurrent component requests, but its
        // initialize handshake must happen exactly once on a cold connection.
        do {
            try await client.prepare()
        } catch {
            try Task.checkCancellation()
            if let previous, previous.isSignedOut { return previous }
            let fallback = try await oauth.fetchSnapshot(previous: nil)
            // A standalone OAuth response cannot identify the owner of an old cache.
            return Self.merge(quota: fallback, account: nil, tokenUsage: nil, previous: nil,
                              warnings: ["App server unavailable"], fetchedAt: fallback.fetchedAt)
        }

        async let limitsRequest: ComponentFetch<AccountRateLimitsResponse> = capture {
            try await client.request("account/rateLimits/read")
        }
        async let accountRequest: ComponentFetch<AccountReadResponse> = capture {
            try await client.request(
                    "account/read",
                    params: ["refreshToken": false]
                )
        }
        async let tokenRequest: ComponentFetch<AccountTokenUsageResponse> = capture {
            try await client.request("account/usage/read")
        }

        let (limitsResult, accountResult, tokenResult) = await (
            limitsRequest,
            accountRequest,
            tokenRequest)
        try Task.checkCancellation()
        let now = Date()
        var warnings: [String] = []

        let accountResponse = accountResult.value
        if accountResponse == nil, let previous, previous.isSignedOut { return previous }
        // A confirmed account change or sign-out invalidates every old component.
        let previous = Self.compatibleCache(previous, with: accountResponse)
        if let accountResponse, accountResponse.account == nil {
            return Self.emptySnapshot(for: accountResponse, at: now)
        }
        if let error = accountResult.error {
            warnings.append("Account details: \(error)")
        }
        if let error = tokenResult.error {
            warnings.append("Token usage: \(error)")
        }

        let quotaSnapshot: UsageSnapshot
        if let limits = limitsResult.value {
            let codexLimit = limits.rateLimitsByLimitId?["codex"] ?? limits.rateLimits
            quotaSnapshot = UsageSnapshot(
                provider: .codex,
                account: accountResponse?.account ?? previous?.account,
                requiresOpenaiAuth: accountResponse?.requiresOpenaiAuth
                    ?? previous?.requiresOpenaiAuth
                    ?? false,
                rateLimit: codexLimit,
                resetCredits: limits.rateLimitResetCredits?.availableCount,
                tokenUsage: tokenResult.value,
                source: .appServer,
                sourceUpdatedAt: now,
                sourceError: nil,
                fetchedAt: now
            )
        } else {
            let rateLimitError = limitsResult.error ?? "Codex rate limits are unavailable."
            warnings.insert("Rate limits: \(rateLimitError)", at: 0)
            do {
                let workspace = accountResponse?.account?.workspaceID ?? previous?.account?.workspaceID
                quotaSnapshot = try await oauth.fetchSnapshot(previous: previous, expectedWorkspace: workspace)
            } catch {
                try Task.checkCancellation()
                warnings.append("OAuth fallback: \(error.localizedDescription)")
                guard let recovery = Self.quotaAfterFailure(previous: previous, account: accountResponse, at: now) else {
                    throw OAuthUsageError.invalidResponse(warnings.joined(separator: " "))
                }
                quotaSnapshot = recovery
            }
        }

        try Task.checkCancellation()
        return Self.merge(
            quota: quotaSnapshot,
            account: accountResponse,
            tokenUsage: tokenResult.value,
            previous: previous,
            warnings: warnings,
            fetchedAt: quotaSnapshot.sourceUpdatedAt.map { max($0, now) } ?? now)
    }

    // Throwing after a confirmed account switch would leave the old snapshot on screen.
    static func quotaAfterFailure(previous: UsageSnapshot?, account: AccountReadResponse?, at date: Date) -> UsageSnapshot? {
        if let cached = compatibleCache(previous, with: account), cached.rateLimit != nil { return cached }
        return account.map { emptySnapshot(for: $0, at: date) }
    }

    private static func emptySnapshot(for response: AccountReadResponse, at date: Date) -> UsageSnapshot {
        UsageSnapshot(provider: .codex, account: response.account,
                      requiresOpenaiAuth: response.account == nil || response.requiresOpenaiAuth,
                      rateLimit: nil, resetCredits: nil, tokenUsage: nil, source: .appServer,
                      sourceUpdatedAt: nil, sourceError: nil, fetchedAt: date,
                      accountUpdatedAt: response.account == nil ? nil : date)
    }

    static func compatibleCache(_ previous: UsageSnapshot?, with response: AccountReadResponse?) -> UsageSnapshot? {
        guard let response else { return previous }
        guard sameAccount(response.account, previous?.account) else { return nil }
        return previous
    }

    static func sameAccount(_ current: AccountInfo?, _ cached: AccountInfo?) -> Bool {
        guard let current, current == cached else { return false }
        return current.email?.isEmpty == false || current.userID?.isEmpty == false
    }

    static func merge(
        quota: UsageSnapshot,
        account: AccountReadResponse?,
        tokenUsage: AccountTokenUsageResponse?,
        previous: UsageSnapshot?,
        warnings: [String],
        fetchedAt: Date
    ) -> UsageSnapshot {
        let previous = compatibleCache(previous, with: account)
        let cachedQuota = quota.sourceUpdatedAt != fetchedAt
        return UsageSnapshot(
            provider: .codex,
            account: account?.account ?? previous?.account,
            requiresOpenaiAuth: account?.requiresOpenaiAuth ?? quota.requiresOpenaiAuth,
            rateLimit: quota.rateLimit ?? previous?.rateLimit,
            resetCredits: quota.resetCredits ?? previous?.resetCredits,
            tokenUsage: tokenUsage ?? quota.tokenUsage ?? previous?.tokenUsage,
            source: quota.source,
            sourceUpdatedAt: quota.sourceUpdatedAt,
            sourceError: warnings.isEmpty ? quota.sourceError : warnings.joined(separator: " "),
            fetchedAt: fetchedAt,
            tokenUpdatedAt: tokenUsage != nil ? fetchedAt : (quota.tokenUpdatedAt ?? previous?.tokenUpdatedAt),
            resetUpdatedAt: cachedQuota || quota.resetCredits == nil ? previous?.resetUpdatedAt : fetchedAt,
            accountUpdatedAt: account?.account == nil ? previous?.accountUpdatedAt : fetchedAt)
    }

    private func capture<Value: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Value
    ) async -> ComponentFetch<Value> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

extension UsageSnapshot {
    var isSignedOut: Bool { account == nil && requiresOpenaiAuth }
}

private enum ComponentFetch<Value: Sendable>: Sendable {
    case success(Value)
    case failure(String)

    var value: Value? {
        if case let .success(value) = self { return value }
        return nil
    }

    var error: String? {
        if case let .failure(message) = self { return message }
        return nil
    }
}
