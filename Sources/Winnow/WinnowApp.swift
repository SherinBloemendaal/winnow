import AppKit
import SwiftUI
import WinnowKit

@main
struct WinnowApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        Window(L("Winnow"), id: "main") {
            ContentView(app: appDelegate.app)
                .frame(minWidth: 900, minHeight: 560)
                .tint(Theme.accent)
                .windowFullScreenBehavior(.disabled)
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L("Check for Updates…")) { appDelegate.updater.checkForUpdates() }
                    .disabled(!appDelegate.updater.canCheckForUpdates)
            }
            MenuCommands(app: appDelegate.app)
        }

        Settings {
            SettingsView(app: appDelegate.app, updater: appDelegate.updater)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Started at launch, so the daily check runs even before a window opens.
    let updater = AppUpdater()
    let app = AppModel()

    /// Apps dropped on the Dock icon or opened with Winnow from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        app.open(urls)
        NSApp.activate()
    }

    /// A removal that is running finishes first: quitting halfway would leave an app half
    /// removed. The quit goes on by itself when the work is done.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        app.whenIdle { NSApp.reply(toApplicationShouldTerminate: true) } ? .terminateNow : .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
