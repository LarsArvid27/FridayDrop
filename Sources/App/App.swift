import SwiftUI
import AppKit
import UserNotifications

extension Notification.Name {
    static let newReleaseDay = Notification.Name("FridayDropNewReleaseDay")
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if DebugLayout.on {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { DebugLayout.dumpWindows() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        ProcessRegistry.shared.terminateAll()
        MainActor.assumeIsolated { JobStore.shared.saveNow() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Rebuilds the views when the language setting changes.
struct LocalizedRoot<Content: View>: View {
    @AppStorage("language") private var language = "system"
    private let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }

    var body: some View {
        content()
            .id(language)
            .environment(\.locale, Lang.locale)
    }
}

@main
struct FridayDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = JobStore.shared

    var body: some Scene {
        Window("Friday Drop", id: "main") {
            LocalizedRoot { ContentView() }
                .environmentObject(store)
                .frame(minWidth: 860, minHeight: 540)
        }
        .defaultSize(width: 1020, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("New Release Day", "Nuevo día de lanzamiento")) {
                    NotificationCenter.default.post(name: .newReleaseDay, object: nil)
                }
                .keyboardShortcut("n")
            }
        }

        Settings {
            LocalizedRoot { SettingsView() }
                .environmentObject(store)
        }

        MenuBarExtra {
            MenuBarView().environmentObject(store)
        } label: {
            Image(systemName: store.isBusy ? "arrow.down.circle.fill" : "arrow.down.circle")
        }
    }
}

struct MenuBarView: View {
    @EnvironmentObject var store: JobStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let job = store.jobs.first(where: { store.isRunning($0.id) }) {
            Text(fmt(L("Downloading %@: %@ of %@", "Descargando %@: %@ de %@"), job.name, String(job.doneCount), String(job.items.count)))
        } else if let next = store.nextScheduled {
            let when = next.state == .retrying ? (next.nextRetry ?? next.date) : next.date
            Text(fmt(L("Next: %@, %@", "Próximo: %@, %@"), next.name, DateText.dayAndTime(when)))
        } else {
            Text(L("Nothing scheduled", "Nada programado"))
        }
        Divider()
        Button(L("Open Friday Drop", "Abrir Friday Drop")) {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if #available(macOS 14.0, *) {
            SettingsLink { Text(L("Settings…", "Ajustes…")) }
        } else {
            Button(L("Settings…", "Ajustes…")) {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
        Divider()
        Button(L("Quit (scheduled downloads won't run)", "Salir (las descargas programadas no se harán)")) {
            NSApp.terminate(nil)
        }
    }
}
