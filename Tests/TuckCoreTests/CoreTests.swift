import CoreGraphics
import Foundation
import Testing
import TuckCore

func tempStore() throws -> Store {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tuck-test-\(UUID().uuidString)")
    return try Store(directory: dir, vault: Vault(provider: StaticKeyProvider()))
}

@Suite struct ClassifierTests {
    @Test(arguments: [
        ("https://github.com/shivamdevs/alm", ClipKind.url),
        ("www.example.com", .url),
        ("#F2542D", .color),
        ("rgb(10, 20, 30)", .color),
        ("git rebase -i origin/main", .code),
        ("brew update && brew upgrade", .code),
        ("{\n  \"name\": \"tuck\",\n  \"version\": \"0.1.0\"\n}", .code),
        ("func paste() { post(.v) }", .code),
        ("Moved the hotkey setup into AppDelegate so it registers before the first window opens.", .text),
        ("Lunch at 1?", .text),
    ])
    func kinds(text: String, kind: ClipKind) {
        #expect(Classifier.kind(of: text) == kind)
    }

    @Test func titleIsFirstNonEmptyLine() {
        #expect(Classifier.title(for: "\n\n  hello\nworld") == "hello world")
        #expect(Classifier.title(for: "{\n  \"a\": 1\n}") == "{ \"a\": 1 }")
    }
}

@Suite struct SecretTests {
    @Test(arguments: [
        ("ghp_" + String(repeating: "a1B2", count: 9), "GitHub token"),
        ("AKIAIOSFODNN7EXAMPLE", "AWS access key"),
        ("sk-ant-api03-" + String(repeating: "x", count: 40), "Anthropic API key"),
        ("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----", "Private key"),
        ("postgres://admin:hunter2pass@db.internal:5432/app", "Connection string"),
        ("API_KEY=9f8e7d6c5b4a3f2e1d0c", "Secret assignment"),
        ("4111 1111 1111 1111", "Card number"),
        ("Tr0ub4dor&3xK!q", "Password"),
    ])
    func detects(text: String, label: String) {
        #expect(SecretDetector.detect(text)?.label == label)
    }

    @Test(arguments: [
        "hello world",
        "https://developer.apple.com/documentation/appkit/nspasteboard",
        "550e8400-e29b-41d4-a716-446655440000",
        "d41d8cd98f00b204e9800998ecf8427e",
        "/Users/me/Documents/Q1-roadmap.pdf",
        "NSPasteboardTypeString",
        "shivam@example.com",
        "1234 5678 9012 3456",
        "git rebase -i origin/main",
        "applicationDidFinishLaunching",
    ])
    func ignores(text: String) {
        #expect(SecretDetector.detect(text) == nil)
    }

    @Test func optionsTurnDetectorsOff() {
        #expect(SecretDetector.detect("4111 1111 1111 1111", options: [.keys]) == nil)
        #expect(SecretDetector.detect("AKIAIOSFODNN7EXAMPLE", options: [.cards]) == nil)
    }
}

@Suite struct StoreTests {
    @Test func addDedupesAndBumps() throws {
        let s = try tempStore()
        let a = try s.add(.fromText("hello"), now: Date(timeIntervalSince1970: 100))
        let b = try s.add(.fromText("world"), now: Date(timeIntervalSince1970: 200))
        let again = try s.add(.fromText("hello"), now: Date(timeIntervalSince1970: 300))
        guard case .added = a, case .added = b, case .bumped(let c) = again else { Issue.record("wrong results"); return }
        #expect(c.id == a.clip?.id)
        #expect(try s.all().map(\.body) == ["hello", "world"])
    }

    @Test func secretsAreSealed() throws {
        let s = try tempStore()
        let token = "ghp_" + String(repeating: "Zx9", count: 12)
        let r = try s.add(.fromText(token))
        let c = try #require(r.clip)
        #expect(c.kind == .secret)
        #expect(c.title == "GitHub token")
        #expect(c.body.isEmpty)
        #expect(!(c.cipher.map { String(decoding: $0, as: UTF8.self).contains(token) } ?? true))
        #expect(!c.hash.contains(token))
        #expect(try s.reveal(c) == token)
        // The database file never holds the value in the clear.
        let raw = try Data(contentsOf: s.directory.appendingPathComponent("tuck.sqlite"))
        #expect(raw.range(of: Data(token.utf8)) == nil)
        if case .bumped = try s.add(.fromText(token)) {} else { Issue.record("secret not deduped") }
    }

