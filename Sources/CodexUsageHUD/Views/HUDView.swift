import AppKit
import SwiftUI

struct HUDView: View {
    @ObservedObject var viewModel: UsageViewModel
    let openSettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var appearance = SystemAppearanceMonitor()
    @AppStorage(DefaultsKey.collapsed) private var collapsed = true
    @AppStorage(DefaultsKey.theme) private var theme = AppTheme.system.rawValue
    @AppStorage(DefaultsKey.language) private var language = AppLanguage.english.rawValue
    @AppStorage(DefaultsKey.snapEdge) private var edge = HUDSnapEdge.right.rawValue
    @HUDState private var selectedRange: TokenChartRange? = .sevenDays
    @HUDState private var customViewport: TokenChartViewport?
    @HUDState private var chartActive = false
    @HUDState private var showTokens = false
    @HUDState private var showAccount = false
    @HUDState private var pinned = false
    @HUDState private var usableHeight: CGFloat?

    private var appLanguage: AppLanguage { AppLanguage(rawValue: language) ?? .english }
    private var scheme: ColorScheme {
        (AppTheme(rawValue: theme) ?? .system).resolvedColorScheme(system: appearance.colorScheme)
    }

    private func expand() {
        // Only an explicit open may take focus. Background sync and startup never do.
        NSApp.activate(ignoringOtherApps: true)
        collapsed = false
    }

    private func collapse() {
        pinned = false
        chartActive = false
        collapsed = true
    }

    var body: some View {
        let rail = HUDRailModel(provider: .codex, snapshot: viewModel.snapshot,
                                stale: viewModel.staleQuota, refreshFailed: viewModel.lastError != nil,
                                loadingWindow: viewModel.loadingWindow)
        let detail = HUDDetailModel(rail: rail, activity: viewModel.activitySummary, language: appLanguage,
                                    tokensOpen: showTokens, accountOpen: showAccount,
                                    accountEmail: viewModel.snapshot?.accountEmail,
                                    hasTokenHistory: viewModel.codexTokenTrend.hasSourceData,
                                    availableHeight: usableHeight)
        let configuration = HUDPanelConfiguration(
            contentSize: collapsed ? rail.contentSize : detail.size,
            collapsed: collapsed, light: scheme == .light, reducesMotion: reduceMotion)
        FloatingWindowConfigurator(
            configuration: configuration,
            content: AnyView(Group {
                if collapsed {
                    compact(rail, horizontal: false)
                } else {
                    HUDDetails(viewModel: viewModel, model: detail, edge: HUDSnapEdge(rawValue: edge) ?? .right,
                               pinned: $pinned, showTokens: $showTokens, showAccount: $showAccount,
                               selectedRange: $selectedRange, customViewport: $customViewport, chartActive: $chartActive,
                               settings: openSettings, collapse: collapse)
                }
            }
            .frame(width: configuration.contentSize.width, height: configuration.contentSize.height)
            .environment(\.colorScheme, scheme)),
            horizontal: collapsed ? (rail.horizontalContentSize, AnyView(compact(rail, horizontal: true))) : nil,
            railSize: rail.contentSize, horizontalRailSize: rail.horizontalContentSize,
            preventsAutoCollapse: pinned || chartActive, onCollapse: collapse)
            .ignoresSafeArea()
            .frame(minWidth: 1, maxWidth: .infinity, minHeight: 1, maxHeight: .infinity)
            .preferredColorScheme(scheme)
            .onChange(of: viewModel.snapshot?.account) { _, _ in
                showAccount = false
                showTokens = false
                selectedRange = .sevenDays
                customViewport = nil
                chartActive = false
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { event in
                if let window = event.object as? HUDWindow { updateScreen(window.screen) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                updateScreen(NSApp.windows.first(where: { $0 is HUDWindow })?.screen)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                chartActive = false
            }
    }

    private func updateScreen(_ screen: NSScreen?) {
        guard let screen else { return }
        let height = HUDWindowPlacement.usableFrame(screen: screen.frame, visible: screen.visibleFrame).height
        if usableHeight != height { usableHeight = height }
    }

    private func compact(_ rail: HUDRailModel, horizontal: Bool) -> some View {
        HUDRailView(model: rail, horizontal: horizontal, activity: viewModel.activitySummary,
                    language: appLanguage, light: scheme == .light, permitsActiveWork: viewModel.permitsActiveWork,
                    lowPower: viewModel.conservesEnergy, reducesMotion: reduceMotion,
                    onExpand: expand)
            .equatable()
            .environment(\.colorScheme, scheme)
            .contextMenu {
                Button(L10n.text(.expand, language: appLanguage)) { expand() }
                Button(L10n.text(.refreshNow, language: appLanguage)) { viewModel.refreshNow() }
                Button(appLanguage == .chinese ? "设置…" : "Settings…") {
                    openSettings()
                }
                Divider()
                Button(L10n.text(.quit, language: appLanguage)) { NSApp.terminate(nil) }
            }
    }
}
