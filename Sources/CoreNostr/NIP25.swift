//
//  NIP25.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// NIP-25: Reactions
/// https://github.com/nostr-protocol/nips/blob/master/25.md
///
/// Defines reactions as a way of reacting to other events.

/// Represents the content of a reaction event
public enum ReactionContent: Sendable, Equatable {
    /// A positive reaction (like/upvote)
    case plus
    
    /// A negative reaction (dislike/downvote)
    case minus
    
    /// An emoji reaction
    case emoji(String)
    
    /// A custom emoji reaction with shortcode
    case customEmoji(shortcode: String)
    
    /// Initialize from the content string of a reaction event
    public init(from content: String) {
        switch content {
        case "+", "":
            // NIP-25: "+" or an empty string is a like.
            self = .plus
        case "-":
            self = .minus
        case let emoji where emoji.hasPrefix(":") && emoji.hasSuffix(":"):
            let shortcode = String(emoji.dropFirst().dropLast())
            self = .customEmoji(shortcode: shortcode)
        default:
            self = .emoji(content)
        }
    }
    
    /// The content string representation
    public var content: String {
        switch self {
        case .plus:
            return "+"
        case .minus:
            return "-"
        case .emoji(let emoji):
            return emoji
        case .customEmoji(let shortcode):
            return ":\(shortcode):"
        }
    }
    
    /// Whether this reaction should be interpreted as a like
    public var isLike: Bool {
        self == .plus
    }
    
    /// Whether this reaction should be interpreted as a dislike
    public var isDislike: Bool {
        self == .minus
    }
}

/// Represents a reaction to a Nostr event
public struct NostrReaction: Sendable {
    /// The event being reacted to
    public let eventId: String
    
    /// The pubkey of the event author being reacted to, where the reaction names one.
    ///
    /// NIP-25 has a reaction carry it (SHOULD), not every reaction does.
    public let eventPubkey: String?
    
    /// The address (`kind:pubkey:d-tag`) of the event being reacted to, where it is an
    /// addressable event and the reaction says so.
    public let eventCoordinate: String?
    
    /// The kind of the event being reacted to (optional)
    public let eventKind: EventKind?
    
    /// The reaction content
    public let reaction: ReactionContent
    
    /// Custom emoji information if this is a custom emoji reaction
    public let customEmojiURL: URL?
    
    /// Relay hint for the event being reacted to
    public let relayHint: String?
    
    /// Initialize a reaction to an event
    public init(
        eventId: String,
        eventPubkey: String?,
        eventCoordinate: String? = nil,
        eventKind: EventKind? = nil,
        reaction: ReactionContent,
        customEmojiURL: URL? = nil,
        relayHint: String? = nil
    ) {
        self.eventId = eventId
        self.eventPubkey = eventPubkey
        self.eventCoordinate = eventCoordinate
        self.eventKind = eventKind
        self.reaction = reaction
        self.customEmojiURL = customEmojiURL
        self.relayHint = relayHint
    }
}

/// Represents a reaction to a website (kind 17, with the `k` and `i` tags of NIP-73)
public struct NostrWebsiteReaction: Sendable {
    /// The normalized URL being reacted to
    public let url: URL
    
    /// The reaction content
    public let reaction: ReactionContent
    
    /// Custom emoji information if this is a custom emoji reaction
    public let customEmojiURL: URL?
    
    /// Initialize a reaction to a website
    public init(
        url: URL,
        reaction: ReactionContent,
        customEmojiURL: URL? = nil
    ) {
        self.url = url
        self.reaction = reaction
        self.customEmojiURL = customEmojiURL
    }
}

// MARK: - CoreNostr Extensions for Reactions

public extension CoreNostr {
    /// Create a reaction event to another event
    ///
    /// The tags are the ones NIP-25 describes: an `e` tag with the relay and the author
    /// as hints, a `p` tag with the relay as a hint, an `a` tag where the event is
    /// addressable, and a `k` tag.
    ///
    /// - Parameters:
    ///   - eventId: The id of the event reacted to
    ///   - eventPubkey: Its author
    ///   - eventCoordinate: Its address (`kind:pubkey:d-tag`), if it is an addressable event
    ///   - eventKind: Its kind
    ///   - reaction: The reaction
    ///   - customEmojiURL: The picture of a custom emoji reaction
    ///   - relayHint: A relay the event can be found on
    ///   - keyPair: Who reacts
    static func createReaction(
        to eventId: String,
        eventPubkey: String,
        eventCoordinate: String? = nil,
        eventKind: EventKind? = nil,
        reaction: ReactionContent,
        customEmojiURL: URL? = nil,
        relayHint: String? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags: [[String]] = [["e", eventId, relayHint ?? "", eventPubkey]]

        if let eventCoordinate {
            tags.append(["a", eventCoordinate, relayHint ?? "", eventPubkey])
        }
        
        // Add pubkey tag
        tags.append(relayHint.map { ["p", eventPubkey, $0] } ?? ["p", eventPubkey])
        
        // Add kind tag if provided
        if let eventKind = eventKind {
            tags.append(["k", String(eventKind.rawValue)])
        }
        
        // Add emoji tag for custom emoji
        if case .customEmoji(let shortcode) = reaction,
           let customEmojiURL = customEmojiURL {
            tags.append(["emoji", shortcode, customEmojiURL.absoluteString])
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: tags,
            content: reaction.content
        )
        return try keyPair.signEvent(event)
    }
    
