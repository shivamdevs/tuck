import AppKit
import ServiceManagement
import TuckCore

/// Every user setting, saved to UserDefaults as it changes.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let d = UserDefaults.standard

    enum Appearance: String, CaseIterable, Identifiable {
        case light, dark, system
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    enum PasteMode: String, CaseIterable { case paste, copy }
    enum SecretMode: String, CaseIterable { case lock, skip }

    enum Relock: String, CaseIterable, Identifiable {
        case eachUse, thirtySeconds, fiveMinutes
        var id: String { rawValue }
        var seconds: TimeInterval { [.eachUse: 0, .thirtySeconds: 30, .fiveMinutes: 300][self]! }
        var title: String { [.eachUse: "Each use", .thirtySeconds: "30 s", .fiveMinutes: "5 min"][self]! }
    }

    enum Expiry: String, CaseIterable, Identifiable {
        case hour, day, week, never
        var id: String { rawValue }
        var seconds: TimeInterval? { [.hour: 3600, .day: 86400, .week: 604_800, .never: nil][self]! }
        var title: String { [.hour: "1 hour", .day: "1 day", .week: "1 week", .never: "Never"][self]! }
    }

    @Published var appearance: Appearance { didSet { save(appearance.rawValue, "appearance"); applyAppearance() } }
    @Published var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, "showMenuBarIcon") } }
    @Published var moveToTop: Bool { didSet { save(moveToTop, "moveToTop") } }
    @Published var plainByDefault: Bool { didSet { save(plainByDefault, "plainByDefault") } }
    @Published var soundOnPaste: Bool { didSet { save(soundOnPaste, "soundOnPaste") } }
    @Published var pasteMode: PasteMode { didSet { save(pasteMode.rawValue, "pasteMode") } }
    @Published var secretMode: SecretMode { didSet { save(secretMode.rawValue, "secretMode") } }
    @Published var detectManagers: Bool { didSet { save(detectManagers, "detectManagers") } }
    @Published var detectKeys: Bool { didSet { save(detectKeys, "detectKeys") } }
    @Published var detectCards: Bool { didSet { save(detectCards, "detectCards") } }
    @Published var detectPasswords: Bool { didSet { save(detectPasswords, "detectPasswords") } }
    @Published var skipOneTimeCodes: Bool { didSet { save(skipOneTimeCodes, "skipOneTimeCodes") } }
    @Published var relock: Relock { didSet { save(relock.rawValue, "relock") } }
    @Published var secretExpiry: Expiry { didSet { save(secretExpiry.rawValue, "secretExpiry") } }
    @Published var clearOnSleep: Bool { didSet { save(clearOnSleep, "clearOnSleep") } }
    @Published var excludedApps: [String] { didSet { save(excludedApps, "excludedApps") } }
    @Published var limits: StorageLimits {
        didSet { if let data = try? JSONEncoder().encode(limits) { d.set(data, forKey: "limits") } }
    }
    @Published var onboarded: Bool { didSet { save(onboarded, "onboarded") } }
    @Published var showLaunchTip: Bool { didSet { save(showLaunchTip, "showLaunchTip") } }

    static let defaultExcluded = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                                  "com.apple.keychainaccess", "com.apple.Passwords"]

    private init() {
        let d = UserDefaults.standard
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        func s(_ k: String) -> String? { d.string(forKey: k) }
        appearance = Appearance(rawValue: s("appearance") ?? "") ?? .system
        showMenuBarIcon = b("showMenuBarIcon", true)
        moveToTop = b("moveToTop", true)
        plainByDefault = b("plainByDefault", false)
        soundOnPaste = b("soundOnPaste", false)
        pasteMode = PasteMode(rawValue: s("pasteMode") ?? "") ?? .paste
        secretMode = SecretMode(rawValue: s("secretMode") ?? "") ?? .lock
        detectManagers = b("detectManagers", true)
        detectKeys = b("detectKeys", true)
        detectCards = b("detectCards", true)
        detectPasswords = b("detectPasswords", true)
        skipOneTimeCodes = b("skipOneTimeCodes", true)
        relock = Relock(rawValue: s("relock") ?? "") ?? .thirtySeconds
        secretExpiry = Expiry(rawValue: s("secretExpiry") ?? "") ?? .day
        clearOnSleep = b("clearOnSleep", false)
        excludedApps = d.stringArray(forKey: "excludedApps") ?? Self.defaultExcluded
        if let data = d.data(forKey: "limits"), let l = try? JSONDecoder().decode(StorageLimits.self, from: data) {
            limits = l
        } else {
            limits = .defaults
        }
        onboarded = b("onboarded", false)
        showLaunchTip = b("showLaunchTip", true)
    }

    private func save(_ v: Any, _ k: String) { d.set(v, forKey: k) }

    var detectOptions: SecretDetector.Options {
        var o: SecretDetector.Options = []
        if detectKeys { o.insert(.keys) }
        if detectCards { o.insert(.cards) }
        if detectPasswords { o.insert(.passwords) }
        return o
    }

    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // Launch at login lives in the system, not in UserDefaults.
    var openAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Tuck: launch at login: \(error.localizedDescription)")
            }
        }
    }
}
