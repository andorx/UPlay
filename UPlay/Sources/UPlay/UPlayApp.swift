import AppKit
import SwiftUI

@main
struct UPlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var audioPlayer = AudioPlayerService()
    @StateObject private var ytService = YouTubeService()
    @StateObject private var groupStore = URLGroupStore()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(audioPlayer)
                .environmentObject(ytService)
                .environmentObject(groupStore)
                .frame(minWidth: 800, minHeight: 600)
                .background(WindowCloseInterceptor())
        }

        MenuBarExtra {
            MenubarPlayerMenu()
                .environmentObject(audioPlayer)
        } label: {
            MenubarExtraLabel(audioPlayer: audioPlayer)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, @unchecked Sendable {
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }
}

@MainActor func showMainWindow() {
    if NSApp.activationPolicy() == .accessory {
        // Transition from accessory → regular.
        // Escape the MenuBarExtra menu-tracking run loop first,
        // then use NSWorkspace.openApplication to activate through
        // the same system path as clicking the dock icon.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.setActivationPolicy(.regular)

            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(
                at: Bundle.main.bundleURL,
                configuration: config
            ) { _, _ in }
        }
    } else {
        // Already regular (e.g. called from applicationShouldHandleReopen
        // after dock-icon click or after the openApplication call above).
        for window in NSApp.windows where window.canBecomeMain {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Intercepts the window close button / Cmd+W to hide the window
/// instead of destroying it, then switches the dock icon off.
struct WindowCloseInterceptor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            context.coordinator.originalDelegate = window.delegate
            window.delegate = context.coordinator
        }
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, NSWindowDelegate {
        var originalDelegate: NSWindowDelegate?

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            sender.orderOut(nil)
            DispatchQueue.main.async {
                NSApp.setActivationPolicy(.accessory)
            }
            return false
        }

        // Forward everything else to SwiftUI's original delegate
        override func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) { return true }
            return originalDelegate?.responds(to: aSelector) ?? false
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if originalDelegate?.responds(to: aSelector) == true {
                return originalDelegate
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}

