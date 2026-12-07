import Foundation

/// A parsed search: free-text terms plus `app:`, `kind:` and `is:` filters.
public struct SearchQuery: Equatable, Sendable {
    public var terms: [String] = []
    public var apps: [String] = []
    public var kinds: [ClipKind] = []
    public var pinnedOnly = false
    public var secretsOnly = false

    public init() {}

    public init(_ raw: String) {
        for token in raw.split(whereSeparator: \.isWhitespace) {
            let t = String(token)
            // An operator still being typed (`app:`) filters nothing yet.
            if ["app:", "kind:", "is:"].contains(t.lowercased()) { continue }
            let parts = t.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, !parts[1].isEmpty {
                switch parts[0].lowercased() {
                case "app":
                    apps.append(SearchIndex.appKey(parts[1]))
                    continue
                case "kind":
                    if let k = ClipKind.parse(parts[1]) { kinds += k; continue }
                case "is":
                    switch parts[1].lowercased() {
                    case "pinned": pinnedOnly = true; continue
                    case "secret", "locked", "secure": secretsOnly = true; continue
                    default: break
                    }
                default: break
                }
            }
            terms.append(SearchIndex.fold(t))
        }
    }

    public var isEmpty: Bool { terms.isEmpty && apps.isEmpty && kinds.isEmpty && !pinnedOnly && !secretsOnly }
}

/// The in-memory search index. Every clip keeps a folded (lower-case,
/// accent-free) copy of its first 4 KB as bytes; a search is a `memmem` per
/// term per clip, which is a few milliseconds for 10,000 clips. Longer text is
/// matched through the store's trigram index and merged in.
public final class SearchIndex {
    struct Entry {
        var id: Int64
        var kind: ClipKind
        var pinned: Bool
        var used: Double
        var app: [UInt8]
        var hay: [UInt8]
        var isLong: Bool
    }

    private var entries: [Entry] = []
    private var position: [Int64: Int] = [:]

    public init() {}

    public var count: Int { entries.count }

    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// An app name as `app:` matches it: folded, without spaces, so
    /// `app:googlechrome` and `app:chrome` both find Google Chrome.
    public static func appKey(_ name: String) -> String {
        fold(name).filter { !$0.isWhitespace }
    }

    private static func entry(for c: Clip) -> Entry {
        // Secrets are searchable by their label and app only, never their value.
        var text = c.title
        if !c.body.isEmpty, c.kind != .secret {
            let prefix = c.body.utf8.count > Store.inMemoryTextLimit
                ? String(decoding: c.body.utf8.prefix(Store.inMemoryTextLimit), as: UTF8.self)
                : c.body
            text += "\n" + prefix
        }
        if let w = c.width, let h = c.height { text += " \(w)x\(h) \(w)×\(h)" }
        return Entry(id: c.id, kind: c.kind, pinned: c.pinned, used: c.used.timeIntervalSince1970,
                     app: Array(appKey(c.app ?? "").utf8), hay: Array(fold(text).utf8),
                     isLong: c.body.utf8.count > Store.inMemoryTextLimit)
    }

    /// Replaces the whole index.
    public func load(_ clips: [Clip]) {
        entries = clips.map(Self.entry)
        resort()
    }

    /// Adds or replaces one clip.
    public func upsert(_ c: Clip) {
        if let i = position[c.id] { entries[i] = Self.entry(for: c) } else { entries.append(Self.entry(for: c)) }
        resort()
    }

    public func remove(_ ids: [Int64]) {
        let gone = Set(ids)
        entries.removeAll { gone.contains($0.id) }
        resort()
    }

    private func resort() {
        entries.sort { a, b in a.pinned != b.pinned ? a.pinned : a.used > b.used }
        position = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
    }

