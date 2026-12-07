import AppKit
import TuckCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let prefs = Preferences.shared
        prefs.applyAppearance()
        AppModel.shared.start()
        StatusMenu.shared.install()
        NSApp.mainMenu = Self.editMenu()
        PanelController.shared.prepare()
        HotKeys.shared.register(.quickPanel) { PanelController.shared.toggle() }
        HotKeys.shared.register(.pause) {
            let m = AppModel.shared
            if m.isPaused { m.resume(); ToastWindow.shared.show("Capture resumed") } else { m.pause(minutes: nil); ToastWindow.shared.show("Capture paused") }
        }
        HotKeys.shared.register(.ignoreNext) {
            AppModel.shared.skipNextCopy()
            ToastWindow.shared.show("The next copy won't be saved")
        }
        DistributedNotificationCenter.default().addObserver(forName: TuckNotification.open, object: nil, queue: .main) { n in
            let q = n.userInfo?["query"] as? String ?? ""
            MainActor.assumeIsolated {
                PanelController.shared.show()
                if !q.isEmpty { PanelController.shared.state.query = q }
            }
        }
        SelfTest.runIfRequested()
        if !prefs.onboarded {
            OnboardingWindow.shared.show()
        } else if let err = AppModel.shared.storeError {
            let a = NSAlert()
            a.messageText = "Tuck couldn't open its history"
            a.informativeText = err
            a.runModal()
        }
    }

    /// Tuck shows no menu bar, but text fields only get ⌘A, ⌘C, ⌘V, ⌘X and
    /// ⌘Z through an Edit menu.
    static func editMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu(title: "Tuck")
        appItem.submenu?.addItem(withTitle: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }

    /// Opening Tuck again (from Finder or Spotlight) shows the quick panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PanelController.shared.show()
        return false
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
    withExtendedLifetime(delegate) {}
}
