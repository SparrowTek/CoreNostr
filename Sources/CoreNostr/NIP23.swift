//
//  NIP23.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// NIP-23: Long-form Content
/// https://github.com/nostr-protocol/nips/blob/master/23.md
///
/// Defines long-form text content (articles/blog posts) as addressable events.

// MARK: - Long-form Content

/// A long-form article or blog post: a kind 30023 event, or a kind 30024 draft of one.
///
/// Only the identifier is the article's own; title, summary, image and the date of
/// first publication are optional in NIP-23, and an article that lacks them is still
/// an article.
///
/// To change an article that exists, read it from its event, change the value and
/// publish that. Tags this type does not model are carried in ``customTags``, so
/// they are still there afterwards:
///
/// ```swift
/// guard var article = event.parseLongFormContent() else { return }
/// article.content = revisedText
/// let template = article.template()
/// ```
public struct LongFormContent: Sendable, Equatable {
    /// Unique identifier for the article: the value of its `d` tag
    public var identifier: String
    
    /// Article title
    public var title: String?
    
    /// Markdown content
    public var content: String
    
    /// Optional article summary
    public var summary: String?
    
    /// Optional header image URL
    public var image: String?
    
    /// Optional first publication timestamp
    public var publishedAt: Date?
    
    /// Hashtags/topics
    public var hashtags: [String]
    
    /// Whether this is a draft
    public var isDraft: Bool
    
    /// Every other tag of the article: what this type has no property for.
    public var customTags: [[String]]
    
    /// What the text cites: its `nostr:` links (NIP-27), in the order they appear.
    public var references: [NostrReference] {
        NostrReference.parseFromText(content)
    }
    
    /// The kind the article is published as: 30023, or 30024 for a draft.
    public var kind: EventKind {
        isDraft ? .longFormDraft : .longFormContent
    }
    
    /// Initialize a long-form content article
    public init(
        identifier: String,
        title: String? = nil,
        content: String,
        summary: String? = nil,
        image: String? = nil,
        publishedAt: Date? = nil,
        hashtags: [String] = [],
        isDraft: Bool = false,
        customTags: [[String]] = []
    ) {
        self.identifier = identifier
        self.title = title
        self.content = content
        self.summary = summary
        self.image = image
        self.publishedAt = publishedAt
        self.hashtags = hashtags
        self.isDraft = isDraft
        self.customTags = customTags
    }
    
    /// Initialize an article with references to tag beyond those its text cites.
    @available(*, deprecated, message: "What an article cites is read from its text. Pass tags for anything else in customTags.")
    public init(
        identifier: String,
        title: String? = nil,
        content: String,
        summary: String? = nil,
        image: String? = nil,
        publishedAt: Date? = nil,
        hashtags: [String] = [],
        references: [NostrReference],
        isDraft: Bool = false,
        customTags: [[String]] = []
    ) {
        self.init(
            identifier: identifier,
            title: title,
            content: content,
            summary: summary,
            image: image,
            publishedAt: publishedAt,
            hashtags: hashtags,
            isDraft: isDraft,
            customTags: customTags + references.flatMap { $0.toTags() }
        )
    }
    
    /// Create tags for the event
    ///
    /// The article's own fields come first, then tags for each event, address and
    /// profile the text cites that ``customTags`` does not name already (NIP-27: a
    /// `q` tag for what is cited and a `p` tag for its author), then ``customTags``
    /// as they are.
    public func toTags() -> [[String]] {
        var tags = [["d", identifier]]
        
        if let title {
            tags.append(["title", title])
        }
        if let summary {
            tags.append(["summary", summary])
        }
        if let image {
            tags.append(["image", image])
        }
        if let publishedAt, let seconds = Int64(exactly: publishedAt.timeIntervalSince1970.rounded(.down)) {
            tags.append(["published_at", String(seconds)])
        }
        
        var topics = Set<String>()
        for topic in hashtags.map(Self.topic) where !topic.isEmpty {
            if topics.insert(topic).inserted {
                tags.append(["t", topic])
            }
        }
        
        // A citation the article already tags is left as it is: no second tag for
        // it, and nobody notified who was not before.
        var cited = Set(customTags.filter { $0.count >= 2 && ["e", "a", "q"].contains($0[0]) }.map { $0[1] })
        var notified = Set(customTags.filter { $0.count >= 2 && $0[0] == "p" }.map { $0[1] })
        for reference in references {
            let referenceTags = reference.toTags().filter { $0.count >= 2 }
            guard let citation = referenceTags.first else { continue }
            
            if citation[0] == "p" {
                if notified.insert(citation[1]).inserted {
                    tags.append(citation)
                }
            } else if cited.insert(citation[1]).inserted {
                tags.append(citation)
                for author in referenceTags.dropFirst() where author[0] == "p" {
                    if notified.insert(author[1]).inserted {
                        tags.append(author)
                    }
                }
            }
        }
        
        return tags + customTags
    }
    
