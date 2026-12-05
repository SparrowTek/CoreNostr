//
//  NIP92.swift
//  CoreNostr
//
//  NIP-92: Media Attachments (with the fields of NIP-94)
//  https://github.com/nostr-protocol/nips/blob/master/92.md
//

import Foundation

/// What an `imeta` tag says about one media URL in an event's content.
///
/// The fields are those of NIP-94. Only ``url`` is required; a reader has to cope with any
/// of the others missing.
public struct MediaAttachment: Sendable, Equatable, Hashable, Codable {
    /// Pixel size of an image or video.
    public struct Dimensions: Sendable, Equatable, Hashable, Codable {
        public let width: Int
        public let height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }

        /// Parses `<width>x<height>`, as the `dim` field writes it.
        public init?(_ string: String) {
            let parts = string.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let width = Int(parts[0]), let height = Int(parts[1]),
                  width > 0, height > 0 else { return nil }
            self.init(width: width, height: height)
        }

        /// `<width>x<height>`
        public var description: String { "\(width)x\(height)" }

        /// Width divided by height.
        public var aspectRatio: Double { Double(width) / Double(height) }
    }

    /// Where the file is.
    public let url: String
    /// The MIME type (`m`), lower-case.
    public let mimeType: String?
    /// A blurhash to show while the file loads.
    public let blurhash: String?
    /// The pixel size (`dim`).
    public let dimensions: Dimensions?
    /// A description for people who cannot see the media.
    public let alt: String?
    /// SHA-256 of the file, in hex (`x`).
    public let sha256: String?
    /// SHA-256 of the file before the server transformed it, in hex (`ox`).
    public let originalSha256: String?
    /// The size in bytes.
    public let size: Int?
    /// A preview image: the poster of a video, a smaller version of a picture (`image`, else `thumb`).
    public let previewImage: String?
    /// Other places the same file can be fetched from.
    public let fallbacks: [String]

    public init(
        url: String,
        mimeType: String? = nil,
        blurhash: String? = nil,
        dimensions: Dimensions? = nil,
        alt: String? = nil,
        sha256: String? = nil,
        originalSha256: String? = nil,
        size: Int? = nil,
        previewImage: String? = nil,
        fallbacks: [String] = []
    ) {
        self.url = url
        self.mimeType = mimeType?.lowercased()
        self.blurhash = blurhash
        self.dimensions = dimensions
        self.alt = alt
        self.sha256 = sha256
        self.originalSha256 = originalSha256
        self.size = size
        self.previewImage = previewImage
        self.fallbacks = fallbacks
    }

    /// Reads an `imeta` tag. Nil if it is not one or names no URL.
    ///
    /// Each entry after the tag name is `<field> <value>`: the field name ends at the first
    /// space and the value is everything after it.
    public init?(imetaTag tag: [String]) {
        guard tag.first == "imeta" else { return nil }

        var fields: [String: String] = [:]
        var fallbacks: [String] = []
        for entry in tag.dropFirst() {
            guard let space = entry.firstIndex(of: " ") else { continue }
            let name = String(entry[..<space])
            let value = String(entry[entry.index(after: space)...])
            guard !value.isEmpty else { continue }
            if name == "fallback" {
                fallbacks.append(value)
            } else if fields[name] == nil {
                fields[name] = value
            }
        }

        guard let url = fields["url"] else { return nil }
        self.init(
            url: url,
            mimeType: fields["m"],
            blurhash: fields["blurhash"],
            dimensions: fields["dim"].flatMap(Dimensions.init),
            alt: fields["alt"],
            sha256: fields["x"],
            originalSha256: fields["ox"],
            size: fields["size"].flatMap { Int($0) },
            previewImage: fields["image"] ?? fields["thumb"],
            fallbacks: fallbacks
        )
    }

    /// This attachment as an `imeta` tag.
    ///
    /// NIP-92 wants a URL and at least one other field: for an attachment that knows
    /// nothing but its URL this is still a well-formed tag, and a writer should leave it out.
    public var imetaTag: [String] {
        var tag = ["imeta", "url \(url)"]
        if let mimeType { tag.append("m \(mimeType)") }
        if let dimensions { tag.append("dim \(dimensions.description)") }
        if let blurhash { tag.append("blurhash \(blurhash)") }
        if let alt, !alt.isEmpty { tag.append("alt \(alt)") }
        if let sha256 { tag.append("x \(sha256)") }
        if let originalSha256 { tag.append("ox \(originalSha256)") }
        if let size { tag.append("size \(size)") }
        if let previewImage { tag.append("image \(previewImage)") }
        tag.append(contentsOf: fallbacks.map { "fallback \($0)" })
        return tag
    }

    /// Whether anything besides the URL is known.
    public var hasMetadata: Bool {
        mimeType != nil || blurhash != nil || dimensions != nil || alt != nil || sha256 != nil
            || originalSha256 != nil || size != nil || previewImage != nil || !fallbacks.isEmpty
    }

    /// Whether the MIME type says this is an image.
    public var isImage: Bool { mimeType?.hasPrefix("image/") == true }

    /// Whether the MIME type says this is a video.
    public var isVideo: Bool { mimeType?.hasPrefix("video/") == true }

    /// Whether the MIME type says this is audio.
    public var isAudio: Bool { mimeType?.hasPrefix("audio/") == true }
}

extension NostrEvent {
    /// The media the event describes with `imeta` tags, in tag order, one per URL.
    public var mediaAttachments: [MediaAttachment] {
        var seen = Set<String>()
        return tags.compactMap { tag in
            guard let attachment = MediaAttachment(imetaTag: tag), seen.insert(attachment.url).inserted else { return nil }
            return attachment
        }
    }
}
