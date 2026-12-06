import AppKit
import Foundation
import LocalAuthentication
import TuckCore

/// The app's version when this binary runs from inside Tuck.app, else "dev".
let version: String = {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let plist = exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let info = NSDictionary(contentsOf: plist)
    return info?["CFBundleShortVersionString"] as? String ?? "dev"
}()

let usage = """
tuck: your clipboard history from the terminal

Usage:
  tuck ls [-n N] [--kind K] [--pinned] [--json]   List recent clips (default 20)
  tuck search QUERY... [-n N] [--json]             Search; supports app:, kind:, is:pinned, is:secret
  tuck get [ID] [--reveal]                         Print a clip (default: the latest)
  tuck copy ID                                     Put a clip back on the clipboard
  tuck add [TEXT]                                  Save TEXT, or stdin, as a clip
  tuck pin ID... | tuck unpin ID...
  tuck del ID...                                   Delete clips
  tuck clear [--all]                               Delete unpinned clips (--all: pinned too)
  tuck pause [MINUTES] | tuck resume               Pause or resume capture in the app
  tuck open [QUERY]                                Open the quick panel, optionally searching
  tuck stats [--json]                              Storage use by category
  tuck path                                        Print the history folder
  tuck completion zsh|bash|fish                    Print a shell completion script
  tuck version | tuck help

Secrets print only with --reveal, after Touch ID or your Mac password.
"""

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("tuck: \(msg)\n".utf8))
    exit(code)
}

var args = Array(CommandLine.arguments.dropFirst())
let cmd = args.isEmpty ? "ls" : args.removeFirst()

func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}

func option(_ names: String...) -> String? {
    for n in names {
        if let i = args.firstIndex(of: n) {
            guard i + 1 < args.count else { fail("\(n) needs a value") }
            let v = args[i + 1]
            args.removeSubrange(i...(i + 1))
            return v
        }
    }
    return nil
}

func openStore() -> Store {
    do { return try Store() } catch { fail("cannot open history at \(TuckPaths.root.path): \(error)") }
}

func ids(_ raw: [String]) -> [Int64] {
    if raw.isEmpty { fail("give at least one clip ID (see tuck ls)") }
    return raw.map { s in
        guard let n = Int64(s.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) else { fail("not a clip ID: \(s)") }
        return n
    }
}

func clipOrFail(_ store: Store, _ id: Int64) -> Clip {
    guard let c = (try? store.clip(id: id)) ?? nil else { fail("no clip with ID \(id)") }
    return c
}

func authenticate(_ reason: String) -> Bool {
    let ctx = LAContext()
    var err: NSError?
    guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return false }
    let sem = DispatchSemaphore(value: 0)
    var ok = false
    ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
        ok = success
        sem.signal()
    }
    sem.wait()
    return ok
}

struct JSONClip: Encodable {
    let id: Int64
    let kind: String
    let title: String
    let text: String?
    let image: String?
    let app: String?
    let pinned: Bool
    let created: Date
    let used: Date
    let size: Int64

    init(_ c: Clip, store: Store) {
        id = c.id
        kind = c.kind.rawValue
        title = c.title
        text = c.isSecret || c.kind == .image ? nil : c.body
        image = store.imageURL(for: c)?.path
        app = c.app
        pinned = c.pinned
        created = c.created
        used = c.used
        size = c.size
    }
}

func printJSON<T: Encodable>(_ v: T) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    enc.dateEncodingStrategy = .iso8601
    let data = try! enc.encode(v)
    print(String(decoding: data, as: UTF8.self))
}

let tty = isatty(STDOUT_FILENO) == 1
func dim(_ s: String) -> String { tty ? "\u{1B}[2m\(s)\u{1B}[0m" : s }
func bold(_ s: String) -> String { tty ? "\u{1B}[1m\(s)\u{1B}[0m" : s }

