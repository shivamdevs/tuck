import AppKit
import Combine
import SwiftUI
import TuckCore

@MainActor
final class OnboardingWindow {
    static let shared = OnboardingWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.contentView = NSHostingView(rootView: OnboardingView(close: { [weak self] in self?.close() })
                .environmentObject(Preferences.shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        Preferences.shared.onboarded = true
        window?.close()
    }
}

struct OnboardingView: View {
    let close: () -> Void
    @EnvironmentObject var prefs: Preferences
    @State private var step = 0
    @State private var trusted = Paster.isTrusted
    @State private var login = false
    @State private var lockSecrets = true
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let names = ["Welcome", "Clipboard access", "Paste for me", "Shortcut", "Done"]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<names.count, id: \.self) { i in
                    Capsule().fill(i <= step ? Brand.persimmon : Brand.line).frame(width: i == step ? 22 : 8, height: 8)
                }
            }.padding(.top, 26).accessibilityLabel("Step \(step + 1) of \(names.count): \(names[step])")
            Spacer()
            Group {
                switch step {
                case 0: welcome
                case 1: clipboard
                case 2: paste
                case 3: shortcut
                default: done
                }
            }.frame(maxWidth: 560)
            Spacer()
            HStack {
                if step > 0 && step < 4 { Button("Back") { step -= 1 }.buttonStyle(.plain).foregroundStyle(Brand.muted) }
                Spacer()
                Button(action: next) {
                    Text(step == 0 ? "Get started" : step == 4 ? "Open Tuck" : "Continue")
                        .fontWeight(.semibold).padding(.horizontal, 22).frame(minHeight: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Brand.persimmon)).foregroundStyle(.white)
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 32).padding(.bottom, 26)
        }
        .frame(width: 760, height: 540)
        .background(Brand.window)
        .foregroundStyle(Brand.ink)
        .tint(Brand.persimmon)
        .onReceive(timer) { _ in trusted = Paster.isTrusted }
        .onAppear { login = prefs.openAtLogin; lockSecrets = prefs.secretMode == .lock }
    }

    private func next() {
        if step == 3 {
            prefs.secretMode = lockSecrets ? .lock : .skip
            if login != prefs.openAtLogin { prefs.openAtLogin = login }
        }
        if step == 4 {
            close()
            PanelController.shared.show()
            return
        }
        step += 1
    }

    private func title(_ s: String) -> some View { Text(s).font(.system(size: 28, weight: .semibold)).multilineTextAlignment(.center) }
    private func body(_ s: String) -> some View {
        Text(s).font(.system(size: 15)).foregroundStyle(Brand.muted).multilineTextAlignment(.center).lineSpacing(3)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            title("Everything you copy, one keystroke away")
            body("Tuck keeps your clipboard history so you can find and paste anything again.")
            VStack(alignment: .leading, spacing: 10) {
                bullet("magnifyingglass", "Search as you type, across everything you've copied.")
                bullet("lock.fill", "Stored on this Mac only. Passwords and keys are encrypted and open with Touch ID.")
                bullet("keyboard", "Keyboard first: ⇧⌘V, type, return.")
            }.padding(.top, 6)
        }
    }

    private func bullet(_ symbol: String, _ s: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Brand.persimmon).frame(width: 22)
            Text(s).font(.system(size: 14))
        }
    }

    private var clipboard: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.on.clipboard").font(.system(size: 44)).foregroundStyle(Brand.persimmon)
            title("Let Tuck read the clipboard")
            body("Tuck checks the clipboard when it changes and saves what you copy. If macOS asks whether Tuck may read the clipboard, choose Allow so it can keep your history.")
            body("Nothing leaves this Mac. Tuck makes no network requests.")
        }
    }

    private var paste: some View {
        VStack(spacing: 16) {
            title("How should Tuck paste?")
            body("To paste straight into the app you're using, Tuck needs Accessibility permission. Without it, Tuck copies the clip and you press ⌘V.")
            HStack(spacing: 14) {
                choice(selected: prefs.pasteMode == .paste, symbol: "text.cursor", title: "Paste for me",
                       detail: trusted ? "Accessibility granted" : "Needs Accessibility") {
                    prefs.pasteMode = .paste
                    if !Paster.isTrusted { Paster.requestTrust() }
                }
                choice(selected: prefs.pasteMode == .copy, symbol: "doc.on.clipboard", title: "Copy only",
                       detail: "You press ⌘V") { prefs.pasteMode = .copy }
            }.padding(.top, 6)
            if prefs.pasteMode == .paste && !trusted {
                Button("Open Accessibility settings") { Paster.openAccessibilitySettings() }.buttonStyle(.link)
            }
        }
    }

    private func choice(selected: Bool, symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(selected ? Brand.persimmon : Brand.muted)
                Text(title).fontWeight(.semibold)
                Text(detail).font(.system(size: 12)).foregroundStyle(Brand.muted)
            }
            .frame(width: 220, height: 140)
            .background(RoundedRectangle(cornerRadius: 14).fill(selected ? Brand.secretBadge.opacity(0.6) : Brand.surface))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Brand.persimmon : Brand.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var shortcut: some View {
        VStack(spacing: 18) {
            title("Your shortcut")
            Text("⇧⌘V").font(.system(size: 34, weight: .semibold, design: .rounded))
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Brand.surface))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Brand.line))
            body("Press it in any app to open the quick panel.")
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Lock passwords and secrets behind Touch ID", isOn: $lockSecrets)
                Toggle("Open Tuck when I log in", isOn: $login)
            }.toggleStyle(.checkbox).padding(.top, 4)
        }
    }

    private var done: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Color.green)
            title("Tuck is ready")
            body("Copy as usual. Press ⇧⌘V to find anything again. "
                 + (prefs.pasteMode == .paste ? "Return pastes into the front app" : "Return copies the clip")
                 + (lockSecrets ? "; secrets are locked with Touch ID." : "; secrets are not saved."))
        }
    }
}
