import Foundation

/// One row of the Hugging Face model-details table shown on the card.
nonisolated struct ModelFact: Hashable, Sendable, Identifiable {
    let label: String
    let value: String

    var id: String { label }
}

/// A base model from Hugging Face plus the MLX checkpoints the app can run.
/// Text and facts mirror the model card on Hugging Face.
///
/// Adding a family needs no artwork: the UI identifies it by the publisher's
/// Hugging Face avatar, and the publisher comes from `hfURL` unless given. The
/// system model is a family too, but not one of `ModelCatalog.families`.
nonisolated struct ModelFamily: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Hugging Face organization or user that created the base model. Drives
    /// the avatar in the library, so it names the model's creator, not a
    /// re-host such as `mlx-community` that may serve the checkpoints.
    let author: String
    let tagline: String
    let summary: String
    let highlights: [String]
    let caveat: String?
    let facts: [ModelFact]
    let parameters: String
    let context: String
    let capability: String
    /// The base model card: `https://huggingface.co/<author>/<model>`, or the
    /// page of the system model at Apple.
    let hfURL: URL
    let variants: [ModelVariant]

    init(
        id: String,
        title: String,
        author: String? = nil,
        tagline: String,
        summary: String,
        highlights: [String],
        caveat: String?,
        facts: [ModelFact],
        parameters: String,
        context: String,
        capability: String,
        hfURL: URL,
        variants: [ModelVariant]
    ) {
        self.id = id
        self.title = title
        self.author = author ?? Self.owner(of: hfURL) ?? ""
        self.tagline = tagline
        self.summary = summary
        self.highlights = highlights
        self.caveat = caveat
        self.facts = facts
        self.parameters = parameters
        self.context = context
        self.capability = capability
        self.hfURL = hfURL
        self.variants = variants
    }

    var isSystem: Bool { id == Self.appleID }

    var supportsImages: Bool { variants.contains(where: \.supportsImages) }

    /// "Spark-X2.6-4B" as "Spark-X2.6" and "4B": titles end with the size, and
    /// lists set it apart. `nil` when a title has no size.
    var nameParts: (name: String, size: String?) {
        guard let dash = title.lastIndex(of: "-") else { return (title, nil) }
        let size = title[title.index(after: dash)...]
        guard size.last == "B", Double(size.dropLast()) != nil else { return (title, nil) }
        return (String(title[..<dash]), String(size))
    }

    /// First path component of a Hugging Face model URL: the repo owner.
    static func owner(of url: URL) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count >= 2, let owner = components.first, !owner.isEmpty else {
            return nil
        }
        return owner
    }
}

nonisolated extension ModelFamily {
    static let textID = "lfm3-1.7b"
    static let visionID = "lfm3-vl-2b"
    static let qwen35FourBID = "qwen3.5-4b"
    static let qwen35TwoBID = "qwen3.5-2b"
    static let miniCPM5OneBID = "minicpm5-1b"
    static let miniCPM5TwoBID = "minicpm5-2b"
    static let sparkFourBID = "spark-x2.6-4b"
    static let sparkOnePointSevenBID = "spark-x2.6-1.7b"
    static let nanbeigeThreeBID = "nanbeige4.3-3b"
    /// The model built into iOS and macOS, see `SystemModel`.
    static let appleID = "apple"
}
