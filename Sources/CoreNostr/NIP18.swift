//
//  NIP18.swift
//  CoreNostr
//
//  NIP-18: Reposts
//  https://github.com/nostr-protocol/nips/blob/master/18.md
//

import Foundation

/// NIP-18: reposts (kind 6), generic reposts (kind 16) and quotes (`q` tags).
public enum NIP18 {

    // MARK: - Writing

    /// A repost of `event`, as a template for a ``NostrSigner``.
    ///
    /// A text note is reposted with kind 6. Anything else is reposted with kind 16, which
    /// names the kind in a `k` tag and — for replaceable and addressable events — the
    /// address in an `a` tag. The reposted event travels along as JSON in the content, so
    /// that readers need not fetch it; a protected event (NIP-70) is never copied.
    ///
    /// - Parameters:
    ///   - event: The event to repost
    ///   - relayHint: A relay the event can be fetched from
    ///   - createdAt: When the repost was made
    /// - Returns: The unsigned repost
    public static func repostTemplate(
        of event: NostrEvent,
        relayHint: String? = nil,
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        let isTextNote = event.kind == EventKind.textNote.rawValue

        // NIP-18: the `e` tag MUST carry a relay URL as its third entry.
        var tags: [[String]] = [
            ["e", event.id, relayHint ?? ""],
            ["p", event.pubkey]
        ]
        if !isTextNote {
            tags.append(["k", String(event.kind)])
            if let coordinate = event.coordinate {
                tags.append(relayHint.map { ["a", coordinate, $0] } ?? ["a", coordinate])
            }
        }

        return UnsignedEvent(
            kind: isTextNote ? EventKind.repost : EventKind.genericRepost,
            content: event.isProtected ? "" : (event.jsonString ?? ""),
            tags: tags,
            createdAt: createdAt
        )
    }

    /// The `q` tag that marks a note as quoting `event`.
    ///
    /// An event is quoted by its id: `["q", <id>, <relay>, <pubkey>]`. An addressable event
    /// — an article, say — is quoted by its address, which names its author itself and
    /// stays good when the event is edited: `["q", <kind:pubkey:d>, <relay>]`, the relay
    /// left out when none is known.
    ///
    /// The tag keeps a quote out of the quoted note's replies and lets relays find and count
    /// quotes.
    public static func quoteTag(for event: NostrEvent, relayHint: String? = nil) -> [String] {
        if event.isAddressable, let coordinate = event.coordinate {
            return relayHint.map { ["q", coordinate, $0] } ?? ["q", coordinate]
        }
        return ["q", event.id, relayHint ?? "", event.pubkey]
    }

    /// The reference a quoting note must carry in its content: `nostr:nevent1…`, or
    /// `nostr:naddr1…` for an addressable event, which is quoted by its address.
    ///
    /// - Parameters:
    ///   - event: The quoted event
    ///   - relayHints: Relays the event can be fetched from
    /// - Returns: The reference, or nil if the event's id or author is not valid hex
    public static func quoteReference(for event: NostrEvent, relayHints: [String] = []) -> String? {
        let relays = relayHints.isEmpty ? nil : relayHints

        if event.isAddressable {
            guard let naddr = try? NAddr(
                identifier: event.identifier ?? "",
                pubkey: event.pubkey,
                kind: event.kind,
                relays: relays
            ), let encoded = try? Bech32Entity.naddr(naddr).encoded else { return nil }
            return "nostr:" + encoded
        }

        guard let nevent = try? NEvent(
            eventId: event.id,
            relays: relays,
            author: event.pubkey,
            kind: event.kind
        ), let encoded = try? Bech32Entity.nevent(nevent).encoded else { return nil }
        return "nostr:" + encoded
    }
}

// MARK: - Reading

extension NostrEvent {
    /// Whether this is a repost (kind 6) or a generic repost (kind 16).
    public var isRepost: Bool {
        kind == EventKind.repost || kind == EventKind.genericRepost
    }

    /// The id of the event a repost reposts: its last `e` tag.
    public var repostedEventID: EventID? {
        guard isRepost else { return nil }
        return tags.last { $0.count >= 2 && $0[0] == "e" }?[1]
    }

    /// A relay the reposted event can be fetched from, when the repost names one.
    public var repostedEventRelayHint: String? {
        guard isRepost,
              let tag = tags.last(where: { $0.count >= 2 && $0[0] == "e" }),
              tag.count >= 3, !tag[2].isEmpty else { return nil }
        return tag[2]
    }

    /// The event a repost carries in its content — only if it is what the repost says it is.
    ///
    /// The content of a repost is written by the reposter, not by the author of the event
    /// inside it. It is returned only when it parses, its id and signature verify, and its
    /// id is the one the repost's `e` tag names; otherwise this is nil and the event has to
    /// be fetched by ``repostedEventID``.
    public var repostedEvent: NostrEvent? {
        guard isRepost, !content.isEmpty,
              let embedded = try? JSONDecoder().decode(NostrEvent.self, from: Data(content.utf8)),
              (try? KeyPair.verifyEvent(embedded)) == true else { return nil }
        if let named = repostedEventID, named != embedded.id { return nil }
        if kind == EventKind.repost, embedded.kind != EventKind.textNote.rawValue { return nil }
        return embedded
    }

    /// The ids of the events this event quotes: its `q` tags, and — for events written
    /// before `q` tags existed — the `nostr:note1…` / `nostr:nevent1…` references in its
    /// content. In order of appearance, without duplicates.
    public var quotedEventIDs: [EventID] {
        var seen = Set<EventID>()
        var ids: [EventID] = []

        for tag in tags where tag.count >= 2 && tag[0] == "q" && Self.looksLikeEventID(tag[1]) {
            if seen.insert(tag[1]).inserted { ids.append(tag[1]) }
        }
        for reference in NostrTextProcessor.extractEventReferences(from: content) {
            if seen.insert(reference.id).inserted { ids.append(reference.id) }
        }
        return ids
    }

    /// The addresses (`kind:pubkey:d`) of the addressable events this event quotes with `q` tags.
    public var quotedCoordinates: [String] {
        tags.compactMap { tag in
            guard tag.count >= 2, tag[0] == "q", !Self.looksLikeEventID(tag[1]), tag[1].contains(":") else { return nil }
            return tag[1]
        }
    }

    private static func looksLikeEventID(_ value: String) -> Bool {
        value.isHex(length: 64)
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// NIP-18: repost of a text note
    public static let repost = 6

    /// NIP-18: repost of an event of any other kind
    public static let genericRepost = 16
}
