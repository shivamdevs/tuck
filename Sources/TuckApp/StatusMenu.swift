import AppKit
import Combine
import TuckCore

/// The menu bar icon and its menu, rebuilt each time it opens.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    static let shared = StatusMenu()
    private var item: NSStatusItem?
    private var bag: Set<AnyCancellable> = []
    private var shown: [Int: Clip] = [:]

    func install() {
        let prefs = Preferences.shared
        prefs.$showMenuBarIcon.sink { [weak self] on in
            DispatchQueue.main.async { self?.setVisible(on) }
        }.store(in: &bag)
        AppModel.shared.$pausedUntil.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }.store(in: &bag)
    }

    private func setVisible(_ on: Bool) {
        if on, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.button?.setAccessibilityLabel("Tuck")
            let menu = NSMenu()
            menu.delegate = self
            i.menu = menu
            item = i
            updateIcon()
        } else if !on, let i = item {
            NSStatusBar.system.removeStatusItem(i)
            item = nil
        }
    }

    private func updateIcon() {
        item?.button?.image = Brand.menuBarGlyph(paused: AppModel.shared.isPaused)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        shown = [:]
        let model = AppModel.shared
        updateIcon()

        let status = NSMenuItem()
        let count = model.clips.count.formatted()
        let state = model.isPaused ? pausedText(model.pausedUntil) : "Capturing"
        status.attributedTitle = NSAttributedString(string: "\(state) · \(count) clips · \(ByteFormat.string(model.totalBytes))",
                                                    attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
        status.isEnabled = false
        menu.addItem(status)

        let search = NSMenuItem(title: "Search History…", action: #selector(openPanel), keyEquivalent: "v")
        search.keyEquivalentModifierMask = [.command, .shift]
        search.target = self
        search.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        menu.addItem(search)

        let clips = model.ordered
        let pinned = clips.filter(\.pinned).prefix(9)
        let recent = clips.filter { !$0.pinned }.prefix(max(0, 10 - pinned.count))
        var n = 0
        for (title, group) in [("Pinned", Array(pinned)), ("Recent", Array(recent))] where !group.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: title))
            for c in group {
                n += 1
                let label = c.isSecret ? "\(c.title)  ••••••••" : c.title
                let mi = NSMenuItem(title: String(label.prefix(60)), action: #selector(pick(_:)), keyEquivalent: n <= 9 ? "\(n)" : "")
                mi.keyEquivalentModifierMask = .command
                mi.target = self
                mi.tag = n
                mi.image = NSImage(systemSymbolName: Brand.symbol(for: c.kind), accessibilityDescription: c.kind.rawValue)
                mi.toolTip = c.isSecret ? "Touch ID to paste" : nil
                if let app = c.app {
                    mi.attributedTitle = attributed(String(label.prefix(60)), sub: app)
                }
                shown[n] = c
                menu.addItem(mi)
            }
        }
        if clips.isEmpty {
            let empty = NSMenuItem(title: "Nothing copied yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        let all = NSMenuItem(title: "Show All \(count) Clips…", action: #selector(openPanel), keyEquivalent: "")
        all.target = self
        menu.addItem(all)

        menu.addItem(.separator())
        if model.isPaused {
            let r = NSMenuItem(title: "Resume Capture", action: #selector(resume), keyEquivalent: "")
            r.target = self
            menu.addItem(r)
        } else {
            let pause = NSMenuItem(title: "Pause Capture", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (t, m) in [("For 10 Minutes", 10), ("For 1 Hour", 60)] {
                let x = NSMenuItem(title: t, action: #selector(pauseFor(_:)), keyEquivalent: "")
                x.tag = m
                x.target = self
                sub.addItem(x)
            }
            let tm = NSMenuItem(title: "Until Tomorrow", action: #selector(pauseTomorrow), keyEquivalent: "")
            tm.target = self
            sub.addItem(tm)
            let ever = NSMenuItem(title: "Until I Resume", action: #selector(pauseFor(_:)), keyEquivalent: "")
            ever.tag = 0
            ever.target = self
            sub.addItem(ever)
            sub.addItem(.separator())
            let skip = NSMenuItem(title: "Ignore Next Copy", action: #selector(skipNext), keyEquivalent: "")
            skip.target = self
            sub.addItem(skip)
            pause.submenu = sub
            menu.addItem(pause)
        }
        let clear = NSMenuItem(title: "Clear Recent", action: nil, keyEquivalent: "")
        let csub = NSMenu()
        for (t, mins) in [("Last 15 Minutes", 15), ("Last Hour", 60), ("Today", -1), ("All Unpinned…", 0)] {
            let x = NSMenuItem(title: t, action: #selector(clearRecent(_:)), keyEquivalent: "")
            x.tag = mins
            x.target = self
            csub.addItem(x)
        }
        clear.submenu = csub
        menu.addItem(clear)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func attributed(_ title: String, sub: String) -> NSAttributedString {
        let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        s.append(NSAttributedString(string: "  " + sub, attributes: [.font: NSFont.menuFont(ofSize: 11),
                                                                    .foregroundColor: NSColor.secondaryLabelColor]))
        return s
    }

    private func pausedText(_ until: Date?) -> String {
        guard let until, until != .distantFuture else { return "Paused" }
        return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
    }

    @objc private func openPanel() { PanelController.shared.show() }

    @objc private func pick(_ sender: NSMenuItem) {
        guard let c = shown[sender.tag] else { return }
        Task { @MainActor in
            let ok = await AppModel.shared.paste(c, plain: false)
            if ok && (AppModel.shared.prefs.pasteMode == .copy || !Paster.isTrusted) {
                ToastWindow.shared.show("Copied. Press ⌘V to paste.")
            }
        }
    }

    @objc private func pauseFor(_ sender: NSMenuItem) { AppModel.shared.pause(minutes: sender.tag == 0 ? nil : sender.tag) }
    @objc private func pauseTomorrow() { AppModel.shared.pauseUntilTomorrow() }
    @objc private func resume() { AppModel.shared.resume() }
    @objc private func skipNext() { AppModel.shared.skipNextCopy() }

    @objc private func clearRecent(_ sender: NSMenuItem) {
        let model = AppModel.shared
        switch sender.tag {
        case 0:
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "Clear all unpinned clips?"
            a.informativeText = "Pinned clips are kept. This can't be undone."
            a.addButton(withTitle: "Clear")
            a.addButton(withTitle: "Cancel")
            a.buttons[0].hasDestructiveAction = true
            if a.runModal() == .alertFirstButtonReturn { model.clearHistory() }
        case -1:
            model.clearHistory(since: Calendar.current.startOfDay(for: Date()))
        default:
            model.clearHistory(since: Date().addingTimeInterval(-Double(sender.tag) * 60))
        }
    }

    @objc private func openSettings() { SettingsWindow.shared.show() }
}
