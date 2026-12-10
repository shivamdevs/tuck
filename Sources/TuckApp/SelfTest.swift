import AppKit
import SwiftUI
import TuckCore

/// `TUCK_SELFTEST=1` opens the quick panel without activating Tuck, clicks
/// rows in-process and logs the result to $TUCK_HOME/selftest.log. For
/// development only. It sends no key presses, so it never takes the keyboard.
@MainActor
enum SelfTest {
    static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["TUCK_SELFTEST"] == "1" else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            let pc = PanelController.shared
            var t0 = DispatchTime.now().uptimeNanoseconds
            pc.show()
            log("show took \(ms(since: t0)) ms; results=\(pc.state.results.count)")
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let table = find(ClipTableView.self, in: pc.panel.contentView) else { log("no table"); exit(1) }
            log("table rows=\(table.numberOfRows) selected=\(Array(table.selectedRowIndexes))")

            for row in [2, 4, 1, 3] {
                t0 = DispatchTime.now().uptimeNanoseconds
                click(table, row: row)
                while pc.state.selection != row && DispatchTime.now().uptimeNanoseconds - t0 < 1_000_000_000 {
                    try? await Task.sleep(nanoseconds: 2_000_000)
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
                log("click row \(row): mouse-down reached the table \(Double(Int64(ClipTableView.lastMouseDown) - Int64(t0)) / 1e6) ms after posting; selection changed \(Double(Int64(ClipTableView.lastSelect) - Int64(ClipTableView.lastMouseDown)) / 1e6) ms after mouse-down; state.selection=\(pc.state.selection) after \(ms(since: t0)) ms; table selected=\(Array(table.selectedRowIndexes)); rows drawn selected=\(drawnSelected(table))")
            }
            for d in [1, 1, -1] {
                pc.state.move(d)
                try? await Task.sleep(nanoseconds: 100_000_000)
                log("move \(d): state.selection=\(pc.state.selection) table=\(Array(table.selectedRowIndexes)) drawn=\(drawnSelected(table))")
            }
            pc.state.query = "abc"
            try? await Task.sleep(nanoseconds: 150_000_000)
            log("search abc: results=\(pc.state.results.count) table rows=\(table.numberOfRows) drawn=\(drawnSelected(table))")
            pc.state.query = "app:"
            try? await Task.sleep(nanoseconds: 100_000_000)
            log("app: completions=\(pc.state.completions.map(\.label))")
            log("double-click action set: \(table.doubleAction != nil)")
            log("done")
            exit(0)
        }
    }

    /// Rows whose SwiftUI content believes it is selected.
    private static func drawnSelected(_ table: NSTableView) -> [Int] {
        (0..<table.numberOfRows).filter { r in
            (table.view(atColumn: 0, row: r, makeIfNecessary: false) as? NSHostingView<ClipRow>)?.rootView.selected == true
        }
    }

    private static func find<T: NSView>(_ type: T.Type, in v: NSView?) -> T? {
        guard let v else { return nil }
        if let t = v as? T { return t }
        for s in v.subviews { if let t = find(type, in: s) { return t } }
        return nil
    }

    private static func ms(since t0: UInt64) -> String {
        String(format: "%.1f", Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
    }

    private static func log(_ s: String) {
        let url = TuckPaths.root.appendingPathComponent("selftest.log")
        let line = ("SELFTEST " + s + "\n").data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: url) }
    }

    private static func click(_ table: NSTableView, row: Int) {
        let r = table.rect(ofRow: row)
        let p = table.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        let w = table.window!.windowNumber
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(e, atStart: false)
            }
        }
    }
}