    /// The article as an event to sign: hand it to a ``NostrSigner``.
    ///
    /// - Parameter createdAt: When this version was written; relays keep the newest.
    public func template(createdAt: Date = Date()) -> UnsignedEvent {
        UnsignedEvent(kind: kind.rawValue, content: content, tags: toTags(), createdAt: createdAt)
    }
    
    /// Parse from a NostrEvent
    ///
    /// - Returns: nil unless the event is of kind 30023 or 30024. An article without a
    ///   `d` tag is the one with the empty identifier, as NIP-01 has it for
    ///   addressable events.
    public init?(from event: NostrEvent) {
        guard event.kind == EventKind.longFormContent.rawValue ||
              event.kind == EventKind.longFormDraft.rawValue else { return nil }
        
        var remaining = event.tags
        
        /// Takes the first tag of that name out of what remains and returns what it says.
        func take<Value>(_ name: String, as value: (String) -> Value?) -> Value? {
            for (index, tag) in remaining.enumerated() where tag.count >= 2 && tag[0] == name {
                guard let value = value(tag[1]) else { continue }
                remaining.remove(at: index)
                return value
            }
            return nil
        }
        let text: (String) -> String? = { $0.isEmpty ? nil : $0 }
        
        self.identifier = take("d") { $0 } ?? ""
        self.title = take("title", as: text)
        self.summary = take("summary", as: text)
        self.image = take("image", as: text)
        self.publishedAt = take("published_at") { value in
            Int64(value).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        }
        self.content = event.content
        self.isDraft = event.kind == EventKind.longFormDraft.rawValue
        
        let isTopic: ([String]) -> Bool = { $0.count >= 2 && $0[0] == "t" }
        self.hashtags = remaining.filter(isTopic).map { $0[1] }
        self.customTags = remaining.filter { !isTopic($0) }
    }
    
    /// A topic as a `t` tag holds it: without the `#`, in lower case (NIP-24).
    static func topic(_ hashtag: String) -> String {
        String(hashtag.trimmingPrefix("#")).lowercased()
    }
}

// MARK: - Article Metadata

/// Metadata for discovering and displaying articles
public struct ArticleMetadata: Sendable, Equatable {
    public let identifier: String
    public let title: String?
    public let summary: String?
    public let image: String?
    public let publishedAt: Date?
    public let author: String
    public let lastUpdated: Date
    public let hashtags: [String]
    
    /// Whether this is a draft
    public let isDraft: Bool
    
    /// The address the newest version of the article is found under: `<kind>:<author>:<identifier>`
    public var coordinate: String {
        "\((isDraft ? EventKind.longFormDraft : .longFormContent).rawValue):\(author):\(identifier)"
    }
    
    /// Initialize from a NostrEvent
    public init?(from event: NostrEvent) {
        guard let article = LongFormContent(from: event) else { return nil }
        
        self.identifier = article.identifier
        self.title = article.title
        self.summary = article.summary
        self.image = article.image
        self.publishedAt = article.publishedAt
        self.author = event.pubkey
        self.lastUpdated = Date(timeIntervalSince1970: TimeInterval(event.createdAt))
        self.hashtags = article.hashtags
        self.isDraft = article.isDraft
    }
}

// MARK: - CoreNostr Extensions

public extension CoreNostr {
    /// Create a long-form content event
    ///
    /// With a signer instead of a key pair, sign ``LongFormContent/template(createdAt:)``.
    static func createLongFormContent(
        _ article: LongFormContent,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: article.kind.rawValue,
            tags: article.toTags(),
            content: article.content
        )
        
