import ApplicationServices
import AppKit

enum AccessibilityPermission {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Asks macOS to show its own permission dialog and to list this app under Accessibility.
    static func prompt() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

enum SystemSettingsLinks {
    static func openAccessibility() {
        open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!,
            fallback: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        )
    }

    static func openLoginItems() {
        open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
    }

    static func open(_ url: URL, fallback: URL? = nil) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            guard error != nil, let fallback else { return }
            NSWorkspace.shared.open(fallback, configuration: configuration)
        }
    }
}
