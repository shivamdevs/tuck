import AppKit
import Combine
import SwiftUI
import TuckCore
import UniformTypeIdentifiers

@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(pane: SettingsPane = .general) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.title = "Tuck Settings"
            w.contentView = NSHostingView(rootView: SettingsView(pane: pane)
                .environmentObject(Preferences.shared).environmentObject(AppModel.shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General", shortcuts = "Shortcuts", privacy = "Privacy", storage = "Storage", about = "About"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .privacy: return "lock.shield"
        case .storage: return "internaldrive"
        case .about: return "info.circle"
        }
    }
    var tint: Color {
        switch self {
        case .general: return Color(nsColor: NSColor(hex: 0x6E58A0))
        case .shortcuts: return Brand.persimmon
        case .privacy: return Color(nsColor: NSColor(hex: 0x2F6FDB))
        case .storage: return Color(nsColor: NSColor(hex: 0x3E8A5C))
        case .about: return Color(nsColor: NSColor(hex: 0x5E5869))
        }
    }
}

struct SettingsView: View {
    @State var pane: SettingsPane
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Spacer().frame(height: 40)
                ForEach(SettingsPane.allCases) { p in
                    Button { pane = p } label: {
                        HStack(spacing: 10) {
                            Image(systemName: p.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: 6).fill(p.tint))
                            Text(p.rawValue).fontWeight(.medium)
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(pane == p ? Brand.navSelected : .clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 10).frame(width: 210).background(Brand.sidebar)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(pane.rawValue).font(.system(size: 22, weight: .semibold))
                    switch pane {
                    case .general: GeneralPane()
                    case .shortcuts: ShortcutsPane()
                    case .privacy: PrivacyPane()
                    case .storage: StoragePane()
                    case .about: AboutPane()
                    }
                }.padding(.horizontal, 30).padding(.top, 30).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Brand.window)
        }
        .frame(width: 880, height: 640)
        .foregroundStyle(Brand.ink)
        .tint(Brand.persimmon)
        .toggleStyle(.switch)
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
    }
}

struct SettingRow<Trailing: View>: View {
    let title: String
    var hint: String? = nil
    var first = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            if !first { Divider().overlay(Brand.line) }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(Brand.muted) }
                }
                Spacer(minLength: 12)
                trailing
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }
    }
}

struct Segmented<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

// MARK: - General

