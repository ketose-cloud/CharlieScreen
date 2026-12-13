import AppKit

@main
@MainActor
enum CharlieScreenApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)   // Mini-Fenster + Dock-Symbol, zusätzlich Symbol in der Menüleiste
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
