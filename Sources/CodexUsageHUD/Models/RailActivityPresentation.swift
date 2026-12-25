import Foundation

/// The ring describes current work. The center or badge counts unread results
/// for Codex tasks, excluding quota resets and individual child agents.
struct RailActivityPresentation: Equatable {
    enum Center: Equatable {
        case mark
        case completed(String)
        case question
        case error
    }

    let center: Center
    let badge: String?

    var centerCount: String? {
        if case .completed(let text) = center { return text }
        return nil
    }

    init(theme: ActivityVisualTheme?, unread: Int) {
        let count = unread > 0 ? (unread > 99 ? "99+" : String(unread)) : nil
        switch theme {
        case .attention: center = .question
        case .error: center = .error
        case .thinking: center = .mark
        case .completion, nil: center = count.map(Center.completed) ?? .mark
        }
        badge = theme == .thinking || theme == .attention || theme == .error ? count : nil
    }
}