struct GeneralPane: View {
    @EnvironmentObject var prefs: Preferences
    @State private var trusted = Paster.isTrusted
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text("Appearance").fontWeight(.medium)
                Text("Applies to the quick panel, menu and settings. System follows macOS.")
                    .font(.system(size: 12)).foregroundStyle(Brand.muted)
                HStack(spacing: 14) {
                    ForEach(Preferences.Appearance.allCases) { a in
                        Button { prefs.appearance = a } label: {
                            VStack(spacing: 7) {
                                ThemeThumb(kind: a)
                                    .overlay(RoundedRectangle(cornerRadius: 9)
                                        .strokeBorder(prefs.appearance == a ? Brand.persimmon : Brand.line, lineWidth: prefs.appearance == a ? 2.5 : 1))
                                Text(a.title).font(.system(size: 12, weight: prefs.appearance == a ? .semibold : .regular))
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(.top, 8)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        Card {
            SettingRow(title: "Open at login", hint: "Start Tuck when you log in", first: true) {
                Toggle("", isOn: Binding(get: { prefs.openAtLogin }, set: { prefs.openAtLogin = $0 })).labelsHidden()
            }
            SettingRow(title: "Show in menu bar", hint: "Hide it and use the shortcut only") {
                Toggle("", isOn: $prefs.showMenuBarIcon).labelsHidden()
            }
            SettingRow(title: "Move pasted clip to the top", hint: "Keeps what you reuse within ⌘1–9") {
                Toggle("", isOn: $prefs.moveToTop).labelsHidden()
            }
            SettingRow(title: "Paste as plain text by default", hint: "Hold ⌥ for the opposite") {
                Toggle("", isOn: $prefs.plainByDefault).labelsHidden()
            }
            SettingRow(title: "Sound on paste", hint: "A soft tick when a clip lands") {
                Toggle("", isOn: $prefs.soundOnPaste).labelsHidden()
            }
        }
        Card {
            SettingRow(title: "When you choose a clip",
                       hint: trusted ? "Accessibility: granted" : "Accessibility: not granted, so Tuck copies and you press ⌘V",
                       first: true) {
                if !trusted && prefs.pasteMode == .paste {
                    Button("Grant…") { Paster.requestTrust(); Paster.openAccessibilitySettings() }
                }
                Segmented(selection: $prefs.pasteMode, options: [(.paste, "Paste for me"), (.copy, "Copy only")])
            }
        }
        .onReceive(timer) { _ in trusted = Paster.isTrusted }
    }
}

struct ThemeThumb: View {
    let kind: Preferences.Appearance
    var body: some View {
        Canvas { ctx, size in
            func draw(dark: Bool) {
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark ? Color(nsColor: NSColor(hex: 0x2E2B35)) : Color(nsColor: NSColor(hex: 0xE6E1EE))))
                ctx.fill(Path(roundedRect: CGRect(x: 14, y: 12, width: 84, height: 50), cornerRadius: 6), with: .color(dark ? Color(nsColor: NSColor(hex: 0x1C1A21)) : .white))
                ctx.fill(Path(roundedRect: CGRect(x: 20, y: 19, width: 72, height: 7), cornerRadius: 3.5), with: .color(dark ? Color(nsColor: NSColor(hex: 0x3B3744)) : Color(nsColor: NSColor(hex: 0xF0EDF4))))
                ctx.fill(Path(roundedRect: CGRect(x: 20, y: 31, width: 72, height: 9), cornerRadius: 3), with: .color(Brand.persimmon))
                ctx.fill(Path(roundedRect: CGRect(x: 20, y: 44, width: 50, height: 5), cornerRadius: 2.5), with: .color(dark ? Color(nsColor: NSColor(hex: 0x4A4654)) : Color(nsColor: NSColor(hex: 0xD9D4E1))))
                ctx.fill(Path(roundedRect: CGRect(x: 20, y: 53, width: 60, height: 5), cornerRadius: 2.5), with: .color(dark ? Color(nsColor: NSColor(hex: 0x4A4654)) : Color(nsColor: NSColor(hex: 0xD9D4E1))))
            }
            switch kind {
            case .light: draw(dark: false)
            case .dark: draw(dark: true)
            case .system:
                draw(dark: true)
                ctx.clip(to: Path(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)))
                draw(dark: false)
            }
        }
        .frame(width: 112, height: 72).clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - Shortcuts

struct ShortcutsPane: View {
    var body: some View {
        Card {
            let rows: [(String, String, String)] = [
                ("Open quick panel", "From any app", HotKeys.Combo.quickPanel.display),
                ("Pause or resume capture", "Toggles until you press it again", HotKeys.Combo.pause.display),
                ("Ignore next copy", "Skip one copy without opening anything", HotKeys.Combo.ignoreNext.display),
                ("Paste as plain text", "Inside the panel", "⌥↩"),
                ("Quick paste", "Inside the panel and the menu", "⌘1–9"),
                ("Pin or unpin", "Inside the panel", "⌘P"),
                ("Delete clip", "Inside the panel", "⌘D"),
                ("Next kind filter", "Inside the panel", "⇥"),
            ]
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                SettingRow(title: r.0, hint: r.1, first: i == 0) {
                    Text(r.2).font(.system(size: 13, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 4).frame(minWidth: 64)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Brand.surface))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Brand.line))
                }
            }
        }
        Text("Global shortcuts use the system hotkey API, so they need no extra permission. Custom shortcuts come in a later version.")
            .font(.system(size: 12)).foregroundStyle(Brand.muted)
    }
}

// MARK: - Privacy

struct PrivacyPane: View {
    @EnvironmentObject var prefs: Preferences
    @State private var selectedApp: String?

