import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: UsageViewModel
    @StateObject private var systemAppearance = SystemAppearanceMonitor()
    @AppStorage(DefaultsKey.refreshSeconds) private var refreshSeconds = 120.0
    @AppStorage(DefaultsKey.launchAtLogin) private var launchAtLogin = true
    @AppStorage(DefaultsKey.theme) private var theme = AppTheme.system.rawValue
    @AppStorage(DefaultsKey.language) private var language = AppLanguage.english.rawValue

    private var appTheme: AppTheme {
        AppTheme(rawValue: theme) ?? .system
    }

    private var appLanguage: AppLanguage {
        AppLanguage(rawValue: language) ?? .english
    }

    private var effectiveColorScheme: ColorScheme {
        appTheme.resolvedColorScheme(system: systemAppearance.colorScheme)
    }

    var body: some View {
        Form {
            Section(L10n.text(.appearance, language: appLanguage)) {
                Picker(L10n.text(.theme, language: appLanguage), selection: $theme) {
                    Text(L10n.text(.system, language: appLanguage)).tag(AppTheme.system.rawValue)
                    Text(L10n.text(.light, language: appLanguage)).tag(AppTheme.light.rawValue)
                    Text(L10n.text(.dark, language: appLanguage)).tag(AppTheme.dark.rawValue)
                }
                Picker(L10n.text(.language, language: appLanguage), selection: $language) {
                    Text(L10n.text(.englishLanguage, language: appLanguage)).tag(AppLanguage.english.rawValue)
                    Text(L10n.text(.chineseLanguage, language: appLanguage)).tag(AppLanguage.chinese.rawValue)
                }
            }

            Section(L10n.text(.refresh, language: appLanguage)) {
                Stepper(value: $refreshSeconds, in: 120...1800, step: 60) {
                    Text("\(L10n.text(.refreshInterval, language: appLanguage)): \(Int(refreshSeconds / 60)) \(L10n.text(.minuteUnit, language: appLanguage))")
                }
                .onChange(of: refreshSeconds) { _, _ in
                    viewModel.refreshSettingsChanged()
                }

                Text(L10n.text(.refreshHint, language: appLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.text(.startup, language: appLanguage)) {
                Toggle(L10n.text(.launchAtLogin, language: appLanguage), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        LaunchAtLoginService.setEnabled(newValue)
                    }
                Text(L10n.text(.collapsedByDefault, language: appLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.text(.version, language: appLanguage)) {
                LabeledContent(L10n.text(.currentVersion, language: appLanguage), value: AppMetadata.version)
                LabeledContent(L10n.text(.updateMethod, language: appLanguage), value: L10n.text(.manualReplacement, language: appLanguage))
            }

            Section {
                Button(L10n.text(.refreshNow, language: appLanguage)) {
                    viewModel.refreshNow()
                }
                .disabled(viewModel.isRefreshing)
            }
        }
        .formStyle(.grouped)
        .background(SettingsScrollViewConfigurator())
        .padding()
        .frame(width: 420, height: 494)
        .preferredColorScheme(effectiveColorScheme)
    }

}

private struct SettingsScrollViewConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> SettingsScrollViewProbe {
        let view = SettingsScrollViewProbe()
        view.onAttach = configureScrollView
        return view
    }

    func updateNSView(_ nsView: SettingsScrollViewProbe, context: Context) {
        nsView.onAttach = configureScrollView
        nsView.configureWhenAttached()
    }

    private func configureScrollView(from probe: NSView) {
        guard let contentView = probe.window?.contentView else { return }

        for scrollView in contentView.descendants.compactMap({ $0 as? NSScrollView }) {
            scrollView.borderType = .noBorder
            scrollView.drawsBackground = false
            scrollView.scrollerStyle = .overlay

            if !(scrollView.verticalScroller is SettingsTracklessScroller) {
                let scroller = SettingsTracklessScroller(frame: .zero)
                scroller.controlSize = scrollView.verticalScroller?.controlSize ?? .regular
                scrollView.verticalScroller = scroller
            }
        }
    }
}

private final class SettingsTracklessScroller: NSScroller {
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        drawKnob()
    }
}

private final class SettingsScrollViewProbe: NSView {
    var onAttach: ((NSView) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWhenAttached()
    }

    func configureWhenAttached() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            onAttach?(self)
        }
    }
}

private extension NSView {
    var descendants: [NSView] {
        subviews + subviews.flatMap(\.descendants)
    }
}
