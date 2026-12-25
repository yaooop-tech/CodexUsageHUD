import AppKit

/// Navigation is only offered when the app that handles Codex tasks is installed.
struct CodexDesktop {
    let url: URL
    let name: String

    @MainActor static func installed() -> Self? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") else {
            return nil
        }
        let name = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        return Self(url: url, name: name ?? url.deletingPathExtension().lastPathComponent)
    }

    @MainActor func open() {
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