    var body: some View {
        Card {
            SettingRow(title: "Passwords and secrets",
                       hint: prefs.secretMode == .lock ? "Encrypted with a key in your Keychain; Touch ID to view or paste"
                                                       : "Detected secrets are never written to disk", first: true) {
                Segmented(selection: $prefs.secretMode, options: [(.lock, "Lock with Touch ID"), (.skip, "Don't save")])
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Treat as secret").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
                check("Copied from a password manager", "marked concealed by the app", $prefs.detectManagers)
                check("API keys, tokens and private keys", "pattern match on this Mac", $prefs.detectKeys)
                check("Card numbers", "passes the Luhn check", $prefs.detectCards)
                check("Things that look like passwords", "a single random-looking word", $prefs.detectPasswords)
                check("One-time codes", "marked transient; never kept", $prefs.skipOneTimeCodes)
            }.padding(.leading, 14).padding(.trailing, 14).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
            if prefs.secretMode == .lock {
                SettingRow(title: "Lock again after", hint: "How long one Touch ID unlock lasts") {
                    Segmented(selection: $prefs.relock, options: Preferences.Relock.allCases.map { ($0, $0.title) })
                }
                SettingRow(title: "Delete secrets after", hint: "Pinned secrets are kept") {
                    Segmented(selection: $prefs.secretExpiry, options: Preferences.Expiry.allCases.map { ($0, $0.title) })
                }
            }
        }
        Card {
            SettingRow(title: "Clear history when the Mac sleeps", hint: "Pinned clips are kept", first: true) {
                Toggle("", isOn: $prefs.clearOnSleep).labelsHidden()
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Never capture from these apps").fontWeight(.semibold)
            VStack(spacing: 0) {
                ForEach(Array(prefs.excludedApps.enumerated()), id: \.element) { i, id in
                    if i > 0 { Divider().overlay(Brand.line) }
                    HStack(spacing: 10) {
                        appIcon(id).frame(width: 22, height: 22)
                        Text(appName(id))
                        Spacer()
                        Text(id).font(.system(size: 12, design: .monospaced)).foregroundStyle(Brand.muted)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(selectedApp == id ? Brand.navSelected : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedApp = id }
                }
                Divider().overlay(Brand.line)
                HStack(spacing: 4) {
                    Button { addApp() } label: { Image(systemName: "plus").frame(width: 28, height: 22) }.buttonStyle(.borderless)
                    Button {
                        if let s = selectedApp { prefs.excludedApps.removeAll { $0 == s }; selectedApp = nil }
                    } label: { Image(systemName: "minus").frame(width: 28, height: 22) }
                        .buttonStyle(.borderless).disabled(selectedApp == nil)
                    Spacer()
                }.padding(.horizontal, 8).padding(.vertical, 4).background(Brand.surface)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
        }
    }

    private func check(_ title: String, _ hint: String, _ b: Binding<Bool>) -> some View {
        Toggle(isOn: b) {
            HStack(spacing: 8) { Text(title); Text(hint).font(.system(size: 12)).foregroundStyle(Brand.muted) }
        }.toggleStyle(.checkbox)
    }

    private func appURL(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    private func appName(_ id: String) -> String {
        appURL(id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }

    @ViewBuilder private func appIcon(_ id: String) -> some View {
        if let url = appURL(id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Brand.badge)
        }
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        p.prompt = "Exclude"
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !prefs.excludedApps.contains(id) { prefs.excludedApps.append(id) }
        }
    }
}

// MARK: - Storage

struct StoragePane: View {
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var model: AppModel
    @State private var confirmClear = false

    private static let MB = StorageLimits.MB
    private let totals: [Int64] = [250 * MB, 500 * MB, 1000 * MB, 5000 * MB, 0]
    private let options: [StorageCategory: [Int64]] = [
        .text: [10 * MB, 50 * MB, 100 * MB, 0], .links: [5 * MB, 10 * MB, 50 * MB, 0],
        .images: [250 * MB, 500 * MB, 1000 * MB, 2000 * MB, 0], .files: [100 * MB, 250 * MB, 500 * MB, 0],
        .secure: [1 * MB, 5 * MB, 10 * MB, 0],
    ]

    private func label(_ v: Int64) -> String { v == 0 ? "No limit" : ByteFormat.string(v) }

    var body: some View {
        let use = { _ = model.revision; return model.usage() }()
        let used = use.values.reduce(0, +)
        let base = prefs.limits.overall > 0 ? prefs.limits.overall : max(used, 1)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(ByteFormat.string(used)) of \(label(prefs.limits.overall))").fontWeight(.semibold)
                        Text("\(model.clips.count.formatted()) clips · \(model.clips.values.filter(\.pinned).count) pinned · oldest removed first, pinned never")
                            .font(.system(size: 12)).foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    Text("Overall limit").font(.system(size: 12)).foregroundStyle(Brand.muted)
                    Picker("", selection: limitBinding(\.overall)) {
                        ForEach(totals, id: \.self) { Text(label($0)).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(StorageCategory.allCases, id: \.self) { c in
                            let w = g.size.width * CGFloat(Double(use[c, default: 0]) / Double(base))
                            if w > 0.5 { Rectangle().fill(Brand.color(for: c)).frame(width: max(2, w)) }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 12).background(Brand.surface).clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Storage use by category, \(ByteFormat.string(used)) in total")
                let capSum = StorageCategory.allCases.map { prefs.limits.cap(for: $0) }
                if prefs.limits.overall > 0, capSum.contains(0) || capSum.reduce(0, +) > prefs.limits.overall {
                    Text("Category limits add up to more than \(label(prefs.limits.overall)). The overall limit wins: oldest clips go first.")
                        .font(.system(size: 12)).foregroundStyle(Brand.muted)
                }
            }.padding(14)
        }
        Card {
            Text("Limit per category").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 4)
            ForEach(StorageCategory.allCases, id: \.self) { c in
                let u = use[c, default: 0], cap = prefs.limits.cap(for: c)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(Brand.color(for: c)).frame(width: 10, height: 10)
                    Text(c.displayName).fontWeight(.medium).frame(width: 110, alignment: .leading)
                    ProgressView(value: cap > 0 ? min(1, Double(u) / Double(cap)) : 0.02).tint(Brand.color(for: c))
                    Text("\(ByteFormat.string(u)) of \(label(cap))").font(.system(size: 12)).foregroundStyle(Brand.muted)
                        .frame(width: 120, alignment: .trailing).monospacedDigit()
                    Picker("", selection: Binding(get: { prefs.limits.cap(for: c) },
                                                  set: { prefs.limits.perCategory[c] = $0; model.applyLimits() })) {
                        ForEach(options[c]!, id: \.self) { Text(label($0)).tag($0) }
                    }.labelsHidden().frame(width: 100)
                }.padding(.horizontal, 14).padding(.vertical, 5)
            }
            Spacer().frame(height: 8)
        }
        Card {
            SettingRow(title: "Largest image to keep", hint: "Per image, measured as stored", first: true) {
                Segmented(selection: limitBinding(\.maxImage), options: [(2 * Self.MB, "2 MB"), (5 * Self.MB, "5 MB"), (10 * Self.MB, "10 MB"), (25 * Self.MB, "25 MB"), (0, "None")])
            }
            SettingRow(title: "When an image is larger",
                       hint: prefs.limits.oversizedImage == .shrink ? "Re-encoded as HEIC and scaled down until it fits" : "Not saved") {
                Segmented(selection: Binding(get: { prefs.limits.oversizedImage }, set: { prefs.limits.oversizedImage = $0 }),
                          options: [(.shrink, "Save smaller"), (.skip, "Skip it")])
            }
            SettingRow(title: "Largest text clip", hint: "Bigger copies are skipped, not cut") {
                Segmented(selection: limitBinding(\.maxText), options: [(64_000, "64 KB"), (1 * Self.MB, "1 MB"), (10 * Self.MB, "10 MB"), (0, "None")])
            }
        }
        HStack(spacing: 8) {
            Button("Export as JSON…") { export() }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.directory]) }
            Spacer()
            Button("Clear History…", role: .destructive) { confirmClear = true }
        }
        .confirmationDialog("Clear all unpinned clips?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { model.clearHistory() }
        } message: { Text("Pinned clips are kept. This can't be undone.") }
        Text("Export leaves out secrets and images.").font(.system(size: 12)).foregroundStyle(Brand.muted)
    }

    private func limitBinding(_ kp: WritableKeyPath<StorageLimits, Int64>) -> Binding<Int64> {
        Binding(get: { prefs.limits[keyPath: kp] }, set: { prefs.limits[keyPath: kp] = $0; model.applyLimits() })
    }

    private func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = "Tuck history.json"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try model.exportJSON().write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - About

struct AboutPane: View {
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    var body: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 3) {
                Text("Tuck \(version)").font(.system(size: 20, weight: .semibold))
                Text("Everything you copy, one keystroke away.").foregroundStyle(Brand.muted)
                HStack(spacing: 4) {
                    Text("MIT licence ·").foregroundStyle(Brand.muted)
                    Link("github.com/shivamdevs/tuck", destination: URL(string: "https://github.com/shivamdevs/tuck")!)
                }
            }
        }
        Card {
            SettingRow(title: "Updates", first: true) { Text("brew upgrade --cask shivamdevs/tuck/tuck").font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
            SettingRow(title: "Command-line tool") { Text("tuck help").font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
            SettingRow(title: "Network") { Text("None. Tuck never connects to the internet.") }
            SettingRow(title: "History folder") {
                Text(TuckPaths.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}
