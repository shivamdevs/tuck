import Foundation

/// Storage limits. Zero means no limit. Pinned clips count toward usage but
/// are never removed to meet a limit.
public struct StorageLimits: Codable, Equatable, Sendable {
    public var overall: Int64
    public var perCategory: [StorageCategory: Int64]
    /// Largest image to keep, per image.
    public var maxImage: Int64
    /// What to do with an image over `maxImage`.
    public var oversizedImage: OversizedImage
    /// Largest text clip; bigger copies are skipped, not cut.
    public var maxText: Int64

    public enum OversizedImage: String, Codable, Sendable { case shrink, skip }

    public static let MB: Int64 = 1_000_000

    public static let defaults = StorageLimits(
        overall: 1_000 * MB,
        perCategory: [.text: 50 * MB, .links: 10 * MB, .images: 500 * MB, .files: 250 * MB, .secure: 5 * MB],
        maxImage: 10 * MB,
        oversizedImage: .shrink,
        maxText: 1 * MB
    )

    public init(overall: Int64, perCategory: [StorageCategory: Int64], maxImage: Int64,
                oversizedImage: OversizedImage, maxText: Int64) {
        self.overall = overall
        self.perCategory = perCategory
        self.maxImage = maxImage
        self.oversizedImage = oversizedImage
        self.maxText = maxText
    }

    public func cap(for c: StorageCategory) -> Int64 { perCategory[c] ?? 0 }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        if bytes < 1000 { return "\(bytes) bytes" }
        let f = ByteCountFormatter()
        f.countStyle = .decimal
        f.allowedUnits = [.useKB, .useMB, .useGB]
        return f.string(fromByteCount: bytes)
    }
}
