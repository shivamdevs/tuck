import AppKit
import Carbon.HIToolbox
import SwiftUI
import TuckCore

/// A borderless panel that takes keystrokes without activating Tuck, so the
/// app you were typing in stays frontmost and receives the paste.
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
    @Published var query = "" { didSet { selection = 0; refresh() } }
    @Published var filter: KindFilter = .all { didSet { selection = 0; refresh() } }
    @Published var selection = 0
    @Published private(set) var results: [Clip] = []
    @Published private(set) var ms: Double = 0
    @Published var toast: String?
    @Published var revealed: [Int64: String] = [:]
    @Published var focusToken = UUID()
    var targetAppName = "the front app"
    let model = AppModel.shared

    var terms: [String] { SearchQuery(query).terms }
    var current: Clip? { results.indices.contains(selection) ? results[selection] : nil }

    func refresh() {
        let r = model.search(query, kinds: filter.kinds)
        results = r.clips
        ms = r.ms
        if selection >= results.count { selection = max(0, results.count - 1) }
        revealed = revealed.filter { id, _ in model.clips[id].map(model.isUnlocked) ?? false }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(0, selection + delta), results.count - 1)
    }

    func addOperator(_ op: String) {
        let base = query.trimmingCharacters(in: .whitespaces)
        query = (base.isEmpty ? op : base + " " + op) + " "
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
    private var panel: QuickPanel!
    private var monitor: Any?
    private var authenticating = false

    var isVisible: Bool { panel?.isVisible ?? false }

    private func build() {
        let p = QuickPanel(contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
                           styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                           backing: .buffered, defer: true)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        p.isMovableByWindowBackground = true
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
        let host = NSHostingView(rootView: QuickPanelView(state: state, actions: self).environmentObject(AppModel.shared))
        host.wantsLayer = true
        host.layer?.cornerRadius = 16
        host.layer?.masksToBounds = true
        p.contentView = host
        panel = p
    }

    func toggle() { isVisible ? hide() : show() }

    func show(filter: KindFilter = .all) {
        if panel == nil { build() }
        state.targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the front app"
        state.query = ""
        state.filter = filter
        state.refresh()
        if !panel.isVisible { positionOnActiveScreen() }
        panel.makeKeyAndOrderFront(nil)
        state.focusToken = UUID()
        installKeys()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        state.revealed = [:]
    }

    private func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { panel.center(); return }
        var f = panel.frame
        f.origin.x = vf.midX - f.width / 2
        f.origin.y = vf.minY + vf.height * 0.58 - f.height / 2
        panel.setFrame(f, display: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        if !authenticating { hide() }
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
        let cmd = e.modifierFlags.contains(.command)
        let opt = e.modifierFlags.contains(.option)
        switch Int(e.keyCode) {
        case kVK_DownArrow: state.move(1); return true
        case kVK_UpArrow: state.move(-1); return true
        case kVK_PageDown: state.move(8); return true
        case kVK_PageUp: state.move(-8); return true
        case kVK_Return, kVK_ANSI_KeypadEnter: pasteCurrent(plain: opt); return true
        case kVK_Escape:
            if state.query.isEmpty && state.filter == .all { hide() } else { state.query = ""; state.filter = .all }
            return true
        case kVK_Tab:
            let all = KindFilter.allCases
            let i = all.firstIndex(of: state.filter)!
            state.filter = all[(i + (e.modifierFlags.contains(.shift) ? all.count - 1 : 1)) % all.count]
            return true
        case kVK_Delete where cmd:
            if let c = state.current { AppModel.shared.delete(c); state.refresh() }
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
            if ch == "w" { hide(); return true }
        }
        return false
    }

    // MARK: Actions

    func pasteCurrent(plain: Bool) {
        guard let c = state.current else { return }
        paste(c, plain: plain)
    }

    func paste(_ c: Clip, plain: Bool) {
        authenticating = c.isSecret && !AppModel.shared.isUnlocked(c)
        Task { @MainActor in
            let ok = await AppModel.shared.paste(c, plain: plain, beforePaste: { self.hide() })
            authenticating = false
            if !ok { state.flash("Touch ID cancelled") }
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
            panel.makeKeyAndOrderFront(nil)
            if let v { state.revealed[c.id] = v } else { state.flash("Touch ID cancelled") }
        }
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
            HSplitView {
                list.frame(minWidth: 300, idealWidth: 440)
                preview.frame(minWidth: 260)
            }
            Divider().overlay(Brand.line)
            footer
        }
        .background(Brand.window)
        .ignoresSafeArea()
        .foregroundStyle(Brand.ink)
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

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Brand.muted)
            TextField("Search everything you've copied", text: $state.query)
                .textFieldStyle(.plain).font(.system(size: 18)).focused($searchFocused)
            HStack(spacing: 4) {
                ForEach(KindFilter.allCases) { f in
                    Button { state.filter = f } label: {
                        Text(f.title).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(state.filter == f ? Brand.persimmon : Brand.surface))
                            .foregroundStyle(state.filter == f ? Color.white : Brand.ink)
                    }.buttonStyle(.plain).accessibilityAddTraits(state.filter == f ? .isSelected : [])
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 13)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            Text("Filters").foregroundStyle(Brand.muted)
            ForEach(["app:", "kind:code", "is:pinned", "is:secret"], id: \.self) { op in
                Button { state.addOperator(op) } label: {
                    Text(op).font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Brand.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }.buttonStyle(.plain)
            }
            Spacer()
            Circle().fill(Color.green).frame(width: 6, height: 6)
            Text(statLine).foregroundStyle(Brand.muted).monospacedDigit()
        }.font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var statLine: String {
        let total = model.clips.count.formatted()
        if state.query.trimmingCharacters(in: .whitespaces).isEmpty && state.filter == .all {
            return model.isPaused ? "Capture paused · \(total) clips" : "\(total) clips · type to search"
        }
        let n = state.results.count
        let time = state.ms < 0.01 ? "under 0.01 ms" : String(format: "%.2f ms", state.ms)
        return "\(n) \(n == 1 ? "match" : "matches") · \(time)"
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if state.results.isEmpty {
                        Text(state.query.isEmpty ? "Copy something and it shows up here." : "Nothing matches “\(state.query.trimmingCharacters(in: .whitespaces))”. Press esc to clear.")
                            .foregroundStyle(Brand.muted).frame(maxWidth: .infinity).padding(.top, 60)
                    }
                    ForEach(Array(state.results.enumerated()), id: \.element.id) { i, c in
                        if i == 0 || c.pinned != state.results[i - 1].pinned {
                            Text(c.pinned ? "Pinned" : "Recent").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Brand.muted).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                        }
                        row(c, index: i).id(c.id)
                    }
                }.padding(8)
            }
            .onChange(of: state.selection) { _, i in
                if state.results.indices.contains(i) { proxy.scrollTo(state.results[i].id) }
            }
        }
    }

    private func row(_ c: Clip, index i: Int) -> some View {
        let on = i == state.selection
        return HStack(spacing: 10) {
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
                Text(highlighted(c.title, terms: state.terms, selected: on))
                    .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Text(meta(c)).font(.system(size: 11)).foregroundStyle(on ? Color(nsColor: NSColor(hex: 0xFFE3DA)) : Brand.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if i < 9 {
                Text("⌘\(i + 1)").font(.system(size: 11)).foregroundStyle(on ? Color(nsColor: NSColor(hex: 0xFFE3DA)) : Brand.muted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(on ? Brand.persimmon : Color.clear))
        .foregroundStyle(on ? Color.white : Brand.ink)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.selection = i; actions.paste(c, plain: false) }
        .onTapGesture { state.selection = i }
        .contextMenu {
            Button("Paste") { actions.paste(c, plain: false) }
            if !c.isSecret && c.kind != .image { Button("Paste as Plain Text") { actions.paste(c, plain: true) } }
            Button(c.pinned ? "Unpin" : "Pin") { actions.togglePin(c) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(c); state.refresh() }
        }
    }

    private func meta(_ c: Clip) -> String {
        var parts = [c.app ?? "Unknown app", relativeTime(c.used)]
        if c.isSecret { parts.append("Touch ID") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var preview: some View {
        if let c = state.current {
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
                    Button { actions.paste(c, plain: false) } label: {
                        Text(pasteLabel(c)).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Brand.persimmon)).foregroundStyle(.white)
                    }.buttonStyle(.plain)
                    Button { actions.togglePin(c) } label: {
                        Text(c.pinned ? "Unpin" : "Pin").frame(minWidth: 56, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Brand.surface))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Brand.line))
                    }.buttonStyle(.plain)
                }
            }.padding(16)
        } else {
            Color.clear
        }
    }

    private func pasteLabel(_ c: Clip) -> String {
        let target = model.prefs.pasteMode == .paste && Paster.isTrusted ? "Paste into \(state.targetAppName)" : "Copy"
        return c.isSecret && !model.isUnlocked(c) ? "\(target) with Touch ID" : target
    }

    private func sizeLine(_ c: Clip) -> String {
        if c.isSecret { return model.isUnlocked(c) ? "Unlocked; locks again soon" : "Locked · Touch ID to view or paste" }
        switch c.kind {
        case .image: return "\(c.width ?? 0) × \(c.height ?? 0) · \(ByteFormat.string(c.size))"
        case .file: return c.body.split(separator: "\n").count == 1 ? "File reference" : "\(c.body.split(separator: "\n").count) files"
        default: return "\(c.body.count.formatted()) characters"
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
            if let url = model.store.imageURL(for: c), let img = NSImage(contentsOf: url) {
                Image(nsImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Image file missing").foregroundStyle(Brand.muted)
            }
        case .secret:
            VStack(spacing: 12) {
                Image(systemName: state.revealed[c.id] == nil ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 30)).foregroundStyle(Brand.persimmon)
                Text(state.revealed[c.id] ?? String(repeating: "•", count: 18))
                    .font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
                    .multilineTextAlignment(.center).lineLimit(6)
                Text("Detected: \(c.title.lowercased())").font(.system(size: 12)).foregroundStyle(Brand.muted)
                Button(state.revealed[c.id] == nil ? "Unlock with Touch ID" : "Lock now") { actions.unlock(c) }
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
            ScrollView {
                Text(c.body.count > 20_000 ? String(c.body.prefix(20_000)) + "\n…" : c.body)
                    .font(.system(size: 13, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
        }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            hint("↩", "paste"); hint("⌥↩", "plain text"); hint("⌘1–9", "quick paste"); hint("⌘P", "pin"); hint("⌘⌫", "delete"); hint("⇥", "kind")
            Spacer()
            Text("\(state.results.count) of \(model.clips.count.formatted()) clips").monospacedDigit()
        }.font(.system(size: 12)).foregroundStyle(Brand.muted).padding(.horizontal, 16).padding(.vertical, 9)
    }

    private func hint(_ k: String, _ label: String) -> some View {
        HStack(spacing: 4) { Text(k).fontWeight(.semibold).foregroundStyle(Brand.ink); Text(label) }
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
