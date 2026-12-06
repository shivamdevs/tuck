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
            let parts = t.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, !parts[1].isEmpty {
                switch parts[0].lowercased() {
                case "app":
                    apps.append(SearchIndex.fold(parts[1]))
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
                     app: Array(fold(c.app ?? "").utf8), hay: Array(fold(text).utf8),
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
