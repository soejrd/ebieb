import AppKit
import EbiebCore
import ServiceManagement
import SwiftUI
import UserNotifications

/// Keeps the app in the background, like a program in the Windows tray: an icon in the menu bar,
/// and only a Dock icon while its window is open.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the menu bar icon, which exists for as long as the app runs.
    static var openWindow: (() -> Void)? {
        didSet { if wantsWindow { showWindow() } }
    }
    private static var wantsWindow = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                if window?.identifier?.rawValue.contains(EbiebApp.windowID) == true { NSApp.setActivationPolicy(.accessory) }
            }
        }

        LoginItem.registerIfWanted()
        AppModel.shared.start()
        if Self.startedInBackground { NSApp.setActivationPolicy(.accessory) } else { Self.showWindow() }
    }

    /// True when macOS started the app at login, rather than a person opening it.
    private static var startedInBackground: Bool {
        if CommandLine.arguments.contains("--achtergrond") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    static func showWindow() {
        guard let openWindow else { wantsWindow = true; return }
        wantsWindow = false
        NSApp.setActivationPolicy(.regular)
        openWindow()
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again (Launchpad, Finder, Dock) while it's in the background.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.showWindow()
        return false
    }

    // MARK: - New books

    static func notify(_ announcement: Announcement) {
        guard !NSApp.isActive else { showWindow(); return }
        let title = announcement.title, body = announcement.summary
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else {
                showWindow() // Notifications are off, so this is the only way to be noticed.
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            NSApp.requestUserAttention(.criticalRequest) // Bounces the Dock icon, if there is one.
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { Self.showWindow() }
    }
}

/// Starting at login. Only for the installed app, so builds and demos never register themselves.
enum LoginItem {
    static var isInstalled: Bool {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().path
        return ProcessInfo.processInfo.environment["EBIEB_TESTMAP"] == nil
            && (folder == "/Applications" || folder == NSHomeDirectory() + "/Applications")
    }

    private static let offKey = "startNotAtLogin"

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func registerIfWanted() {
        guard isInstalled, !UserDefaults.standard.bool(forKey: offKey), !isOn,
              // Switched off in System Settings: leave it off.
              SMAppService.mainApp.status != .requiresApproval else { return }
        try? SMAppService.mainApp.register()
    }

    static func set(_ on: Bool) {
        UserDefaults.standard.set(!on, forKey: offKey)
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }
}

/// The icon in the menu bar. Filled while there's news to read.
struct TrayIcon: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.announcement == nil ? "books.vertical" : "books.vertical.fill")
            .accessibilityLabel("ebieb")
            .onAppear { AppDelegate.openWindow = { openWindow(id: EbiebApp.windowID) } }
    }
}

struct TrayMenu: View {
    let model: AppModel

    var body: some View {
        if let news = model.announcement { Button(news.title) { AppDelegate.showWindow() } }
        Button("Open ebieb") { AppDelegate.showWindow() }
        Button("Controleer boeken…") { model.startDiagnosis() }
        Divider()
        if LoginItem.isInstalled {
            Toggle("Start automatisch met de Mac", isOn: Binding(get: { LoginItem.isOn }, set: { LoginItem.set($0) }))
        }
        Button("Stop ebieb") { NSApp.terminate(nil) }
    }
}
