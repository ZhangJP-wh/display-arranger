import AppKit
import Foundation

@main
enum ScreenLightHelperMain {
    static func main() {
        if CommandLine.arguments.contains("--listen") {
            ScreenLightServer.shared.start()
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.run()
        } else {
            HelperAgent.install()
            exit(0)
        }
    }
}
