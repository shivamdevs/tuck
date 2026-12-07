import AppKit
import Carbon.HIToolbox
import TuckCore

/// `TUCK_SELFTEST=1` opens the quick panel, feeds it key events in-process
/// and logs what happened. For development only; does nothing otherwise.
@MainActor
enum SelfTest {
    static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["TUCK_SELFTEST"] == "1" else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            let pc = PanelController.shared
            var t0 = DispatchTime.now().uptimeNanoseconds
            pc.show()
            log("show took \(ms(since: t0)) ms; key=\(pc.panel.isKeyWindow) active=\(NSApp.isActive) results=\(pc.state.results.count)")
            try? await Task.sleep(nanoseconds: 500_000_000)
            log("key=\(pc.panel.isKeyWindow) active=\(NSApp.isActive) query=\(pc.state.query.debugDescription) first responder: \(String(describing: pc.panel.firstResponder.map { Swift.type(of: $0) }))")

            type("abc")
            try? await Task.sleep(nanoseconds: 300_000_000)
            log("after typing abc: query=\(pc.state.query.debugDescription)")
            key(kVK_Delete, [.option])
            try? await Task.sleep(nanoseconds: 300_000_000)
            log("after ⌥⌫: query=\(pc.state.query.debugDescription)")
            pc.state.query = ""
            try? await Task.sleep(nanoseconds: 200_000_000)

            key(kVK_Tab, [])
            try? await Task.sleep(nanoseconds: 200_000_000)
            log("after ⇥: filter=\(pc.state.filter)")
            key(kVK_Escape, [])
            try? await Task.sleep(nanoseconds: 200_000_000)

            let before = pc.state.results.count
            key(kVK_DownArrow, [])
            try? await Task.sleep(nanoseconds: 200_000_000)
            log("after ↓: selection=\(pc.state.selection)")
            post(keyCode: 2, flags: [.command], chars: "d")
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("after ⌘D: results \(before) → \(pc.state.results.count)")

            // Clicks: the "Secure" kind button (top right) and the second row.
            let h = pc.panel.frame.height, w = pc.panel.frame.width
            pc.state.reset(filter: .all)
            try? await Task.sleep(nanoseconds: 200_000_000)
            click(NSPoint(x: w - 40, y: h - 26))
            try? await Task.sleep(nanoseconds: 150_000_000)
            log("click on Secure button: filter=\(pc.state.filter)")
            pc.state.reset(filter: .all)
            try? await Task.sleep(nanoseconds: 200_000_000)
            t0 = DispatchTime.now().uptimeNanoseconds
            click(NSPoint(x: 150, y: h - 172))
            while pc.state.selection == 0 && DispatchTime.now().uptimeNanoseconds - t0 < 1_000_000_000 {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            log("click on a row: selection=\(pc.state.selection) after \(ms(since: t0)) ms")
            click(NSPoint(x: 150, y: h - 72))
            try? await Task.sleep(nanoseconds: 150_000_000)
            log("click on app: chip: query=\(pc.state.query.debugDescription) results=\(pc.state.results.count)")
            pc.state.reset(filter: .all)

            t0 = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<20 { pc.state.move(1) ; pc.panel.contentView?.layoutSubtreeIfNeeded(); pc.panel.displayIfNeeded() }
            log("20 selection moves with layout: \(ms(since: t0)) ms")
            t0 = DispatchTime.now().uptimeNanoseconds
            for q in ["a", "ab", "abc", "ab", "a", ""] { pc.state.query = q; pc.panel.contentView?.layoutSubtreeIfNeeded(); pc.panel.displayIfNeeded() }
            log("6 keystrokes with layout: \(ms(since: t0)) ms")
            log("done")
            exit(0)
        }
    }

    private static func ms(since t0: UInt64) -> String {
        String(format: "%.1f", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
    }

    private static func log(_ s: String) {
        FileHandle.standardError.write(("SELFTEST " + s + "\n").data(using: .utf8)!)
    }

    private static func click(_ p: NSPoint) {
        let w = PanelController.shared.panel.windowNumber
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(e, atStart: false)
            }
        }
    }

    private static func type(_ s: String) {
        for ch in s {
            post(keyCode: 0, flags: [], chars: String(ch))
        }
    }

    private static func key(_ code: Int, _ flags: NSEvent.ModifierFlags) {
        let chars: String
        switch code {
        case kVK_Delete: chars = "\u{7F}"
        case kVK_Tab: chars = "\t"
        case kVK_Escape: chars = "\u{1B}"
        case kVK_DownArrow: chars = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        default: chars = ""
        }
        post(keyCode: UInt16(code), flags: flags, chars: chars)
    }

    private static func post(keyCode: UInt16, flags: NSEvent.ModifierFlags, chars: String) {
        let w = PanelController.shared.panel.windowNumber
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w, context: nil,
                                        characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode) {
                NSApp.postEvent(e, atStart: false)
            }
        }
    }
}