    @Test func textOverLimitIsSkipped() throws {
        let s = try tempStore()
        var limits = StorageLimits.defaults
        limits.maxText = 10
        if case .skipped = try s.add(.fromText("this is longer than ten bytes"), limits: limits) {} else {
            Issue.record("expected skip")
        }
    }

    @Test func pruneRespectsCategoryOverallAndPins() throws {
        let s = try tempStore()
        for i in 0..<20 {
            try s.add(.fromText("note number \(i) " + String(repeating: "x", count: 100)), now: Date(timeIntervalSince1970: Double(i)))
        }
        let oldest = try #require(try s.all().last)
        try s.setPinned(oldest.id, true)
        var limits = StorageLimits.defaults
        limits.perCategory[.text] = 1_000
        try s.prune(limits)
        let left = try s.all()
        #expect(left.contains { $0.id == oldest.id })
        #expect(try s.usage()[.text]! <= 1_000 + oldest.size)
        // Overall limit
        limits.perCategory[.text] = 0
        limits.overall = 300
        try s.prune(limits)
        #expect(try s.all().filter { !$0.pinned }.count <= 2)
    }

    @Test func expireSecrets() throws {
        let s = try tempStore()
        try s.add(.fromText("AKIAIOSFODNN7EXAMPLE"), now: Date(timeIntervalSince1970: 10))
        try s.add(.fromText("plain"), now: Date(timeIntervalSince1970: 10))
        #expect(try s.expireSecrets(before: Date(timeIntervalSince1970: 20)).count == 1)
        #expect(try s.all().map(\.body) == ["plain"])
    }

