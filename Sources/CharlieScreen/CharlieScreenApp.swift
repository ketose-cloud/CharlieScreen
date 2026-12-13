import AppKit

@main
@MainActor
enum CharlieScreenApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // nur Menüleiste, kein Dock-Symbol
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
