import AppKit
import Foundation
import ServiceManagement
import UserNotifications

/// Notifications and login items only work from a real .app bundle, not from `swift run`.
private var isBundledApp: Bool {
    Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
}

enum Notifier {
    static func requestAuthorization() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: "low-space", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum LoginItem {
    static var isAvailable: Bool { isBundledApp }

    static var isEnabled: Bool {
        isBundledApp && SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard isBundledApp else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

#if DEBUG
/// Debug builds: `-OpenMenuBarWindow YES` opens the menu bar window at launch, as clicking the menu bar item
/// does, so it can be checked and captured without a click. `-ExpandCategories worktrees,xcode` opens those
/// categories' lists (`all` for every one).
@MainActor
enum MenuBarWindow {
    static func expandedCategories(in categories: [String]) -> Set<String> {
        guard let asked = UserDefaults.standard.string(forKey: "ExpandCategories") else { return [] }
        let ids = Set(asked.split(separator: ",").map(String.init))
        return ids.contains("all") ? Set(categories) : ids
    }

    static func openIfAsked() {
        guard UserDefaults.standard.bool(forKey: "OpenMenuBarWindow") else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for window in NSApp.windows where window.className.contains("StatusBarWindow") {
                if let button = window.contentView.flatMap(statusButton(in:)) {
                    button.performClick(nil)
                    return
                }
            }
        }
    }

    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        return view.subviews.lazy.compactMap(statusButton(in:)).first
    }
}
#endif

#if DEBUG
import SwiftUI

/// Debug builds: pictures of the menu bar window without the menu bar, for checks and screenshots.
/// `-SnapshotAtLaunch <file.png>` writes it right at launch (the last scan, dimmed), `-SnapshotDuringScan <file.png>`
/// 20 seconds into the scan, `-SnapshotAfterScan <file.png>` once it's done; `-SnapshotFullList YES` shows the
/// whole list; `-SnapshotEachDisk YES` adds one with each disk picked (`<file>-1.png`...) and Settings
/// (`<file>-settings.png`); `-SnapshotAppearance dark|light` picks the look, `-QuitAfterSnapshot YES` quits after.
@MainActor
enum PopoverSnapshot {
    static func writeIfAsked(_ key: String, model: AppModel) async {
        guard let path = UserDefaults.standard.string(forKey: key) else { return }
        await write(PopoverView().environment(model), to: path)
        guard UserDefaults.standard.bool(forKey: "SnapshotEachDisk") else { return }
        let base = (path as NSString).deletingPathExtension
        for (index, disk) in model.panel.all.enumerated() {
            model.panel.toggle(disk)
            await write(PopoverView().environment(model), to: "\(base)-\(index + 1).png")
        }
        model.panel.showAll()
        await write(SettingsView().environment(model), to: "\(base)-settings.png")
    }

    private static func write(_ view: some View, to path: String) async {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: 0, width: 440, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        switch UserDefaults.standard.string(forKey: "SnapshotAppearance") {
        case "dark": window.appearance = NSAppearance(named: .darkAqua)
        case "light": window.appearance = NSAppearance(named: .aqua)
        default: break
        }
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hosting
        window.orderFrontRegardless()
        // Two layout rounds: the list measures itself, then the window takes the content's height.
        for _ in 0..<3 {
            try? await Task.sleep(for: .milliseconds(400))
            window.setContentSize(hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
        }
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        window.orderOut(nil)
    }

    static func quitIfAsked() {
        if UserDefaults.standard.bool(forKey: "QuitAfterSnapshot") { NSApp.terminate(nil) }
    }
}
#endif
