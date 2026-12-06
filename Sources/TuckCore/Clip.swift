import Foundation

/// What a clip holds. The kind decides its icon, its preview and which
/// storage category it counts against.
public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, code, url, color, image, file, secret

    public var category: StorageCategory {
        switch self {
        case .text, .code, .color: return .text
        case .url: return .links
        case .image: return .images
        case .file: return .files
        case .secret: return .secure
        }
    }

    /// Names accepted by `kind:` in search and by the CLI.
    public static func parse(_ s: String) -> [ClipKind]? {
        switch s.lowercased() {
        case "text": return [.text]
        case "code": return [.code]
        case "url", "link", "links": return [.url]
        case "color", "colour": return [.color]
        case "image", "images": return [.image]
        case "media": return [.image, .color]
        case "file", "files": return [.file]
        case "secret", "secrets", "secure": return [.secret]
        default: return nil
        }
    }
}

/// One saved clipboard item.
public struct Clip: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64
    public var kind: ClipKind
    /// One-line label for lists. For secrets it is the detector's label
    /// ("GitHub token"), never the value.
    public var title: String
    /// Full plain text. Empty for images and secrets.
    public var body: String
    /// RTF, when the source app offered rich text.
    public var rich: Data?
    /// File name of the image inside the images folder.
    public var image: String?
    public var width: Int?
    public var height: Int?
    public var app: String?
    public var bundleID: String?
    public var hash: String
    /// Bytes this clip costs on disk; what the storage limits count.
    public var size: Int64
    public var pinned: Bool
    public var created: Date
    /// Last copied or pasted. History is ordered by this.
    public var used: Date
    /// AES-GCM sealed value, for secrets only.
    public var cipher: Data?

    public var isSecret: Bool { kind == .secret }

    public init(id: Int64, kind: ClipKind, title: String, body: String, rich: Data? = nil, image: String? = nil,
                width: Int? = nil, height: Int? = nil, app: String? = nil, bundleID: String? = nil, hash: String,
                size: Int64, pinned: Bool, created: Date, used: Date, cipher: Data? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.rich = rich
        self.image = image
        self.width = width
        self.height = height
        self.app = app
        self.bundleID = bundleID
        self.hash = hash
        self.size = size
        self.pinned = pinned
        self.created = created
        self.used = used
        self.cipher = cipher
    }
}

/// A clip before it is saved.
public struct ClipDraft: Sendable {
    public var kind: ClipKind
    public var title: String
    public var body: String
    public var rich: Data?
    public var imageData: Data?
    public var imageUTI: String?
    public var app: String?
    public var bundleID: String?
    public var secretValue: String?

    public init(kind: ClipKind, title: String, body: String, rich: Data? = nil, imageData: Data? = nil,
                imageUTI: String? = nil, app: String? = nil, bundleID: String? = nil, secretValue: String? = nil) {
        self.kind = kind
        self.title = title
        self.body = body
        self.rich = rich
        self.imageData = imageData
        self.imageUTI = imageUTI
        self.app = app
        self.bundleID = bundleID
        self.secretValue = secretValue
    }

    /// Builds a draft from plain text: classifies it and, when `detect` allows,
    /// turns anything that looks like a secret into a secret draft.
    public static func fromText(_ text: String, rich: Data? = nil, app: String? = nil, bundleID: String? = nil,
                                detect: SecretDetector.Options = .all) -> ClipDraft {
        if let match = SecretDetector.detect(text, options: detect) {
            return ClipDraft(kind: .secret, title: match.label, body: "", app: app, bundleID: bundleID, secretValue: text)
        }
        let kind = Classifier.kind(of: text)
        return ClipDraft(kind: kind, title: Classifier.title(for: text), body: text, rich: kind == .text ? rich : nil,
                         app: app, bundleID: bundleID)
    }
}

public enum StorageCategory: String, Codable, CaseIterable, Sendable {
    case text, links, images, files, secure

    public var displayName: String {
        switch self {
        case .text: return "Text and code"
        case .links: return "Links"
        case .images: return "Images"
        case .files: return "Files"
        case .secure: return "Secure clips"
        }
    }

    public var kinds: [ClipKind] { ClipKind.allCases.filter { $0.category == self } }
}
