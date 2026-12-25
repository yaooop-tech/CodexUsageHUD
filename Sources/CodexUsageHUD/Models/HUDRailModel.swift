import Foundation

struct HUDRailModel: Equatable {
    struct Item: Identifiable, Equatable {
        let kind: UsageWindowKind
        let window: UsageWindow?
        var id: UsageWindowKind { kind }

        func title(language: AppLanguage) -> String {
            L10n.text(label, language: language)
        }

        var label: L10n.Key { kind == .weekly ? .weekly : .fiveHourCompact }

        var percent: String {
            window.map { "\(UsagePercentFormatter.string($0.remainingPercent))%" } ?? "—"
        }
    }

    let provider: UsageProvider
    let items: [Item]
    let resetCredits: Int64?

    enum MissingQuota {
        case signIn, unavailable

        func label(language: AppLanguage) -> String {
            switch self {
            case .signIn: language == .chinese ? "请登录" : "Sign in"
            case .unavailable: language == .chinese ? "暂无数据" : "No data"
            }
        }
    }

    let missingQuota: MissingQuota?
    let stale: Bool
    let creditsCached: Bool

    init(provider: UsageProvider, snapshot: UsageSnapshot?, stale: Bool? = nil,
         refreshFailed: Bool = false, loadingWindow: UsageWindowKind? = nil) {
        self.provider = provider
        let windows = snapshot?.collapsedDisplayWindows ?? []
        let missing = windows.isEmpty && (snapshot != nil || refreshFailed)
        missingQuota = missing ? (snapshot?.isSignedOut == true ? .signIn : .unavailable) : nil
        self.stale = missing || (stale ?? snapshot?.isSourceStale ?? false)
        resetCredits = snapshot?.resetCredits.flatMap { $0 >= 0 ? $0 : nil }
        creditsCached = resetCredits != nil && (snapshot?.resetIsCached == true || refreshFailed)
        let placeholders: [UsageWindowKind] = loadingWindow.map { [$0] } ?? [.fiveHour, .weekly]
        items = windows.isEmpty
            ? placeholders.map { Item(kind: $0, window: nil) }
            : windows.map { Item(kind: $0.kind, window: $0.window) }
    }

    var creditText: String { resetCredits.map(String.init) ?? "—" }
    var visibleCredits: String { (resetCredits ?? 0) > 99 ? "99+" : creditText }

    func creditDescription(language: AppLanguage) -> String {
        let count = resetCredits == nil ? L10n.text(.unavailable, language: language) : creditText
        let cached = creditsCached ? (language == .chinese ? "（缓存）" : " (cached)") : ""
        return "\(L10n.text(.resetCredits, language: language))  \(count)\(cached)"
    }

    // Activity is global. A second quota has its own progress, but should
    // never duplicate the app's spinner or unread count.
    func activity(for item: Item, summary: AgentActivitySummary) -> AgentActivitySummary {
        item.id == items.first?.id ? summary : .empty
    }

    var contentSize: CGSize {
        if missingQuota != nil { return CGSize(width: 48, height: 100) }
        let extraGroup: CGFloat = items.count > 1 ? 114 : 0
        return CGSize(width: 48, height: 180 + extraGroup)
    }

    static let ringDiameter: CGFloat = 32

    enum Horizontal {
        static let label: CGFloat = 40
        static let gap: CGFloat = 8
        static let timestamp: CGFloat = 34
        static let group = label + gap + HUDRailModel.ringDiameter + gap + timestamp
        static let separator: CGFloat = 17
        static let credits: CGFloat = 44
        static let margin: CGFloat = 17
    }

    var horizontalContentSize: CGSize {
        if missingQuota != nil { return CGSize(width: 128, height: 48) }
        let groups = CGFloat(items.count) * Horizontal.group
        let separators = CGFloat(max(0, items.count - 1)) * Horizontal.separator
        return CGSize(width: 2 * Horizontal.margin + groups + separators + Horizontal.credits, height: 48)
    }

    func description(language: AppLanguage, includeCredits: Bool = true) -> String {
        if let missingQuota { return missingQuota.label(language: language) }
        var parts = items.map { item in
            let title = L10n.text(item.label, language: language)
            let reset = HUDFormatters.fullResetText(item.window?.resetsAt)
            return "\(title)  \(item.percent)  ·  \(reset)"
        }
        if stale {
            parts.append(language == .chinese ? "额度未更新，点按查看详情" : "Quota out of date. Open for details.")
        }
        if includeCredits { parts.append(creditDescription(language: language)) }
        return parts.joined(separator: "\n")
    }
}