        return try keyPair.signEvent(event)
    }
    
    /// Create a new article
    static func createArticle(
        identifier: String,
        title: String? = nil,
        content: String,
        summary: String? = nil,
        image: String? = nil,
        hashtags: [String] = [],
        isDraft: Bool = false,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let article = LongFormContent(
            identifier: identifier,
            title: title,
            content: content,
            summary: summary,
            image: image,
            publishedAt: isDraft ? nil : Date(),
            hashtags: hashtags,
            isDraft: isDraft
        )
        
        return try createLongFormContent(article, keyPair: keyPair)
    }
    
    /// Publish an article again under its identifier, from its parts.
    ///
    /// The new version has the tags these parameters describe and no others. To keep
    /// what the published article carries beyond them, read it with
    /// ``NostrEvent/parseLongFormContent()``, change that value and pass it to
    /// ``createLongFormContent(_:keyPair:)``.
    static func updateArticle(
        identifier: String,
        title: String? = nil,
        content: String,
        summary: String? = nil,
        image: String? = nil,
        hashtags: [String] = [],
        originalPublishedAt: Date? = nil,
        isDraft: Bool = false,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let article = LongFormContent(
            identifier: identifier,
            title: title,
            content: content,
            summary: summary,
            image: image,
            publishedAt: originalPublishedAt,
            hashtags: hashtags,
            isDraft: isDraft
        )
        
        return try createLongFormContent(article, keyPair: keyPair)
    }
    
    /// Publish a draft (convert draft to published article)
    ///
    /// The article keeps the draft's identifier and every tag; its date of first
    /// publication is now, unless the draft names one.
    static func publishDraft(
        _ draft: LongFormContent,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var article = draft
        article.isDraft = false
        article.publishedAt = draft.publishedAt ?? Date()
        
        return try createLongFormContent(article, keyPair: keyPair)
    }
}

// MARK: - NostrEvent Extensions

public extension NostrEvent {
    /// Check if this is a long-form content event
    var isLongFormContent: Bool {
        kind == EventKind.longFormContent.rawValue
    }
    
    /// Check if this is a long-form draft event
    var isLongFormDraft: Bool {
        kind == EventKind.longFormDraft.rawValue
    }
    
    /// Check if this is any long-form event
    var isLongForm: Bool {
        isLongFormContent || isLongFormDraft
    }
    
    /// Parse long-form content from this event
    func parseLongFormContent() -> LongFormContent? {
        LongFormContent(from: self)
    }
    
    /// Get article metadata
    func getArticleMetadata() -> ArticleMetadata? {
        ArticleMetadata(from: self)
    }
}

// MARK: - Filter Extensions

public extension Filter {
    /// Create a filter for long-form content
    ///
    /// - Parameters:
    ///   - authors: Only articles by these authors
    ///   - identifiers: Only articles with one of these `d` tag values
    ///   - hashtags: Only articles about one of these topics (`t` tags; a leading `#`
    ///     and upper case are taken care of)
    ///   - since: Only versions written at or after this time
    ///   - until: Only versions written at or before this time
    ///   - limit: Maximum number of articles
    ///   - includeDrafts: Whether kind 30024 drafts are asked for as well
    static func longFormContent(
        authors: [String]? = nil,
        identifiers: [String]? = nil,
        hashtags: [String]? = nil,
        since: Date? = nil,
        until: Date? = nil,
        limit: Int? = nil,
        includeDrafts: Bool = false
    ) -> Filter {
        var kinds = [EventKind.longFormContent.rawValue]
        if includeDrafts {
            kinds.append(EventKind.longFormDraft.rawValue)
        }
        
        var conditions: [String: [String]] = [:]
        conditions["d"] = identifiers
        conditions["t"] = hashtags?.map(LongFormContent.topic)
        
        return Filter(
            authors: authors,
            kinds: kinds,
            since: since,
            until: until,
            limit: limit,
            tags: conditions.isEmpty ? nil : conditions
        )
    }
    
    /// Create a filter for a specific article
    static func article(
        identifier: String,
        author: String,
        kind: EventKind = .longFormContent
    ) -> Filter {
        Filter(
            authors: [author],
            kinds: [kind.rawValue],
            tags: ["d": [identifier]]
        )
    }
}

// MARK: - Article Discovery Helpers

public struct ArticleDiscovery: Sendable {
    /// Find all articles by hashtag
    public static func byHashtag(
        _ hashtag: String,
        limit: Int = 20
    ) -> Filter {
        Filter.longFormContent(
            hashtags: [hashtag],
            limit: limit
        )
    }
    
    /// Find all articles by author
    public static func byAuthor(
        _ author: String,
        includeDrafts: Bool = false,
        limit: Int = 20
    ) -> Filter {
        Filter.longFormContent(
            authors: [author],
            limit: limit,
            includeDrafts: includeDrafts
        )
    }
    
    /// Find recent articles
    public static func recent(
        since: Date? = nil,
        limit: Int = 50
    ) -> Filter {
        Filter.longFormContent(
            since: since,
            limit: limit
        )
    }
}