    @Test func imagesAreStoredAndShrunk() throws {
        let s = try tempStore()
        // A noisy 1200x900 image, which compresses badly.
        let w = 1200, h = 900
        var px = [UInt8](repeating: 0, count: w * h * 4)
        var seed: UInt32 = 7
        for i in stride(from: 0, to: px.count, by: 4) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            px[i] = UInt8(truncatingIfNeeded: seed >> 24); px[i + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            px[i + 2] = UInt8(truncatingIfNeeded: seed >> 8); px[i + 3] = 255
        }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let png = ImageStore.encode(ctx.makeImage()!, as: .png, quality: nil)!
        var limits = StorageLimits.defaults
        limits.maxImage = 500_000
        let c = try #require(try s.add(ClipDraft(kind: .image, title: "", body: "", imageData: png), limits: limits).clip)
        let url = try #require(s.imageURL(for: c))
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! Int
        #expect(size <= 500_000)
        #expect(c.size <= 600_000)
        limits.oversizedImage = .skip
        let png2 = png + Data([0]) // different hash
        if case .skipped = try s.add(ClipDraft(kind: .image, title: "", body: "", imageData: png2), limits: limits) {} else {
            Issue.record("expected skip")
        }
        try s.delete([c.id])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

@Suite struct SearchTests {
    func sample() throws -> (Store, SearchIndex) {
        let s = try tempStore()
        let texts = ["brew update && brew upgrade", "git rebase -i origin/main", "https://github.com/shivamdevs/alm",
                     "Café menu for Friday", "AKIAIOSFODNN7EXAMPLE"]
        for (i, t) in texts.enumerated() {
            try s.add(.fromText(t, app: i == 2 ? "Safari" : "Terminal"), now: Date(timeIntervalSince1970: Double(i)))
        }
        try s.add(.fromText("header\n" + String(repeating: "lorem ipsum ", count: 600) + "needle-at-the-end"),
                  now: Date(timeIntervalSince1970: 50))
        let idx = SearchIndex()
        idx.load(try s.all())
        return (s, idx)
    }

    func titles(_ s: Store, _ ids: [Int64]) -> [String] { ids.compactMap { try? s.clip(id: $0)?.title } }

    @Test func termsAndFilters() throws {
        let (s, idx) = try sample()
        #expect(titles(s, idx.search(SearchQuery("brew"))) == ["brew update && brew upgrade"])
        #expect(titles(s, idx.search(SearchQuery("CAFE"))) == ["Café menu for Friday"])
        #expect(titles(s, idx.search(SearchQuery("app:safari"))) == ["https://github.com/shivamdevs/alm"])
        // A bare operator, as the panel's filter chips insert it, filters nothing yet.
        #expect(SearchQuery("app:").isEmpty)
        #expect(SearchQuery("brew app: ").terms == ["brew"])
        #expect(SearchQuery("app:Google Chrome").apps == ["google"])
        #expect(titles(s, idx.search(SearchQuery("kind:code origin"))) == ["git rebase -i origin/main"])
        #expect(titles(s, idx.search(SearchQuery("is:secret"))) == ["AWS access key"])
        #expect(idx.search(SearchQuery("AKIAIOSFODNN7")).isEmpty, "secret values are not searchable")
    }

    @Test func completions() {
        let apps = ["Google Chrome", "Safari", "Slack", "safari"]
        #expect(QueryCompletion.complete("rebase app:", apps: apps).map(\.label) == ["Google Chrome", "Safari", "Slack"])
        #expect(QueryCompletion.complete("app:s", apps: apps).map(\.replacement) == ["app:safari", "app:slack"])
        #expect(QueryCompletion.complete("app:chrome", apps: apps).map(\.replacement) == ["app:googlechrome"])
        #expect(QueryCompletion.complete("app:safari", apps: apps).isEmpty)
        #expect(QueryCompletion.complete("app:safari ", apps: apps).isEmpty)
        #expect(QueryCompletion.complete("kind:co", apps: []).map(\.replacement) == ["kind:code", "kind:color"])
        #expect(QueryCompletion.complete("is:", apps: []).map(\.replacement) == ["is:pinned", "is:secret"])
        #expect(QueryCompletion.complete("ki", apps: []).map(\.replacement) == ["kind:"])
        #expect(QueryCompletion.complete("k", apps: []).isEmpty)
        let c = QueryCompletion(label: "Safari", replacement: "app:safari")
        #expect(c.applied(to: "rebase app:sa") == "rebase app:safari ")
        #expect(QueryCompletion(label: "app:", replacement: "app:").applied(to: "x ap") == "x app:")
    }

    @Test func longClipsUseTheTrigramIndex() throws {
        let (s, idx) = try sample()
        #expect(idx.search(SearchQuery("needle-at")).isEmpty)
        let hits = titles(s, idx.search(SearchQuery("needle-at"), longMatches: s.longMatches))
        #expect(hits.count == 1 && hits[0].hasPrefix("header lorem"))
    }

    @Test func benchmarkTenThousandClips() throws {
        let idx = SearchIndex()
        let words = ["swift", "pasteboard", "release", "notarize", "panel", "search", "token", "rebase", "brew", "image",
                     "keyboard", "menu", "storage", "limit", "pinned", "history", "clipboard", "faster", "touch", "secret"]
        var rng = SystemRandomNumberGenerator()
        var clips: [Clip] = []
        for i in 0..<10_000 {
            let n = Int.random(in: 5...60, using: &rng)
            let body = (0..<n).map { _ in words.randomElement(using: &rng)! }.joined(separator: " ") + " #\(i)"
            clips.append(Clip(id: Int64(i), kind: .text, title: String(body.prefix(60)), body: body, app: "Notes",
                              hash: "\(i)", size: Int64(body.utf8.count), pinned: false,
                              created: Date(), used: Date(timeIntervalSince1970: Double(i))))
        }
        idx.load(clips)
        // Median of 7 timed runs per query after a warm-up, so one scheduling
        // hiccup on a shared CI machine doesn't decide the result.
        var worst = 0.0
        for q in ["s", "sw", "swi", "swift", "notarize panel", "zzz-not-there", "kind:text faster", "#9999"] {
            let query = SearchQuery(q)
            _ = idx.search(query)
            var times: [Double] = []
            for _ in 0..<7 {
                let t0 = DispatchTime.now().uptimeNanoseconds
                _ = idx.search(query)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
            }
            worst = max(worst, times.sorted()[3])
        }
        print("search benchmark: worst median \(String(format: "%.2f", worst)) ms over 10,000 clips")
        #expect(worst < 10, "search took \(worst) ms")
    }
}