func ago(_ d: Date) -> String {
    let s = -d.timeIntervalSinceNow
    if s < 60 { return "now" }
    if s < 3600 { return "\(Int(s / 60))m" }
    if s < 86400 { return "\(Int(s / 3600))h" }
    return "\(Int(s / 86400))d"
}

func printTable(_ clips: [Clip]) {
    let width = Int(ProcessInfo.processInfo.environment["COLUMNS"] ?? "") ?? 100
    let idW = max(2, clips.map { String($0.id).count }.max() ?? 2)
    for c in clips {
        let pin = c.pinned ? "*" : " "
        let kind = c.kind.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)
        let title = c.isSecret ? "\(c.title)  ••••••••" : c.title
        let meta = "\(c.app ?? "?") · \(ago(c.used))"
        let room = max(20, width - idW - 14 - meta.count)
        let t = title.count > room ? String(title.prefix(room - 1)) + "…" : title
        print("\(String(c.id).leftPad(idW)) \(pin) \(dim(kind)) \(t)  \(dim(meta))")
    }
}

extension String {
    func leftPad(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self }
}

switch cmd {
case "help", "-h", "--help":
    print(usage)

case "version", "-v", "--version":
    print("tuck \(version)")

case "completion":
    switch args.first ?? "" {
    case "zsh": print(zshCompletion)
    case "bash": print(bashCompletion)
    case "fish": print(fishCompletion)
    default: fail("usage: tuck completion zsh|bash|fish")
    }

case "__ids":
    // For shell completion: recent clips as "ID<TAB>title". Never prints secret values.
    let store = openStore()
    for c in ((try? store.all()) ?? []).prefix(50) {
        let t = c.isSecret ? "\(c.title) (locked)" : c.title
        print("\(c.id)\t\(String(t.prefix(60)).replacingOccurrences(of: ":", with: "\\:"))")
    }

case "path":
    print(TuckPaths.root.path)

case "ls", "list":
    let n = Int(option("-n", "--limit") ?? "20") ?? 20
    var q = SearchQuery()
    if let k = option("--kind") {
        guard let kinds = ClipKind.parse(k) else { fail("unknown kind \(k)") }
        q.kinds = kinds
    }
    q.pinnedOnly = flag("--pinned")
    let json = flag("--json")
    let store = openStore()
    let all = (try? store.all()) ?? []
    let idx = SearchIndex()
    idx.load(all)
    let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    let clips = idx.search(q, limit: n).compactMap { byID[$0] }
    if json { printJSON(clips.map { JSONClip($0, store: store) }) } else { printTable(clips) }

case "search", "find":
    let n = Int(option("-n", "--limit") ?? "20") ?? 20
    let json = flag("--json")
    guard !args.isEmpty else { fail("search needs a query") }
    let store = openStore()
    let all = (try? store.all()) ?? []
    let idx = SearchIndex()
    idx.load(all)
    let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    let clips = idx.search(SearchQuery(args.joined(separator: " ")), limit: n, longMatches: store.longMatches).compactMap { byID[$0] }
    if json { printJSON(clips.map { JSONClip($0, store: store) }) } else if clips.isEmpty { exit(1) } else { printTable(clips) }

case "get", "show":
    let reveal = flag("--reveal")
    let store = openStore()
    let c: Clip
    if let first = args.first {
        c = clipOrFail(store, ids([first])[0])
    } else {
        guard let latest = (try? store.all())?.filter({ !$0.pinned }).max(by: { $0.used < $1.used }) ?? nil else { fail("history is empty") }
        c = latest
    }
    switch c.kind {
    case .secret:
        guard reveal else { fail("clip \(c.id) is a locked \(c.title.lowercased()); add --reveal to print it after Touch ID") }
        guard authenticate("show a secret clip in the terminal") else { fail("authentication failed") }
        do { print(try store.reveal(c)) } catch { fail("\(error)") }
    case .image:
        print(store.imageURL(for: c)?.path ?? "")
    default:
        FileHandle.standardOutput.write(Data(c.body.utf8))
        if tty && !c.body.hasSuffix("\n") { print() }
    }

case "copy", "cp":
    let store = openStore()
    let c = clipOrFail(store, ids(args)[0])
    let pb = NSPasteboard.general
    pb.clearContents()
    switch c.kind {
    case .secret:
        guard authenticate("copy a secret clip") else { fail("authentication failed") }
        guard let v = try? store.reveal(c) else { fail("could not decrypt clip \(c.id)") }
        pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        pb.setString(v, forType: .string)
    case .image:
        if let url = store.imageURL(for: c), let img = NSImage(contentsOf: url) { pb.writeObjects([img]) }
    case .file:
        pb.writeObjects(c.body.split(separator: "\n").map { URL(fileURLWithPath: String($0)) as NSURL })
    default:
        pb.setString(c.body, forType: .string)
    }
    try? store.touch(c.id)
    TuckNotification.postChanged()

case "add":
    var text = args.joined(separator: " ")
    if text.isEmpty {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        text = String(decoding: data, as: UTF8.self)
    }
    guard !text.isEmpty else { fail("nothing to add") }
    let store = openStore()
    do {
        switch try store.add(.fromText(text, app: "Terminal")) {
        case .added(let c): print("added \(c.id)\(c.isSecret ? " (locked: \(c.title.lowercased()))" : "")")
        case .bumped(let c): print("already saved as \(c.id); moved to the top")
        case .skipped(let why): fail("not saved: \(why)")
        }
        TuckNotification.postChanged()
    } catch { fail("\(error)") }

case "pin", "unpin":
    let store = openStore()
    for id in ids(args) {
        _ = clipOrFail(store, id)
        try? store.setPinned(id, cmd == "pin")
    }
    TuckNotification.postChanged()

case "del", "delete", "rm":
    let store = openStore()
    let list = ids(args)
    for id in list { _ = clipOrFail(store, id) }
    do { try store.delete(list) } catch { fail("\(error)") }
    print("deleted \(list.count) clip\(list.count == 1 ? "" : "s")")
    TuckNotification.postChanged()

case "clear":
    let all = flag("--all")
    let store = openStore()
    let n = (try? store.clear(includingPinned: all)) ?? 0
    print("deleted \(n) clip\(n == 1 ? "" : "s")")
    TuckNotification.postChanged()

case "pause":
    let minutes = Int(args.first ?? "0") ?? 0
    DistributedNotificationCenter.default().postNotificationName(TuckNotification.pause, object: nil,
                                                                 userInfo: ["minutes": minutes], deliverImmediately: true)
    print(minutes > 0 ? "capture paused for \(minutes) min" : "capture paused until you run tuck resume")

case "open":
    DistributedNotificationCenter.default().postNotificationName(TuckNotification.open, object: nil,
                                                                 userInfo: ["query": args.joined(separator: " ")],
                                                                 deliverImmediately: true)

case "resume":
    DistributedNotificationCenter.default().postNotificationName(TuckNotification.resume, object: nil, userInfo: nil,
                                                                 deliverImmediately: true)
    print("capture resumed")

case "stats":
    let json = flag("--json")
    let store = openStore()
    let use = (try? store.usage()) ?? [:]
    if json {
        printJSON(Dictionary(uniqueKeysWithValues: use.map { ($0.key.rawValue, $0.value) }))
    } else {
        for c in StorageCategory.allCases {
            print("\(c.displayName.padding(toLength: 14, withPad: " ", startingAt: 0)) \(ByteFormat.string(use[c] ?? 0))")
        }
        print(bold("Total".padding(toLength: 14, withPad: " ", startingAt: 0) + " " + ByteFormat.string(use.values.reduce(0, +)))
              + dim("  · \(store.count) clips"))
    }

default:
    fail("unknown command \(cmd)\n\n\(usage)", code: 2)
}
