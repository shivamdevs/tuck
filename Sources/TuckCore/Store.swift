import CryptoKit
import Foundation

public enum TuckPaths {
    /// `$TUCK_HOME`, or ~/Library/Application Support/Tuck.
    public static var root: URL {
        if let home = ProcessInfo.processInfo.environment["TUCK_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tuck", isDirectory: true)
    }
}

/// Posted (distributed) whenever a process changes the history, so the app
/// and the CLI stay in step.
public enum TuckNotification {
    public static let changed = Notification.Name("io.github.shivamdevs.tuck.changed")
    public static let pause = Notification.Name("io.github.shivamdevs.tuck.pause")
    public static let resume = Notification.Name("io.github.shivamdevs.tuck.resume")
    public static let open = Notification.Name("io.github.shivamdevs.tuck.open")

    public static func postChanged() {
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

/// The history on disk: SQLite (WAL) plus an images folder. Search runs in
/// memory through `SearchIndex`; the database keeps a trigram index only for
/// long clips, whose full text is not held in memory.
public final class Store {
    public enum AddResult {
        case added(Clip)
        /// An identical clip already existed; it moved to the top.
        case bumped(Clip)
        case skipped(String)

        public var clip: Clip? {
            switch self {
            case .added(let c), .bumped(let c): return c
            case .skipped: return nil
            }
        }
    }

    public let directory: URL
    public let imagesDirectory: URL
    public let vault: Vault
    private let db: SQLiteDB

    /// Clips with more text than this are found through the database's
    /// trigram index instead of the in-memory one.
    public static let inMemoryTextLimit = 4096

    public init(directory: URL = TuckPaths.root, vault: Vault = Vault()) throws {
        self.directory = directory
        self.imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        self.vault = vault
        let fm = FileManager.default
        try fm.createDirectory(at: imagesDirectory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        db = try SQLiteDB(path: directory.appendingPathComponent("tuck.sqlite").path)
        try migrate()
    }

    private func migrate() throws {
        try db.exec("""
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS clips(
          id INTEGER PRIMARY KEY,
          kind TEXT NOT NULL,
          title TEXT NOT NULL,
          body TEXT NOT NULL DEFAULT '',
          rich BLOB,
          image TEXT,
          width INTEGER,
          height INTEGER,
          app TEXT,
          bundle TEXT,
          hash TEXT NOT NULL UNIQUE,
          size INTEGER NOT NULL,
          pinned INTEGER NOT NULL DEFAULT 0,
          created REAL NOT NULL,
          used REAL NOT NULL,
          cipher BLOB
        );
        CREATE INDEX IF NOT EXISTS clips_used ON clips(used);
        CREATE INDEX IF NOT EXISTS clips_kind_used ON clips(kind, used);
        CREATE VIRTUAL TABLE IF NOT EXISTS long_fts USING fts5(body, tokenize='trigram');
        PRAGMA user_version=1;
        """)
    }

    // MARK: Reading

    private static let columns = "id,kind,title,body,rich,image,width,height,app,bundle,hash,size,pinned,created,used,cipher"

    private func clip(from r: SQLiteDB.Row) -> Clip {
        Clip(id: r.int(0), kind: ClipKind(rawValue: r.text(1) ?? "text") ?? .text, title: r.text(2) ?? "",
             body: r.text(3) ?? "", rich: r.blob(4), image: r.text(5),
             width: r.isNull(6) ? nil : Int(r.int(6)), height: r.isNull(7) ? nil : Int(r.int(7)),
             app: r.text(8), bundleID: r.text(9), hash: r.text(10) ?? "", size: r.int(11), pinned: r.int(12) != 0,
             created: Date(timeIntervalSince1970: r.double(13)), used: Date(timeIntervalSince1970: r.double(14)),
             cipher: r.blob(15))
    }

    /// Every clip, pinned first, then most recently used first.
    public func all() throws -> [Clip] {
        var out: [Clip] = []
        try db.query("SELECT \(Self.columns) FROM clips ORDER BY pinned DESC, used DESC") { out.append(clip(from: $0)) }
        return out
    }

    public func clip(id: Int64) throws -> Clip? {
        var out: Clip?
        try db.query("SELECT \(Self.columns) FROM clips WHERE id=?", [.int(id)]) { out = clip(from: $0) }
        return out
    }

    public var count: Int {
        var n = 0
        try? db.query("SELECT count(*) FROM clips") { n = Int($0.int(0)) }
        return n
    }

    public func imageURL(for clip: Clip) -> URL? {
        clip.image.map { imagesDirectory.appendingPathComponent($0) }
    }

    /// The secret's value. Callers check Touch ID first.
    public func reveal(_ clip: Clip) throws -> String {
        guard let cipher = clip.cipher else { throw VaultError.corrupt }
        return try vault.open(cipher)
    }

    /// Ids of long clips whose full text contains every term (3+ characters).
    public func longMatches(_ terms: [String]) -> Set<Int64> {
        let usable = terms.filter { $0.count >= 3 }
        guard !usable.isEmpty else { return [] }
        let match = usable.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
        var ids = Set<Int64>()
        try? db.query("SELECT rowid FROM long_fts WHERE long_fts MATCH ?", [.text(match)]) { ids.insert($0.int(0)) }
        return ids
    }

    // MARK: Writing

    private func digest(_ parts: [Data]) -> String {
        var h = SHA256()
        for p in parts { h.update(data: p) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Saves a draft, applying the size rules. Re-copying something that is
    /// already saved moves it to the top instead of saving it twice.
    @discardableResult
    public func add(_ d: ClipDraft, limits: StorageLimits = .defaults, now: Date = Date()) throws -> AddResult {
        var body = d.body
        var title = d.title
        var rich = d.rich
        var cipher: Data?
        var hash: String
        var imageName: String?
        var imageBytes = Data()
        var width: Int?, height: Int?

        switch d.kind {
        case .secret:
            guard let value = d.secretValue, !value.isEmpty else { return .skipped("empty secret") }
            // Keyed hash, so the database never holds a plain hash of a password.
            hash = "s:" + (try vault.mac(value))
            cipher = try vault.seal(value)
            body = ""
            rich = nil
        case .image:
            guard let data = d.imageData else { return .skipped("no image data") }
            hash = "i:" + digest([data])
            if let existing = try existing(hash: hash) { return .bumped(try bump(existing, now: now, app: d.app, bundle: d.bundleID)) }
            switch ImageStore.prepare(data, maxBytes: limits.maxImage, oversized: limits.oversizedImage) {
            case .skip(let reason): return .skipped(reason)
            case .keep(let p):
                imageBytes = p.data
                imageName = String(hash.dropFirst(2).prefix(32)) + "." + p.ext
                width = p.width
                height = p.height
                if title.isEmpty { title = "Image \(p.width) × \(p.height)" }
            }
            body = ""
        default:
            if limits.maxText > 0, Int64(body.utf8.count) > limits.maxText {
                return .skipped("text is \(ByteFormat.string(Int64(body.utf8.count))), over the \(ByteFormat.string(limits.maxText)) limit")
            }
            if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .skipped("empty") }
            hash = "t:" + digest([Data(d.kind.rawValue.utf8), Data(body.utf8)])
        }

        if let existing = try existing(hash: hash) { return .bumped(try bump(existing, now: now, app: d.app, bundle: d.bundleID)) }

        if let imageName {
            try imageBytes.write(to: imagesDirectory.appendingPathComponent(imageName), options: .atomic)
        }
        let size = Int64(body.utf8.count + title.utf8.count + (rich?.count ?? 0) + imageBytes.count + (cipher?.count ?? 0))
        let id: Int64 = try db.transaction {
            try db.run("""
            INSERT INTO clips(kind,title,body,rich,image,width,height,app,bundle,hash,size,pinned,created,used,cipher)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,0,?,?,?)
            """, [.text(d.kind.rawValue), .text(title), .text(body), .opt(rich), .opt(imageName), .opt(width), .opt(height),
                  .opt(d.app), .opt(d.bundleID), .text(hash), .int(size), .double(now.timeIntervalSince1970),
                  .double(now.timeIntervalSince1970), .opt(cipher)])
            let id = db.lastInsertID
            if body.utf8.count > Self.inMemoryTextLimit {
                try db.run("INSERT INTO long_fts(rowid, body) VALUES(?,?)", [.int(id), .text(body)])
            }
            return id
        }
        return .added(Clip(id: id, kind: d.kind, title: title, body: body, rich: rich, image: imageName, width: width,
                           height: height, app: d.app, bundleID: d.bundleID, hash: hash, size: size, pinned: false,
                           created: now, used: now, cipher: cipher))
    }

    private func existing(hash: String) throws -> Clip? {
        var out: Clip?
        try db.query("SELECT \(Self.columns) FROM clips WHERE hash=?", [.text(hash)]) { out = clip(from: $0) }
        return out
    }

    private func bump(_ c: Clip, now: Date, app: String?, bundle: String?) throws -> Clip {
        try db.run("UPDATE clips SET used=?, app=coalesce(?,app), bundle=coalesce(?,bundle) WHERE id=?",
                   [.double(now.timeIntervalSince1970), .opt(app), .opt(bundle), .int(c.id)])
        var out = c
        out.used = now
        if let app { out.app = app }
        if let bundle { out.bundleID = bundle }
        return out
    }

    /// Marks a clip as just used, so it sorts to the top.
    public func touch(_ id: Int64, now: Date = Date()) throws {
        try db.run("UPDATE clips SET used=? WHERE id=?", [.double(now.timeIntervalSince1970), .int(id)])
    }

    public func setPinned(_ id: Int64, _ pinned: Bool) throws {
        try db.run("UPDATE clips SET pinned=? WHERE id=?", [.int(pinned ? 1 : 0), .int(id)])
    }

    public func delete(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        var images: [String] = []
        try db.transaction {
            for id in ids {
                try db.query("SELECT image FROM clips WHERE id=?", [.int(id)]) { r in
                    if let name = r.text(0) { images.append(name) }
                }
                try db.run("DELETE FROM clips WHERE id=?", [.int(id)])
                try db.run("DELETE FROM long_fts WHERE rowid=?", [.int(id)])
            }
        }
        for name in images { try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(name)) }
    }

    /// Deletes history. Pinned clips stay unless `includingPinned`.
    @discardableResult
    public func clear(includingPinned: Bool = false, since: Date? = nil) throws -> Int {
        var ids: [Int64] = []
        let cutoff = since?.timeIntervalSince1970 ?? 0
        try db.query("SELECT id FROM clips WHERE (pinned=0 OR ?) AND used>=?", [.int(includingPinned ? 1 : 0), .double(cutoff)]) {
            ids.append($0.int(0))
        }
        try delete(ids)
        return ids.count
    }

    // MARK: Limits

    /// Bytes used per category, pinned clips included.
    public func usage() throws -> [StorageCategory: Int64] {
        var out: [StorageCategory: Int64] = [:]
        for c in StorageCategory.allCases { out[c] = 0 }
        try db.query("SELECT kind, sum(size) FROM clips GROUP BY kind") { r in
            let kind = ClipKind(rawValue: r.text(0) ?? "") ?? .text
            out[kind.category, default: 0] += r.int(1)
        }
        return out
    }

    /// Removes the oldest unpinned clips until every category and the overall
    /// total are within their limits. Returns the removed ids.
    @discardableResult
    public func prune(_ limits: StorageLimits) throws -> [Int64] {
        var removed: [Int64] = []
        var use = try usage()
        for cat in StorageCategory.allCases {
            let cap = limits.cap(for: cat)
            guard cap > 0, use[cat, default: 0] > cap else { continue }
            let kinds = cat.kinds.map { "'\($0.rawValue)'" }.joined(separator: ",")
            var over = use[cat, default: 0] - cap
            try db.query("SELECT id, size FROM clips WHERE pinned=0 AND kind IN (\(kinds)) ORDER BY used ASC") { r in
                guard over > 0 else { return }
                removed.append(r.int(0))
                over -= r.int(1)
                use[cat, default: 0] -= r.int(1)
            }
        }
        try delete(removed)
        let total = use.values.reduce(0, +)
        if limits.overall > 0, total > limits.overall {
            var over = total - limits.overall
            var more: [Int64] = []
            try db.query("SELECT id, size FROM clips WHERE pinned=0 ORDER BY used ASC") { r in
                guard over > 0 else { return }
                more.append(r.int(0))
                over -= r.int(1)
            }
            try delete(more)
            removed += more
        }
        return removed
    }

    /// Deletes unpinned secrets last used before `date`.
    @discardableResult
    public func expireSecrets(before date: Date) throws -> [Int64] {
        var ids: [Int64] = []
        try db.query("SELECT id FROM clips WHERE kind='secret' AND pinned=0 AND used<?", [.double(date.timeIntervalSince1970)]) {
            ids.append($0.int(0))
        }
        try delete(ids)
        return ids
    }
}
