import Foundation

/// Spots passwords, API keys, tokens, private keys and card numbers in copied
/// text. Everything runs on this Mac; nothing is looked up anywhere.
public enum SecretDetector {
    public struct Options: OptionSet, Sendable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// API keys, tokens and private keys.
        public static let keys = Options(rawValue: 1)
        /// Card numbers that pass the Luhn check.
        public static let cards = Options(rawValue: 2)
        /// Single tokens that look like generated passwords.
        public static let passwords = Options(rawValue: 4)
        public static let all: Options = [.keys, .cards, .passwords]
    }

    public struct Match: Equatable, Sendable {
        public let label: String
    }

    private struct Rule {
        let label: String
        let regex: NSRegularExpression
    }

    private static let rules: [Rule] = {
        let raw: [(String, String)] = [
            ("Private key", #"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY(?: BLOCK)?-----"#),
            ("GitHub token", #"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})\b"#),
            ("GitLab token", #"\bglpat-[A-Za-z0-9_\-]{20,}\b"#),
            ("Anthropic API key", #"\bsk-ant-[A-Za-z0-9_\-]{20,}"#),
            ("OpenAI API key", #"\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_\-]{32,}"#),
            ("Stripe secret key", #"\b(?:sk|rk)_live_[A-Za-z0-9]{20,}\b"#),
            ("AWS access key", #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#),
            ("Google API key", #"\bAIza[0-9A-Za-z_\-]{35}\b"#),
            ("Slack token", #"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#),
            ("npm token", #"\bnpm_[A-Za-z0-9]{36}\b"#),
            ("JSON web token", #"\beyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),
            ("Connection string", #"\b[a-z][a-z0-9+]{1,20}://[^\s:/@]+:[^\s@/]{3,}@[^\s]+"#),
            ("Secret assignment", #"(?i)\b(?:password|passwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token|client[_-]?secret)\s*[:=]\s*["']?[^\s"']{8,}"#),
        ]
        return raw.map { Rule(label: $0.0, regex: try! NSRegularExpression(pattern: $0.1)) }
    }()

    /// Returns a label when the text should be treated as a secret.
    public static func detect(_ text: String, options: Options = .all) -> Match? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // Long documents are not secrets as a whole, unless they hold a private key.
        if t.utf8.count > 16_384 {
            if options.contains(.keys), t.contains("PRIVATE KEY-----") { return Match(label: "Private key") }
            return nil
        }
        if options.contains(.keys) {
            let range = NSRange(t.startIndex..., in: t)
            for rule in rules where rule.regex.firstMatch(in: t, range: range) != nil {
                return Match(label: rule.label)
            }
        }
        if options.contains(.cards), isCardNumber(t) { return Match(label: "Card number") }
        if options.contains(.passwords), looksLikePassword(t) { return Match(label: "Password") }
        return nil
    }

    /// 13 to 19 digits, optionally grouped by spaces or dashes, passing Luhn.
    public static func isCardNumber(_ t: String) -> Bool {
        guard t.count <= 23, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == " " || $0 == "-") }) else { return false }
        let digits = t.compactMap { $0.wholeNumberValue }
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
        }
        return sum % 10 == 0
    }

    /// A single token of 10 to 64 characters mixing at least three of lower,
    /// upper, digits and symbols, with enough entropy to be generated.
    /// URLs, paths, hex hashes and UUIDs are excluded.
    public static func looksLikePassword(_ t: String) -> Bool {
        guard (10...64).contains(t.count), !t.contains(where: { $0.isWhitespace }) else { return false }
        if t.contains("://") || t.hasPrefix("/") || t.hasPrefix("~") || t.hasPrefix("#") || t.hasPrefix("@") { return false }
        if t.allSatisfy({ $0.isHexDigit || $0 == "-" }) { return false }
        if t.filter({ $0 == "." || $0 == "/" || $0 == "_" }).count >= 3 { return false }
        if t.contains("@") && t.contains(".") { return false }
        var classes = 0
        if t.contains(where: { $0.isLowercase }) { classes += 1 }
        if t.contains(where: { $0.isUppercase }) { classes += 1 }
        if t.contains(where: { $0.isNumber }) { classes += 1 }
        if t.contains(where: { !$0.isLetter && !$0.isNumber }) { classes += 1 }
        guard classes >= 3 else { return false }
        // Identifiers like camelCase or snake_case names are words, not passwords.
        let letters = t.filter(\.isLetter).count
        if Double(letters) / Double(t.count) > 0.85 && !t.contains(where: { !$0.isLetter && !$0.isNumber && $0 != "_" }) {
            return false
        }
        return entropy(t) >= 3.0
    }

    static func entropy(_ t: String) -> Double {
        var counts: [Character: Int] = [:]
        for c in t { counts[c, default: 0] += 1 }
        let n = Double(t.count)
        return counts.values.reduce(0) { acc, c in
            let p = Double(c) / n
            return acc - p * log2(p)
        }
    }
}
