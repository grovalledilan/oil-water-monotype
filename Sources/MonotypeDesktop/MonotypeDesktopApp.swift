import SwiftUI
import AppKit
import MonotypeUI

/// macOS desktop entry point runnable directly via `swift run MonotypeDesktop` without Xcode.app.
@main
struct MonotypeDesktopApp: App {
    @NSApplicationDelegateAdaptor(DesktopAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Oil-Water Monotype Studio") {
            StudioView()
                .frame(minWidth: 960, minHeight: 680)
        }
        .defaultSize(width: 1280, height: 860)
    }
}

final class DesktopAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensures `swift run MonotypeDesktop` opens a foreground focusable macOS GUI window.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
