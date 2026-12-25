import SwiftUI

enum AppPreferencesMigration {
    private static let obsoleteActivityEffectKey = "appearance.activity.effect"
    private static let obsoleteRailStyleKey = "appearance.rail.style"

    static func apply(to defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: obsoleteActivityEffectKey)
        defaults.removeObject(forKey: obsoleteRailStyleKey)
        for key in ["subscription.apple.review", "usage.display.source", "usage.selected.provider",
                    "claude.monitoring.enabled", "claude.oauth.enabled"] where defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    func resolvedColorScheme(system: ColorScheme) -> ColorScheme {
        colorScheme ?? system
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case english
    case chinese

    var id: String { rawValue }
}

enum L10n {
    static func text(_ key: Key, language: AppLanguage) -> String {
        switch language {
        case .english:
            return key.english
        case .chinese:
            return key.chinese
        }
    }

    enum Key {
        case fiveHour
        case fiveHourCompact
        case weekly
        case resetCredits
        case tokenUsage
        case tokenUnavailable
        case sevenDayTotal
        case dailyAverage
        case collectingData
        case noTokenTrend
        case lifetime
        case peakDay
        case streak
        case daySuffix
        case quotaRestores
        case currentPlan
        case unavailable
        case remaining
        case refresh
        case refreshInterval
        case expanded
        case collapsed
        case refreshHint
        case minuteUnit
        case currentSource
        case recentIssue
        case lastSynced
        case startup
        case launchAtLogin
        case collapsedByDefault
        case appearance
        case theme
        case restoreSevenDays
        case restoreSevenDaysCompact
        case language
        case system
        case light
        case dark
        case englishLanguage
        case chineseLanguage
        case version
        case currentVersion
        case updateMethod
        case manualReplacement
        case refreshNow
        case expand
        case collapse
        case quit

        var english: String {
            switch self {
            case .fiveHour: return "5-hour"
            case .fiveHourCompact: return "5h"
            case .weekly: return "Weekly"
            case .resetCredits: return "Reset credits"
            case .tokenUsage: return "Token usage"
            case .tokenUnavailable: return "Token data temporarily unavailable"
            case .sevenDayTotal: return "7D total"
            case .dailyAverage: return "Daily avg"
            case .collectingData: return "Collecting daily data"
            case .noTokenTrend: return "No daily usage data"
            case .lifetime: return "Lifetime"
            case .peakDay: return "Peak day"
            case .streak: return "Streak"
            case .daySuffix: return "d"
            case .quotaRestores: return "Resets"
            case .currentPlan: return "Current plan"
            case .unavailable: return "Unavailable"
            case .remaining: return "left"
            case .refresh: return "Refresh"
            case .refreshInterval: return "Refresh interval"
            case .expanded: return "Expanded"
            case .collapsed: return "Collapsed"
            case .refreshHint: return "This interval applies when the HUD is collapsed or expanded. The default is 2 minutes."
            case .minuteUnit: return "min"
            case .currentSource: return "Current source"
            case .recentIssue: return "Recent issue"
            case .lastSynced: return "Last synced"
            case .startup: return "Startup"
            case .launchAtLogin: return "Start automatically after login"
            case .collapsedByDefault: return "The HUD opens collapsed by default."
            case .appearance: return "Appearance"
            case .theme: return "Theme"
            case .restoreSevenDays: return "Restore latest 7 days"
            case .restoreSevenDaysCompact: return "7D"
            case .language: return "Language"
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
            case .englishLanguage: return "English"
            case .chineseLanguage: return "Chinese"
            case .version: return "Version"
            case .currentVersion: return "Current version"
            case .updateMethod: return "Update method"
            case .manualReplacement: return "Manual app replacement"
            case .refreshNow: return "Refresh Now"
            case .expand: return "Expand"
            case .collapse: return "Collapse"
            case .quit: return "Quit"
            }
        }

        var chinese: String {
            switch self {
            case .fiveHour: return "5 小时剩余"
            case .fiveHourCompact: return "5 小时"
            case .weekly: return "周额度"
            case .resetCredits: return "可用重置次数"
            case .tokenUsage: return "Token 使用量"
            case .tokenUnavailable: return "Token 数据暂不可用"
            case .sevenDayTotal: return "近 7 日"
            case .dailyAverage: return "日均"
            case .collectingData: return "每日数据积累中"
            case .noTokenTrend: return "暂无每日使用数据"
            case .lifetime: return "累计"
            case .peakDay: return "峰值日"
            case .streak: return "连续"
            case .daySuffix: return "天"
            case .quotaRestores: return "额度恢复"
            case .currentPlan: return "套餐类型"
            case .unavailable: return "暂无数据"
            case .remaining: return "剩余"
            case .refresh: return "刷新"
            case .refreshInterval: return "刷新频率"
            case .expanded: return "展开态"
            case .collapsed: return "收起态"
            case .refreshHint: return "收起和展开都使用这个刷新频率，默认 2 分钟。"
            case .minuteUnit: return "分钟"
            case .currentSource: return "当前数据来源"
            case .recentIssue: return "最近问题"
            case .lastSynced: return "最后同步"
            case .startup: return "启动"
            case .launchAtLogin: return "登录后自动启动"
            case .collapsedByDefault: return "HUD 默认以收起态打开。"
            case .appearance: return "外观"
            case .theme: return "颜色主题"
            case .restoreSevenDays: return "恢复最近 7 日"
            case .restoreSevenDaysCompact: return "近7日"
            case .language: return "语言"
            case .system: return "随系统"
            case .light: return "浅色"
            case .dark: return "深色"
            case .englishLanguage: return "英文"
            case .chineseLanguage: return "中文"
            case .version: return "版本"
            case .currentVersion: return "当前版本"
            case .updateMethod: return "更新方式"
            case .manualReplacement: return "手动替换应用"
            case .refreshNow: return "立即刷新"
            case .expand: return "展开"
            case .collapse: return "收起"
            case .quit: return "退出"
            }
        }
    }
}
