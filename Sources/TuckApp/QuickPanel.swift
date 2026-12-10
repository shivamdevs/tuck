import AppKit
import Carbon.HIToolbox
import SwiftUI
import TuckCore

/// The quick panel's window. Borderless, so no invisible title bar sits over
/// the search field and the kind buttons and swallows their clicks.
final class QuickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum KindFilter: String, CaseIterable, Identifiable {
    case all, text, code, links, media, secure
    var id: String { rawValue }
    var title: String { rawValue == "secure" ? "Secure" : rawValue.capitalized }
    var kinds: [ClipKind] {
        switch self {
        case .all: return []
        case .text: return [.text]
        case .code: return [.code]
        case .links: return [.url]
        case .media: return [.image, .color, .file]
        case .secure: return [.secret]
        }
    }
}

@MainActor
final class PanelState: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { changedSearch() } } }
    @Published var filter: KindFilter = .all { didSet { if filter != oldValue { changedSearch() } } }
    @Published var selection = 0
    @Published private(set) var results: [Clip] = []
    @Published private(set) var ms: Double = 0
    @Published var toast: String?
    @Published var revealed: [Int64: String] = [:]
    @Published var focusToken = UUID()
    /// Suggestions for the word being typed (`app:sa` → Safari, Slack).
    @Published private(set) var completions: [QueryCompletion] = []
    @Published var completionIndex = 0
    /// App names in the history, most used first, for `app:` suggestions.
    private var appNames: [String] = []
    var targetAppName = "the front app"
    let model = AppModel.shared
    private var quiet = false

    var terms: [String] { SearchQuery(query).terms }
    var current: Clip? { results.indices.contains(selection) ? results[selection] : nil }

    private func changedSearch() {
        guard !quiet else { return }
        selection = 0
        refresh()
    }

    /// Clears the search and sets the kind filter with a single refresh.
    func reset(filter f: KindFilter) {
        var uses: [String: Int] = [:]
        for c in model.clips.values { if let a = c.app { uses[a, default: 0] += 1 } }
        appNames = uses.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        quiet = true
        query = ""
        filter = f
        quiet = false
        selection = 0
        refresh()
    }

    func refresh() {
        let r = model.search(query, kinds: filter.kinds)
        results = r.clips
        ms = r.ms
        if selection >= results.count { selection = max(0, results.count - 1) }
        let next = QueryCompletion.complete(query, apps: appNames)
        if next != completions { completions = next; completionIndex = 0 }
        let kept = revealed.filter { id, _ in model.clips[id].map(model.isUnlocked) ?? false }
        if kept.count != revealed.count { revealed = kept }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(0, selection + delta), results.count - 1)
    }

    /// Adds a search operator, or removes it if it is already there.
    func toggleOperator(_ op: String) {
        var words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if let i = words.firstIndex(where: { $0.lowercased() == op.lowercased() }) {
            words.remove(at: i)
            query = words.joined(separator: " ")
        } else {
            query = (words + [op]).joined(separator: " ") + (op.hasSuffix(":") ? "" : " ")
        }
        focusToken = UUID()
    }

    /// Replaces the word being typed with a suggestion.
    func accept(_ c: QueryCompletion) {
        query = c.applied(to: query)
        focusToken = UUID()
    }

    func flash(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            if self?.toast == s { self?.toast = nil }
        }
    }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let shared = PanelController()
    let state = PanelState()
    private(set) var panel: QuickPanel!
    private var monitor: Any?
    private var authenticating = false
    /// The app that was in front when the panel opened; it gets focus back
    /// (and the paste) when the panel closes.
    private var previousApp: NSRunningApplication?
    let images = NSCache<NSNumber, NSImage>()

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Builds the panel ahead of time so the first ⇧⌘V opens it at once.
    func prepare() {
        if panel == nil { build() }
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func build() {
        let p = QuickPanel(contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
                           styleMask: [.borderless, .nonactivatingPanel, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        p.isMovableByWindowBackground = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.minSize = NSSize(width: 640, height: 400)
        p.delegate = self
        p.setFrameAutosaveName("TuckQuickPanel")
        p.contentView = NSHostingView(rootView: QuickPanelView(state: state, actions: self).environmentObject(AppModel.shared))
        panel = p
    }

    func toggle() { isVisible ? hide() : show() }

    func show(filter: KindFilter = .all) {
        if panel == nil { build() }
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        state.targetAppName = previousApp?.localizedName ?? "the front app"
        state.reset(filter: filter)
        if !panel.isVisible { positionOnActiveScreen() }
        // Tuck becomes the active app while the panel is open, so every key
        // (⌘1–9, ⌘⌫ and ⌥⌫ in the search…) and click goes straight to it rather than to the
        // app underneath. Focus goes back to that app when the panel closes.
        if ProcessInfo.processInfo.environment["TUCK_SELFTEST"] == nil { NSApp.activate(ignoringOtherApps: true) }
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        state.focusToken = UUID()
        installKeys()
    }

    /// Closes the panel. With `restoreFocus`, the app that was in front before
    /// gets focus back (not when the user clicked into another app).
    func hide(restoreFocus: Bool = true) {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        state.revealed = [:]
        images.removeAllObjects()
        let otherWindows = NSApp.windows.contains { $0 !== panel && $0.isVisible && $0.canBecomeMain }
        if restoreFocus, !otherWindows, let app = previousApp, !app.isTerminated {
            app.activate()
        }
    }

    /// Hides the panel and waits (briefly) until the previous app is in front
    /// again, so a ⌘V lands there.
    func handBack() async {
        let app = previousApp
        hide(restoreFocus: true)
        guard let app else { return }
        for _ in 0..<30 where !app.isActive {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    private func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { panel.center(); return }
        var f = panel.frame
        f.size.width = min(f.width, vf.width - 40)
        f.size.height = min(f.height, vf.height - 40)
        f.origin.x = vf.midX - f.width / 2
        f.origin.y = vf.minY + vf.height * 0.58 - f.height / 2
        panel.setFrame(f, display: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Something else took focus (a click in another app): just close.
        if !authenticating { hide(restoreFocus: false) }
    }

    // MARK: Keyboard

    private func installKeys() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let opt = flags.contains(.option)
        switch Int(e.keyCode) {
        case kVK_DownArrow: state.move(1); return true
        case kVK_UpArrow: state.move(-1); return true
        case kVK_PageDown: state.move(8); return true
        case kVK_PageUp: state.move(-8); return true
        case kVK_Return, kVK_ANSI_KeypadEnter: pasteCurrent(plain: opt); return true
        case kVK_Escape:
            if state.query.isEmpty && state.filter == .all { hide() } else { state.reset(filter: .all) }
            return true
        case kVK_Tab where !state.completions.isEmpty && !flags.contains(.shift):
            state.accept(state.completions[min(state.completionIndex, state.completions.count - 1)])
            return true
        case kVK_RightArrow where !state.completions.isEmpty && flags.contains(.control),
             kVK_LeftArrow where !state.completions.isEmpty && flags.contains(.control):
            let n = state.completions.count
            state.completionIndex = (state.completionIndex + (Int(e.keyCode) == kVK_RightArrow ? 1 : n - 1)) % n
            return true
        case kVK_Tab:
            let all = KindFilter.allCases
            let i = all.firstIndex(of: state.filter)!
            state.filter = all[(i + (flags.contains(.shift) ? all.count - 1 : 1)) % all.count]
            return true
        default: break
        }
        if cmd, let ch = e.charactersIgnoringModifiers?.lowercased() {
            if let n = Int(ch), (1...9).contains(n) {
                if state.results.indices.contains(n - 1) {
                    state.selection = n - 1
                    pasteCurrent(plain: opt)
                }
                return true
            }
            if ch == "p", let c = state.current { togglePin(c); return true }
            if ch == "d", let c = state.current { delete(c); return true }
            if ch == "w" { hide(); return true }
        }
        return false
    }

    // MARK: Actions

    func select(_ i: Int) {
        if state.selection != i { state.selection = i }
    }

    func pasteCurrent(plain: Bool) {
        guard let c = state.current else { return }
        paste(c, plain: plain)
    }

    func paste(_ c: Clip, plain: Bool) {
        authenticating = c.isSecret && !AppModel.shared.isUnlocked(c)
        Task { @MainActor in
            let ok = await AppModel.shared.paste(c, plain: plain, beforePaste: { await self.handBack() })
            authenticating = false
            if !ok {
                state.flash("Touch ID cancelled")
                if isVisible { panel.makeKeyAndOrderFront(nil) }
            }
            if ok && (AppModel.shared.prefs.pasteMode == .copy || !Paster.isTrusted) {
                ToastWindow.shared.show("Copied. Press ⌘V to paste.")
            }
        }
    }

    func togglePin(_ c: Clip) {
        AppModel.shared.setPinned(c, !c.pinned)
        state.refresh()
        if let i = state.results.firstIndex(where: { $0.id == c.id }) { state.selection = i }
    }

    func delete(_ c: Clip) {
        let i = state.selection
        AppModel.shared.delete(c)
        state.refresh()
        state.selection = min(i, max(0, state.results.count - 1))
    }

    func unlock(_ c: Clip) {
        if state.revealed[c.id] != nil {
            AppModel.shared.lock(c)
            state.revealed[c.id] = nil
            return
        }
        authenticating = true
        Task { @MainActor in
            let v = await AppModel.shared.reveal(c, reason: "show your \(c.title.lowercased())")
            authenticating = false
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            if let v { state.revealed[c.id] = v } else { state.flash("Touch ID cancelled") }
        }
    }

    /// Image previews are decoded once per panel opening.
    func image(for c: Clip) -> NSImage? {
        let key = NSNumber(value: c.id)
        if let img = images.object(forKey: key) { return img }
        guard let url = AppModel.shared.store.imageURL(for: c), let img = NSImage(contentsOf: url) else { return nil }
        images.setObject(img, forKey: key)
        return img
    }
}

// MARK: - View

struct QuickPanelView: View {
    @ObservedObject var state: PanelState
    let actions: PanelController
    @EnvironmentObject var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().overlay(Brand.line)
            filterBar
            Divider().overlay(Brand.line)
            HStack(spacing: 0) {
                ClipList(results: state.results, selection: state.selection, terms: state.terms,
                         emptyText: emptyText, actions: actions)
                    .frame(minWidth: 300, idealWidth: 430, maxWidth: 460)
                Divider().overlay(Brand.line)
                PreviewPane(clip: state.current, revealed: state.current.flatMap { state.revealed[$0.id] },
                            unlocked: state.current.map(model.isUnlocked) ?? false,
                            target: pasteTarget, actions: actions)
                    .frame(minWidth: 260, maxWidth: .infinity)
            }
            Divider().overlay(Brand.line)
            footer
        }
        .foregroundStyle(Brand.ink)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Brand.window))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Brand.line))
        .overlay(alignment: .bottom) {
            if let t = state.toast {
                Text(t).font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Capsule().fill(Color.black.opacity(0.85))).foregroundStyle(.white).padding(.bottom, 52)
            }
        }
        .onChange(of: model.revision) { state.refresh() }
        .onChange(of: state.focusToken) { searchFocused = true }
        .onAppear { searchFocused = true }
        .tint(Brand.persimmon)
    }

    private var pasteTarget: String {
        model.prefs.pasteMode == .paste && Paster.isTrusted ? "Paste into \(state.targetAppName)" : "Copy"
    }

    private var emptyText: String {
        let q = state.query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty && state.filter == .all { return "Copy something and it shows up here." }
        return q.isEmpty ? "No \(state.filter.title.lowercased()) clips yet." : "Nothing matches “\(q)”. Press esc to clear."
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Brand.muted)
            TextField("Search everything you've copied", text: $state.query)
                .textFieldStyle(.plain).font(.system(size: 18)).focused($searchFocused)
            HStack(spacing: 4) {
                ForEach(KindFilter.allCases) { f in
                    let on = state.filter == f
                    Text(f.title).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Brand.persimmon : Brand.surface))
                        .foregroundStyle(on ? Color.white : Brand.ink)
                        .contentShape(Rectangle())
                        .onTapGesture { state.filter = f; state.focusToken = UUID() }
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 13)
    }

    @ViewBuilder private var filterBar: some View {
        if state.completions.isEmpty { operatorBar } else { completionBar }
    }

    /// Shown while a filter is being typed: pick with ⇥ or a click.
    private var completionBar: some View {
        HStack(spacing: 6) {
            Text(state.query.split(whereSeparator: \.isWhitespace).last.map { $0.hasPrefix("app:") } == true ? "Apps" : "Complete")
                .foregroundStyle(Brand.muted)
            ForEach(Array(state.completions.enumerated()), id: \.offset) { i, c in
                let on = i == state.completionIndex
                Text(c.label).font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(on ? Brand.persimmon : Brand.surface))
                    .foregroundStyle(on ? Color.white : Brand.ink)
                    .contentShape(Rectangle())
                    .onTapGesture { state.accept(c) }
                    .help(c.replacement)
            }
            Spacer()
            Text("⇥ complete · ⌃← ⌃→ choose").foregroundStyle(Brand.muted)
        }.font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var operatorBar: some View {
        let active = Set(state.query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
        return HStack(spacing: 6) {
            Text("Filters").foregroundStyle(Brand.muted)
            ForEach(["app:", "kind:code", "is:pinned", "is:secret"], id: \.self) { op in
                let on = active.contains(op)
                Text(op).font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(on ? Brand.badge : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Brand.line, style: StrokeStyle(lineWidth: 1, dash: on ? [] : [3, 2])))
                    .contentShape(Rectangle())
                    .onTapGesture { state.toggleOperator(op) }
                    .help(op == "app:" ? "Type an app name after app:, like app:safari" : "Show only \(op.split(separator: ":")[1]) clips")
            }
            Spacer()
            Circle().fill(model.isPaused ? Color.orange : Color.green).frame(width: 6, height: 6)
            Text(statLine).foregroundStyle(Brand.muted).monospacedDigit()
        }.font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var statLine: String {
        let total = model.clips.count.formatted()
        if SearchQuery(state.query).isEmpty && state.filter == .all {
            return model.isPaused ? "Capture paused · \(total) clips" : "\(total) clips · type to search"
        }
        let n = state.results.count
        let time = state.ms < 0.01 ? "under 0.01 ms" : String(format: "%.2f ms", state.ms)
        return "\(n) \(n == 1 ? "match" : "matches") · \(time)"
    }

    private var footer: some View {
        HStack(spacing: 18) {
            hint("↩", "paste"); hint("⌥↩", "plain text"); hint("⌘1–9", "quick paste"); hint("⌘P", "pin"); hint("⌘D", "delete"); hint("⇥", "kind")
            Spacer()
            Text("\(state.results.count) of \(model.clips.count.formatted()) clips").monospacedDigit()
        }.font(.system(size: 12)).foregroundStyle(Brand.muted).padding(.horizontal, 16).padding(.vertical, 9)
    }

    private func hint(_ k: String, _ label: String) -> some View {
        HStack(spacing: 4) { Text(k).fontWeight(.semibold).foregroundStyle(Brand.ink); Text(label) }
    }
}