    /// Create a reaction event to a website
    ///
    /// The page is named the way NIP-73 names external content: a `k` tag saying `web` and
    /// an `i` tag with the address, normalized and without its fragment.
    static func createWebsiteReaction(
        to url: URL,
        reaction: ReactionContent,
        customEmojiURL: URL? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        // A page is something a browser can be sent to; anything else is no `web` content.
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else {
            throw NostrError.invalidURI(uri: url.absoluteString, reason: "A website reaction needs an http or https address")
        }
        var tags: [[String]] = [["k", "web"], ["i", normalizeURL(url)]]
        
        // Add emoji tag for custom emoji
        if case .customEmoji(let shortcode) = reaction,
           let customEmojiURL = customEmojiURL {
            tags.append(["emoji", shortcode, customEmojiURL.absoluteString])
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.websiteReaction.rawValue,
            tags: tags,
            content: reaction.content
        )
        return try keyPair.signEvent(event)
    }
}

// MARK: - NostrEvent Extensions for Parsing

public extension NostrEvent {
    /// Parse a reaction from this event
    func parseReaction() -> NostrReaction? {
        guard kind == EventKind.reaction.rawValue else { return nil }
        
        // NIP-25: the event reacted to is the last `e` tag and its author the
        // last `p` tag — earlier ones are there for the thread's sake. The `e` tag
        // has to be there; the `p` tag should be, and where it is not, the author
        // may still be named as the hint in the `e` tag.
        guard let eTag = tags.last(where: { $0.count >= 2 && $0[0] == "e" }) else {
            return nil
        }
        
        let eventId = eTag[1]
        let relayHint = eTag.count > 2 && !eTag[2].isEmpty ? eTag[2] : nil
        let hintedAuthor = eTag.count > 3 && Validation.isValidPublicKey(eTag[3]) ? eTag[3] : nil
        let eventPubkey = tags.last(where: { $0.count >= 2 && $0[0] == "p" })?[1] ?? hintedAuthor
        let eventCoordinate = tags.last(where: { $0.count >= 2 && $0[0] == "a" })?[1]
        
        // Parse optional kind tag
        let kTag = tags.first { $0.count >= 2 && $0[0] == "k" }
        let eventKind = kTag.flatMap { Int($0[1]) }.flatMap { EventKind(rawValue: $0) }
        
        // Parse reaction content
        let reaction = ReactionContent(from: content)
        
        // Parse custom emoji URL if applicable
        var customEmojiURL: URL?
        if case .customEmoji(let shortcode) = reaction {
            let emojiTag = tags.first { $0.count >= 3 && $0[0] == "emoji" && $0[1] == shortcode }
            customEmojiURL = emojiTag.flatMap { URL(string: $0[2]) }
        }
        
        return NostrReaction(
            eventId: eventId,
            eventPubkey: eventPubkey,
            eventCoordinate: eventCoordinate,
            eventKind: eventKind,
            reaction: reaction,
            customEmojiURL: customEmojiURL,
            relayHint: relayHint
        )
    }
    
    /// Parse a website reaction from this event
    func parseWebsiteReaction() -> NostrWebsiteReaction? {
        guard kind == EventKind.websiteReaction.rawValue else { return nil }
        
        // The page is in an `i` tag (NIP-73). Events this library wrote before it
        // followed NIP-73 carry it in an `r` tag; those are still read.
        func page(inTagsNamed name: String) -> URL? {
            tags.lazy
                .filter { $0.count >= 2 && $0[0] == name }
                .compactMap { URL(string: $0[1]) }
                .first { ["http", "https"].contains($0.scheme?.lowercased()) }
        }
        guard let url = page(inTagsNamed: "i") ?? page(inTagsNamed: "r") else {
            return nil
        }
        
        // Parse reaction content
        let reaction = ReactionContent(from: content)
        
        // Parse custom emoji URL if applicable
        var customEmojiURL: URL?
        if case .customEmoji(let shortcode) = reaction {
            let emojiTag = tags.first { $0.count >= 3 && $0[0] == "emoji" && $0[1] == shortcode }
            customEmojiURL = emojiTag.flatMap { URL(string: $0[2]) }
        }
        
        return NostrWebsiteReaction(
            url: url,
            reaction: reaction,
            customEmojiURL: customEmojiURL
        )
    }
}

// MARK: - URL Normalization

private func normalizeURL(_ url: URL) -> String {
    // Start with URL components for proper parsing
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return url.absoluteString
    }
    
    // Lowercase scheme and host
    components.scheme = components.scheme?.lowercased()
    components.host = components.host?.lowercased()
    
    // Remove fragment
    components.fragment = nil
    
    // Get the normalized URL
    guard let normalizedURL = components.url else {
        return url.absoluteString
    }
    
    var normalized = normalizedURL.absoluteString
    
    // Remove trailing slash from path (but not if it's just the root "/")
    let root = "\(components.scheme ?? "")://\(components.host ?? "")/"
    if normalized.hasSuffix("/") && normalized != root {
        normalized = String(normalized.dropLast())
    }
    
    return normalized
}