import AppKit

struct HUDDetailModel {
    struct Status: Identifiable, Equatable {
        let id: AgentActivityState
        let symbol: String
        let label: String
    }

    let rail: HUDRailModel
    let language: AppLanguage
    let statuses: [Status]
    let tokensOpen: Bool
    let accountOpen: Bool
    let accountEmail: String?
    let hasTokenHistory: Bool
    let availableHeight: CGFloat?

    init(rail: HUDRailModel, activity: AgentActivitySummary, language: AppLanguage,
         tokensOpen: Bool, accountOpen: Bool, accountEmail: String?, hasTokenHistory: Bool,
         availableHeight: CGFloat? = nil) {
        self.rail = rail
        self.language = language
        self.hasTokenHistory = hasTokenHistory
        self.tokensOpen = tokensOpen && hasTokenHistory
        let address = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountEmail = address?.isEmpty == false ? address : nil
        self.accountOpen = accountOpen && self.accountEmail != nil
        self.availableHeight = availableHeight
        let cn = language == .chinese
        var result = [Status]()
        func add(_ state: AgentActivityState, _ symbol: String, _ n: Int, _ zh: String, _ en: String) {
            if n > 0 {
                result.append(Status(id: state, symbol: symbol, label: cn ? "\(n) 项\(zh)" : "\(n) \(en)"))
            }
        }
        add(.error, "exclamationmark.circle.fill", activity.errorCount, "出错", "failed")
        add(.attention, "questionmark.circle.fill", activity.attentionCount, "需要确认", "awaiting input")
        add(.thinking, "circle.dotted", activity.thinkingCount, "运行中", "running")
        add(.unread, "checkmark.circle.fill", activity.unreadCompletionCount, "已完成，待查看", "completed · unread")
        statuses = result.isEmpty ? [Status(id: .idle, symbol: "moon", label: cn ? "当前没有任务" : "No active tasks")] : result
    }

    static let emailHeight: CGFloat = 26
    static let syncHeight: CGFloat = 26
    var quotas: [HUDRailModel.Item] { rail.missingQuota == nil ? rail.items : [] }
    var showsTasks: Bool { rail.missingQuota != .signIn || statuses.first?.id != .idle }
    var taskHeight: CGFloat { showsTasks ? CGFloat(statuses.count) * 22 + 14 : 0 }
    var warningHeight: CGFloat { rail.stale ? (rail.missingQuota == .signIn ? 40 : 32) : 0 }
    var naturalHeight: CGFloat {
        let header: CGFloat = 8 + 30 + 8
        let state = taskHeight + warningHeight + 5
        let quotaHeight = CGFloat(quotas.count) * 68
        let tokens: CGFloat = hasTokenHistory ? 34 + (tokensOpen ? 204 : 0) : 0
        let account: CGFloat = accountEmail != nil ? 34 + (accountOpen ? Self.emailHeight : 0)
                                                  : (rail.stale ? 0 : Self.syncHeight)
        return header + state + quotaHeight + tokens + account + 8
    }

    @MainActor var size: CGSize {
        CGSize(width: 360, height: min(naturalHeight, max(120, (availableHeight ?? NSScreen.main?.visibleFrame.height ?? 800) - 12)))
    }
}

extension HUDSnapEdge {
    var collapseSymbol: String {
        switch self {
        case .top: "chevron.up"
        case .bottom: "chevron.down"
        case .left: "chevron.left"
        case .right: "chevron.right"
        }
    }
}
