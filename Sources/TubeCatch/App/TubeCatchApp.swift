import AppKit
import SwiftUI
import TubeCatchCore

@main
struct TubeCatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("TubeCatch") {
            ContentView(store: store)
                .frame(minWidth: 1080, minHeight: 720)
                .onAppear { appDelegate.store = store }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            SidebarCommands()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AppStore?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.info("[App] terminate cleanup=running-processes")
        DownloadProcessRegistry.shared.terminateAll()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await store?.shutdown()
            await DouyinChromeDownloadService.shared.close()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