    /// Ids of matching clips, pinned first, then most recent first.
    /// `longMatches` is asked for clips whose text is longer than the
    /// in-memory prefix; pass `nil` to skip that step.
    public func search(_ q: SearchQuery, limit: Int = 500, longMatches: (([String]) -> Set<Int64>)? = nil) -> [Int64] {
        if q.isEmpty { return Array(entries.prefix(limit).map(\.id)) }
        let needles = q.terms.map { Array($0.utf8) }
        let apps = q.apps.map { Array($0.utf8) }
        let kinds = Set(q.kinds)
        var deep: Set<Int64>?
        var out: [Int64] = []
        out.reserveCapacity(min(limit, 256))
        for e in entries {
            if q.pinnedOnly && !e.pinned { continue }
            if q.secretsOnly && e.kind != .secret { continue }
            if !kinds.isEmpty && !kinds.contains(e.kind) { continue }
            if !apps.isEmpty && !apps.contains(where: { Self.hasPrefixOrContains(e.app, $0) }) { continue }
            var ok = true
            for n in needles where !Self.contains(e.hay, n) {
                ok = false
                break
            }
            if !ok && e.isLong && !needles.isEmpty {
                if deep == nil { deep = longMatches?(q.terms) ?? [] }
                ok = deep!.contains(e.id)
            }
            if ok {
                out.append(e.id)
                if out.count >= limit { break }
            }
        }
        return out
    }

    @inline(__always)
    static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        if needle.isEmpty { return true }
        if needle.count > hay.count { return false }
        return hay.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in
                memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil
            }
        }
    }

    static func hasPrefixOrContains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool { contains(hay, needle) }
}

/// Where a folded term first appears in a display string, for highlighting.
public enum Highlight {
    public static func range(of terms: [String], in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for t in terms where !t.isEmpty {
            if let r = text.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) {
                if best == nil || r.lowerBound < best!.lowerBound { best = r }
            }
        }
        return best
    }
}

/// Suggestions for the word being typed in a search: values after `app:`,
/// `kind:` and `is:`, and the operators themselves.
public struct QueryCompletion: Equatable, Sendable {
    /// What the suggestion shows, like "Google Chrome".
    public let label: String
    /// What replaces the word being typed, like "app:googlechrome".
    public let replacement: String

    public init(label: String, replacement: String) {
        self.label = label
        self.replacement = replacement
    }

    public static let kinds: [(String, String)] = [
        ("Text", "text"), ("Code", "code"), ("Links", "url"), ("Colours", "color"),
        ("Images", "image"), ("Files", "file"), ("Secure", "secret"),
    ]
    public static let flags: [(String, String)] = [("Pinned", "pinned"), ("Secure", "secret")]

    /// `apps` is the list of app names to offer, most used first.
    public static func complete(_ raw: String, apps: [String], limit: Int = 8) -> [QueryCompletion] {
        guard let last = raw.last, !last.isWhitespace,
              let token = raw.split(whereSeparator: \.isWhitespace).last.map(String.init) else { return [] }
        let lower = token.lowercased()
        guard let colon = lower.firstIndex(of: ":") else {
            guard lower.count >= 2 else { return [] }
            return ["app:", "kind:", "is:"].filter { $0.hasPrefix(lower) }
                .map { QueryCompletion(label: $0, replacement: $0) }
        }
        let op = String(lower[..<colon])
        let typed = SearchIndex.appKey(String(lower[lower.index(after: colon)...]))
        let options: [(String, String)]
        switch op {
        case "app":
            var seen = Set<String>()
            options = apps.compactMap { name in
                let key = SearchIndex.appKey(name)
                return !key.isEmpty && seen.insert(key).inserted ? (name, key) : nil
            }
        case "kind": options = kinds
        case "is": options = flags
        default: return []
        }
        let matches = options.filter { label, value in
            typed.isEmpty || value.hasPrefix(typed) || SearchIndex.appKey(label).contains(typed)
        }
        // Nothing to suggest once the value is typed out in full.
        if matches.contains(where: { $0.1 == typed }) { return [] }
        return matches.prefix(limit).map { QueryCompletion(label: $0.0, replacement: op + ":" + $0.1) }
    }

    /// The search with its last word replaced by this suggestion.
    public func applied(to raw: String) -> String {
        var words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        if !words.isEmpty { words.removeLast() }
        words.append(replacement)
        return words.joined(separator: " ") + (replacement.hasSuffix(":") ? "" : " ")
    }
}