// MARK: - List

/// The clip list: a native table, so there is exactly one selection, a
/// click selects on mouse-down and a double-click pastes with no delay.
struct ClipList: NSViewRepresentable {
    let results: [Clip]
    let selection: Int
    let terms: [String]
    let emptyText: String
    let actions: PanelController

    func makeCoordinator() -> Coordinator { Coordinator(actions: actions) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let table = ClipTableView()
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.refusesFirstResponder = true // the search field keeps the keyboard
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowHeight = 42
        table.selectionHighlightStyle = .regular
        let col = NSTableColumn(identifier: .init("clip"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = c
        table.delegate = c
        table.target = c
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = c
        table.menu = menu
        c.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        scroll.automaticallyAdjustsContentInsets = false

        let empty = NSTextField(wrappingLabelWithString: "")
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 60),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -40),
        ])
        c.empty = empty
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.actions = actions
        c.empty?.stringValue = results.isEmpty ? emptyText : ""
        if c.results != results || c.terms != terms {
            c.results = results
            c.terms = terms
            c.table?.reloadData()
            c.shown = -1
        }
        c.show(selection)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var actions: PanelController
        var results: [Clip] = []
        var terms: [String] = []
        weak var table: NSTableView?
        weak var empty: NSTextField?
        /// The row the table currently shows as selected.
        var shown = -1
        private var syncing = false

        init(actions: PanelController) { self.actions = actions }

        /// Makes the table's selection match the panel's.
        func show(_ i: Int) {
            guard let table else { return }
            let target = results.indices.contains(i) ? i : -1
            guard target != table.selectedRow || target != shown else { return }
            syncing = true
            if target < 0 { table.deselectAll(nil) } else {
                table.selectRowIndexes([target], byExtendingSelection: false)
                table.scrollRowToVisible(target)
            }
            syncing = false
            redraw(old: shown, new: target)
        }

        private func redraw(old: Int, new: Int) {
            shown = new
            guard let table else { return }
            let rows = IndexSet([old, new].filter { $0 >= 0 && $0 < results.count })
            if !rows.isEmpty { table.reloadData(forRowIndexes: rows, columnIndexes: [0]) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { results.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ClipRowView() }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("cell")
            let content = ClipRow(clip: results[row], index: row, selected: row == tableView.selectedRow, terms: terms)
            if let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSHostingView<ClipRow> {
                cell.rootView = content
                return cell
            }
            let cell = NSHostingView(rootView: content)
            cell.sizingOptions = []
            cell.identifier = id
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let table, !syncing, table.selectedRow != shown else { return }
            let row = table.selectedRow
            ClipTableView.lastSelect = DispatchTime.now().uptimeNanoseconds
            if row >= 0 { actions.select(row) }
            redraw(old: shown, new: row)
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard results.indices.contains(row) else { return }
            actions.paste(results[row], plain: false)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, results.indices.contains(table.clickedRow) else { return }
            let c = results[table.clickedRow]
            func add(_ title: String, _ run: @escaping () -> Void) {
                let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
                let box = MenuAction(run)
                item.target = box
                item.representedObject = box
                menu.addItem(item)
            }
            add("Paste") { [actions] in actions.paste(c, plain: false) }
            if !c.isSecret && c.kind != .image { add("Paste as Plain Text") { [actions] in actions.paste(c, plain: true) } }
            add(c.pinned ? "Unpin" : "Pin") { [actions] in actions.togglePin(c) }
            menu.addItem(.separator())
            add("Delete") { [actions] in actions.delete(c) }
        }
    }
}

