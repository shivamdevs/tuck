import Foundation

/// Labels plain text as a URL, colour, code or text, and makes its list title.
public enum Classifier {
    public static func kind(of text: String) -> ClipKind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .text }
        if isURL(t) { return .url }
        if isColor(t) { return .color }
        if looksLikeCode(t) { return .code }
        return .text
    }

    /// The first 200 characters with runs of whitespace and newlines collapsed,
    /// so `{` on its own line still gives a useful title.
    public static func title(for text: String) -> String {
        var out = ""
        var space = false
        for ch in text.prefix(400) {
            if ch.isWhitespace || ch.isNewline {
                space = !out.isEmpty
                continue
            }
            if space { out.append(" "); space = false }
            out.append(ch)
            if out.count >= 200 { return out + "…" }
        }
        return out.isEmpty ? "(whitespace)" : out
    }

    static func isURL(_ t: String) -> Bool {
        guard !t.contains(where: { $0.isWhitespace }) else { return false }
        let lower = t.lowercased()
        let schemes = ["http://", "https://", "ftp://", "mailto:", "file://", "ssh://", "git@"]
        if schemes.contains(where: lower.hasPrefix) { return true }
        if lower.hasPrefix("www.") && lower.contains(".") { return true }
        return false
    }

    static func isColor(_ t: String) -> Bool {
        let lower = t.lowercased()
        if lower.hasPrefix("#") {
            let hex = lower.dropFirst()
            return [3, 4, 6, 8].contains(hex.count) && hex.allSatisfy(\.isHexDigit)
        }
        for fn in ["rgb(", "rgba(", "hsl(", "hsla(", "oklch(", "oklab("] where lower.hasPrefix(fn) && lower.hasSuffix(")") {
            return lower.count < 64
        }
        return false
    }

    static let shellStarts: Set<String> = [
        "git", "brew", "npm", "npx", "yarn", "pnpm", "bun", "cd", "ls", "cat", "grep", "rg", "sudo", "docker",
        "kubectl", "swift", "xcodebuild", "xcrun", "go", "cargo", "python", "python3", "pip", "node", "curl", "wget",
        "ssh", "scp", "make", "export", "echo", "mkdir", "rm", "mv", "cp", "chmod", "chown", "tar", "open", "defaults",
        "gh", "alm", "tuck", "./",
    ]

    static func looksLikeCode(_ t: String) -> Bool {
        let firstWord = t.split(whereSeparator: { $0 == " " || $0.isNewline }).first.map(String.init) ?? ""
        if shellStarts.contains(firstWord) || firstWord.hasPrefix("./") || t.hasPrefix("$ ") { return true }
        var score = 0
        let lines = t.split(whereSeparator: \.isNewline)
        if lines.count > 1 && lines.contains(where: { $0.hasPrefix("  ") || $0.hasPrefix("\t") }) { score += 2 }
        for token in ["{", "}", "};", "=>", "->", "()", "==", "!=", "&&", "||", "::", "</", "/>", "import ", "func ",
                      "def ", "let ", "const ", "var ", "return ", "class ", "#include", "SELECT ", "fn "] where t.contains(token) {
            score += 1
        }
        if t.hasSuffix(";") { score += 1 }
        let symbols = t.filter { "{}[]();=<>".contains($0) }.count
        if t.count > 0 && Double(symbols) / Double(t.count) > 0.06 { score += 1 }
        // Prose with the odd bracket stays text.
        let words = t.split(separator: " ").count
        if words > 12 && symbols < 3 { return false }
        return score >= 3
    }
}
