import AppKit
import OSLog
import SwiftUI

/// The HUD owns one floating window. Create the settings window only in
/// response to a user action, including when launched as a login item.
@main
@MainActor
enum CodexUsageHUDApp {
    static func main() {
        let application = NSApplication.shared
        AppPreferencesMigration.apply()
#if DEBUG
        if let scenario = DemoPresentation.scenarioFromEnvironment {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.windowX)
            UserDefaults.standard.removeObject(forKey: DefaultsKey.windowY)
            UserDefaults.standard.set(HUDSnapEdge.right.rawValue, forKey: DefaultsKey.snapEdge)
            if let visibleFrame = NSScreen.main?.visibleFrame {
                UserDefaults.standard.set(visibleFrame.midY, forKey: DefaultsKey.railMidY)
            }
            UserDefaults.standard.set(
                scenario == .idle || scenario == .stale || scenario == .weeklyOnlyCollapsed || scenario == .running || scenario == .runningWithCompletion || scenario == .needsConfirmation || scenario == .singleTaskCompleted,
                forKey: DefaultsKey.collapsed)
            UserDefaults.standard.set(AppTheme.dark.rawValue, forKey: DefaultsKey.theme)
            UserDefaults.standard.set(AppLanguage.english.rawValue, forKey: DefaultsKey.language)
            UserDefaults.standard.set(false, forKey: DefaultsKey.launchAtLogin)
        }
#endif
        LaunchAtLoginService.registerDefaults()
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

/// A native borderless window can opt into keyboard focus. A hidden system
/// title bar would intercept events over the first row of HUD controls.
@MainActor
final class HUDWindow: NSWindow {
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = UsageViewModel()
    private var hud: HUDWindow?
    private var preferences: NSWindow?
    private let logger = Logger(subsystem: AppMetadata.bundleIdentifier, category: "app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        logger.info("Application did finish launching")
        NSApp.setActivationPolicy(.accessory)
#if DEBUG
        if DemoPresentation.scenarioFromEnvironment == nil {
            LaunchAtLoginService.collapseOnLaunch()
            LaunchAtLoginService.syncWithPreference()
        }
#else
        LaunchAtLoginService.collapseOnLaunch()
        LaunchAtLoginService.syncWithPreference()
#endif
        installCommands()
        let window = HUDWindow(contentRect: NSRect(x: 0, y: 0, width: 48, height: 180),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isRestorable = false
        window.center()
        let host = NSHostingView(rootView: HUDView(viewModel: viewModel, openSettings: { [weak self] in
            self?.showSettings()
        }))
        host.sizingOptions = []
        window.contentView = host
        hud = window
        window.orderFrontRegardless()
        viewModel.start()
#if DEBUG
        if DemoPresentation.scenarioFromEnvironment == .settings {
            showSettings()
        }
#endif
    }

    private var language: AppLanguage {
        .init(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.language) ?? "") ?? .english
    }

    private func installCommands() {
        let menu = NSMenu()
        let root = menu.addItem(withTitle: "Codex Usage HUD", action: nil, keyEquivalent: "")
        let items = NSMenu()
        menu.setSubmenu(items, for: root)
        items.addItem(withTitle: language == .chinese ? "设置…" : "Settings…",
                      action: #selector(showSettings), keyEquivalent: ",").target = self
        items.addItem(withTitle: L10n.text(.refreshNow, language: language),
                      action: #selector(refresh), keyEquivalent: "r").target = self
        items.addItem(withTitle: L10n.text(.collapse, language: language),
                      action: #selector(closeOrCollapse), keyEquivalent: "w").target = self
        items.addItem(.separator())
        items.addItem(withTitle: L10n.text(.quit, language: language) + " Codex Usage HUD",
                      action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu()
        edit.addItem(withTitle: language == .chinese ? "复制" : "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: language == .chinese ? "全选" : "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.setSubmenu(edit, for: menu.addItem(withTitle: language == .chinese ? "编辑" : "Edit", action: nil, keyEquivalent: ""))
        NSApp.mainMenu = menu
    }

    @objc private func refresh() { viewModel.refreshNow() }

    @objc private func closeOrCollapse() {
        if let preferences, preferences.isKeyWindow {
            preferences.performClose(nil)
        } else {
            (hud?.delegate as? HUDWindowView)?.collapseDetails()
        }
    }

    @objc private func showSettings() {
        if preferences == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 494),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.contentView = NSHostingView(rootView: SettingsView(viewModel: viewModel))
            window.center()
            preferences = window
        }
        preferences?.title = language == .chinese ? "Codex Usage HUD 设置" : "Codex Usage HUD Settings"
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hud?.orderFrontRegardless()
        return true
    }
}