final class MenuAction: NSObject {
    let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func run() { block() }
}

final class ClipTableView: NSTableView {
    // Keep keyboard focus in the search field even after a click.
    override var acceptsFirstResponder: Bool { false }
    /// When the last mouse-down arrived (used by the self-test).
    static var lastMouseDown: UInt64 = 0
    static var lastSelect: UInt64 = 0
    override func mouseDown(with event: NSEvent) {
        Self.lastMouseDown = DispatchTime.now().uptimeNanoseconds
        // Select on mouse-down. NSTableView itself only commits the
        // selection when its click tracking ends, which feels laggy.
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, event.clickCount == 1, !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        }
        super.mouseDown(with: event)
    }
}

/// Draws the selected row as a rounded persimmon bar.
final class ClipRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor(hex: 0xC93C1A).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    }
    override var isEmphasized: Bool { get { true } set {} }
}

struct ClipRow: View {
    let clip: Clip
    let index: Int
    let selected: Bool
    let terms: [String]

    var body: some View {
        let c = clip, on = selected
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(on ? Color.white.opacity(0.18) : (c.isSecret ? Brand.secretBadge : Brand.badge))
                if c.kind == .color, let col = Color(cssHex: c.body) {
                    RoundedRectangle(cornerRadius: 4).fill(col).frame(width: 14, height: 14)
                } else {
                    Image(systemName: Brand.symbol(for: c.kind)).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(on ? Color.white : (c.isSecret ? Brand.secretInk : Brand.badgeInk))
                }
            }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(terms.isEmpty ? AttributedString(c.title) : highlighted(c.title, terms: terms, selected: on))
                    .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Text(meta).font(.system(size: 11)).foregroundStyle(on ? Brand.onAccentMuted : Brand.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if c.pinned {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(on ? Brand.onAccentMuted : Brand.muted)
            }
            if index < 9 {
                Text("⌘\(index + 1)").font(.system(size: 11)).foregroundStyle(on ? Brand.onAccentMuted : Brand.muted)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(on ? Color.white : Brand.ink)
    }

    private var meta: String {
        var parts = [clip.app ?? "Unknown app", relativeTime(clip.used)]
        if clip.isSecret { parts.append("Touch ID") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Preview

struct PreviewPane: View {
    let clip: Clip?
    let revealed: String?
    let unlocked: Bool
    let target: String
    let actions: PanelController

    var body: some View {
        if let c = clip {
            VStack(alignment: .leading, spacing: 12) {
                previewBody(c).frame(maxWidth: .infinity, maxHeight: .infinity)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow { Text("From").foregroundStyle(Brand.muted); Text(c.app ?? "Unknown") }
                    GridRow { Text("Copied").foregroundStyle(Brand.muted); Text(c.created.formatted(.relative(presentation: .named))) }
                    GridRow {
                        Text(c.isSecret ? "Lock" : "Size").foregroundStyle(Brand.muted)
                        Text(sizeLine(c))
                    }
                }.font(.system(size: 12))
                HStack(spacing: 8) {
                    Text(c.isSecret && !unlocked ? "\(target) with Touch ID" : target)
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Brand.persimmon)).foregroundStyle(.white)
                        .contentShape(Rectangle())
                        .onTapGesture { actions.paste(c, plain: false) }
                    Text(c.pinned ? "Unpin" : "Pin").frame(minWidth: 56, minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Brand.surface))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Brand.line))
                        .contentShape(Rectangle())
                        .onTapGesture { actions.togglePin(c) }
                }
            }.padding(16)
        } else {
            Color.clear
        }
    }

    private func sizeLine(_ c: Clip) -> String {
        if c.isSecret { return unlocked ? "Unlocked; locks again soon" : "Locked · Touch ID to view or paste" }
        switch c.kind {
        case .image: return "\(c.width ?? 0) × \(c.height ?? 0) · \(ByteFormat.string(c.size))"
        case .file:
            let n = c.body.split(separator: "\n").count
            return n == 1 ? "File reference" : "\(n) files"
        default: return "\(c.body.utf16.count.formatted()) characters"
        }
    }

    @ViewBuilder private func previewBody(_ c: Clip) -> some View {
        switch c.kind {
        case .color:
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12).fill(Color(cssHex: c.body) ?? Brand.surface)
                Text(c.body).font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(.white)
                    .shadow(radius: 2).padding(14)
            }
        case .image:
            if let img = actions.image(for: c) {
                Image(nsImage: img).resizable().interpolation(.medium).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Image file missing").foregroundStyle(Brand.muted)
            }
        case .secret:
            VStack(spacing: 12) {
                Image(systemName: revealed == nil ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 30)).foregroundStyle(Brand.persimmon)
                Text(revealed ?? String(repeating: "•", count: 18))
                    .font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
                    .multilineTextAlignment(.center).lineLimit(6)
                Text("Detected: \(c.title.lowercased())").font(.system(size: 12)).foregroundStyle(Brand.muted)
                Button(revealed == nil ? "Unlock with Touch ID" : "Lock now") { actions.unlock(c) }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
        case .file:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(c.body.split(separator: "\n").prefix(8).map(String.init), id: \.self) { path in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
                        VStack(alignment: .leading) {
                            Text((path as NSString).lastPathComponent).fontWeight(.medium)
                            Text((path as NSString).deletingLastPathComponent).font(.system(size: 11)).foregroundStyle(Brand.muted).lineLimit(1)
                        }
                    }
                }
                Spacer()
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.surface))
        default:
            // Laying out a huge Text is slow; the preview shows the start.
            ScrollView {
                Text(c.body.utf16.count > 8_000 ? String(c.body.prefix(8_000)) + "\n…" : c.body)
                    .font(.system(size: 13, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(12)
            }
            .id(c.id)
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
        }
    }
}

/// A small "Copied" bubble near the top of the screen, used when Tuck copies
/// instead of pasting.
@MainActor
final class ToastWindow {
    static let shared = ToastWindow()
    private var window: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ text: String) {
        let label = NSHostingView(rootView:
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.82))))
        let size = label.fittingSize
        let w = window ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        w.level = .statusBar
        w.backgroundColor = .clear
        w.isOpaque = false
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .transient]
        w.contentView = label
        if let screen = NSScreen.main?.visibleFrame {
            w.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 24, width: size.width, height: size.height), display: true)
        }
        w.orderFrontRegardless()
        window = w
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak w] in w?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }
}
