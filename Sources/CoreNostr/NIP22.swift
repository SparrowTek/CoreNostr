//
//  NIP22.swift
//  CoreNostr
//
//  NIP-22: Comment
//  https://github.com/nostr-protocol/nips/blob/master/22.md
//

import Foundation

/// NIP-22: comments (kind 1111) — replies to anything that is not a kind 1 note.
///
/// A comment names the thing the whole conversation is about (the **root**) with upper-case
/// tags and the thing it answers directly (the **parent**) with lower-case tags. For a
/// top-level comment the two are the same.
///
/// Kind 1 notes are never answered with a comment; NIP-10 covers those.
public enum NIP22 {

    /// Something a comment can point at: a Nostr event, or an external thing named by a
    /// NIP-73 identifier (a URL, a podcast episode, …).
    public enum Target: Sendable, Equatable {
        /// A Nostr event.
        /// - Parameters:
        ///   - id: The event's id
        ///   - kind: The event's kind
        ///   - author: The event's author
        ///   - coordinate: `kind:pubkey:d`, when the event is replaceable or addressable
        ///   - relayHint: A relay the event can be fetched from
        case event(id: EventID, kind: Int, author: PublicKey, coordinate: String?, relayHint: String?)

        /// An external identity (NIP-73): `value` goes into the `I`/`i` tag, `kind` into `K`/`k`.
        case external(value: String, kind: String, hint: String?)

        /// The target that `event` is.
        public init(_ event: NostrEvent, relayHint: String? = nil) {
            self = .event(
                id: event.id,
                kind: event.kind,
                author: event.pubkey,
                coordinate: event.coordinate,
                relayHint: relayHint
            )
        }
    }

    /// What a comment's tags say about its root or its parent.
    public struct Reference: Sendable, Equatable {
        /// The event id, from an `E`/`e` tag.
        public let eventID: EventID?
        /// The address, from an `A`/`a` tag.
        public let coordinate: String?
        /// The external identity, from an `I`/`i` tag.
        public let external: String?
        /// The kind, from the `K`/`k` tag: a number for events, a NIP-73 type otherwise.
        public let kind: String?
        /// The author, from the `P`/`p` tag (or the fourth entry of the `E`/`e` tag).
        public let author: PublicKey?
        /// A relay hint, when a tag carried one.
        public let relayHint: String?
    }

    // MARK: - Writing

    /// A comment, as a template for a ``NostrSigner``.
    ///
    /// - Parameters:
    ///   - content: The comment's plain text
    ///   - root: What the conversation is about
    ///   - parent: What this comment answers; leave nil for a top-level comment
    ///   - createdAt: When the comment was written
    /// - Returns: The unsigned kind 1111 event
    public static func commentTemplate(
        content: String,
        root: Target,
        parent: Target? = nil,
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        UnsignedEvent(
            kind: EventKind.comment,
            content: content,
            tags: tags(for: root, uppercase: true) + tags(for: parent ?? root, uppercase: false),
            createdAt: createdAt
        )
    }

    /// A reply to a comment, in the conversation that comment belongs to.
    ///
    /// - Parameters:
    ///   - content: The reply's plain text
    ///   - comment: The kind 1111 event being answered
    ///   - relayHint: A relay `comment` can be fetched from
    ///   - createdAt: When the reply was written
    /// - Returns: The unsigned reply, or nil if `comment` is not a comment with a root
    public static func replyTemplate(
        content: String,
        to comment: NostrEvent,
        relayHint: String? = nil,
        createdAt: Date = Date()
    ) -> UnsignedEvent? {
        guard comment.kind == EventKind.comment else { return nil }
        let rootTags = comment.tags.filter { tag in
            tag.count >= 2 && ["E", "A", "I", "K", "P"].contains(tag[0])
        }
        guard rootTags.contains(where: { ["E", "A", "I"].contains($0[0]) }) else { return nil }

        return UnsignedEvent(
            kind: EventKind.comment,
            content: content,
            tags: rootTags + tags(for: Target(comment, relayHint: relayHint), uppercase: false),
            createdAt: createdAt
        )
    }

    private static func tags(for target: Target, uppercase: Bool) -> [[String]] {
        func name(_ lowercase: String) -> String { uppercase ? lowercase.uppercased() : lowercase }

        switch target {
        case .event(let id, let kind, let author, let coordinate, let relayHint):
            var tags: [[String]] = []
            if let coordinate {
                tags.append(relayHint.map { [name("a"), coordinate, $0] } ?? [name("a"), coordinate])
            }
            tags.append([name("e"), id, relayHint ?? "", author])
            tags.append([name("k"), String(kind)])
            tags.append(relayHint.map { [name("p"), author, $0] } ?? [name("p"), author])
            return tags
        case .external(let value, let kind, let hint):
            return [
                hint.map { [name("i"), value, $0] } ?? [name("i"), value],
                [name("k"), kind]
            ]
        }
    }

    // MARK: - Reading

    fileprivate static func reference(in tags: [[String]], uppercase: Bool) -> Reference? {
        func first(_ lowercase: String) -> [String]? {
            let name = uppercase ? lowercase.uppercased() : lowercase
            return tags.first { $0.count >= 2 && $0[0] == name }
        }

        let event = first("e"), address = first("a"), external = first("i")
        guard event != nil || address != nil || external != nil else { return nil }

        func hint(_ tag: [String]?) -> String? {
            guard let tag, tag.count >= 3, !tag[2].isEmpty else { return nil }
            return tag[2]
        }
        let authorInEventTag = event.flatMap { $0.count >= 4 && !$0[3].isEmpty ? $0[3] : nil }

        return Reference(
            eventID: event?[1],
            coordinate: address?[1],
            external: external?[1],
            kind: first("k")?[1],
            author: first("p")?[1] ?? authorInEventTag,
            relayHint: hint(event) ?? hint(address) ?? hint(external)
        )
    }
}

extension NostrEvent {
    /// Whether this is a NIP-22 comment (kind 1111).
    public var isComment: Bool {
        kind == EventKind.comment
    }

    /// What the conversation a comment belongs to is about; nil if this is not a comment.
    public var commentRoot: NIP22.Reference? {
        guard isComment else { return nil }
        return NIP22.reference(in: tags, uppercase: true)
    }

    /// What a comment answers directly; nil if this is not a comment.
    public var commentParent: NIP22.Reference? {
        guard isComment else { return nil }
        return NIP22.reference(in: tags, uppercase: false)
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// NIP-22: comment on an event that is not a kind 1 note, or on an external identity
    public static let comment = 1111
}
