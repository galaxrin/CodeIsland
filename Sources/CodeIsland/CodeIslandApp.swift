import SwiftUI

@main
struct CodeIslandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var l10n = L10n.shared

    var body: some Scene {
        // No `Settings` scene: SwiftUI synthesises a window for it, and the
        // empty one pops up next to the real settings window the moment the
        // app flips to .regular. A placeholder WindowGroup keeps the App
        // valid (commands still attach) without that second window.
        WindowGroup(id: "placeholder") {
            EmptyView()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(l10n["settings_ellipsis"]) {
                    SettingsWindowController.shared.show()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
