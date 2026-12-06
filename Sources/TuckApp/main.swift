import AppKit
import TuckCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let prefs = Preferences.shared
        prefs.applyAppearance()
        AppModel.shared.start()
        StatusMenu.shared.install()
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
        if !prefs.onboarded {
            OnboardingWindow.shared.show()
        } else if let err = AppModel.shared.storeError {
            let a = NSAlert()
            a.messageText = "Tuck couldn't open its history"
            a.informativeText = err
            a.runModal()
        }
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
