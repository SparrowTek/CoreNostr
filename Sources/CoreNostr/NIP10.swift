import Foundation

/// NIP-10: Reply Threading
/// https://github.com/nostr-protocol/nips/blob/master/10.md
public extension NostrEvent {
    
    /// Tag reference types for threading
    enum TagReference: Sendable, Equatable {
        case root(eventId: String, relayUrl: String? = nil, marker: String? = nil)
        case reply(eventId: String, relayUrl: String? = nil, marker: String? = nil)
        case mention(eventId: String, relayUrl: String? = nil)
        
        /// The event ID being referenced
        public var eventId: String {
            switch self {
            case .root(let eventId, _, _),
                 .reply(let eventId, _, _),
                 .mention(let eventId, _):
                return eventId
            }
        }
        
        /// The optional relay URL hint
        public var relayUrl: String? {
            switch self {
            case .root(_, let relay, _),
                 .reply(_, let relay, _),
                 .mention(_, let relay):
                return relay
            }
        }
        
        /// Convert to tag array for inclusion in event
        public var tag: [String] {
            switch self {
            case .root(let eventId, let relay, let marker):
                var tag = ["e", eventId]
                if let relay = relay {
                    tag.append(relay)
                }
                if let marker = marker {
                    if relay == nil {
                        tag.append("") // Empty relay placeholder
                    }
                    tag.append(marker)
                }
                return tag
                
            case .reply(let eventId, let relay, let marker):
                var tag = ["e", eventId]
                if let relay = relay {
                    tag.append(relay)
                }
                if let marker = marker {
                    if relay == nil {
                        tag.append("") // Empty relay placeholder
                    }
                    tag.append(marker)
                }
                return tag
                
            case .mention(let eventId, let relay):
                var tag = ["e", eventId]
                if let relay = relay {
                    tag.append(relay)
                } else {
                    tag.append("") // Empty relay placeholder
                }
                tag.append("mention")
                return tag
            }
        }
    }
    
    /// Extract thread references from event tags
    /// Returns structured references following NIP-10 conventions
    func extractThreadReferences() -> [TagReference] {
        var references: [TagReference] = []
        
        // Process e tags. One without an event id refers to nothing, and
        // everything below reads the id without asking again whether it is
        // there, so those are left out here.
        let eTags = tags.filter { $0.count >= 2 && $0[0] == "e" }
        
        // Check for marked tags (preferred format)
        let markedTags = eTags.filter { $0.count >= 4 }
        if !markedTags.isEmpty {
            // Use marked format
            for tag in eTags {
                guard tag.count >= 2 else { continue }
                
                let eventId = tag[1]
                let relay = tag.count > 2 && !tag[2].isEmpty ? tag[2] : nil
                let marker = tag.count > 3 ? tag[3] : nil
                
                switch marker {
                case "root":
                    references.append(.root(eventId: eventId, relayUrl: relay, marker: marker))
                case "reply":
                    references.append(.reply(eventId: eventId, relayUrl: relay, marker: marker))
                case "mention":
                    references.append(.mention(eventId: eventId, relayUrl: relay))
                default:
                    // Unmarked tag in marked format - treat as mention
                    references.append(.mention(eventId: eventId, relayUrl: relay))
                }
            }
        } else {
            // Use positional format (deprecated but still supported)
            if eTags.count == 1 {
                // Single e-tag is the direct parent (reply)
                let tag = eTags[0]
                let eventId = tag[1]
                let relay = tag.count > 2 ? tag[2] : nil
                references.append(.reply(eventId: eventId, relayUrl: relay))
            } else if eTags.count >= 2 {
                // First is root, last is reply, others are mentions
                for (index, tag) in eTags.enumerated() {
                    guard tag.count >= 2 else { continue }
                    
                    let eventId = tag[1]
                    let relay = tag.count > 2 ? tag[2] : nil
                    
                    if index == 0 {
                        references.append(.root(eventId: eventId, relayUrl: relay))
                    } else if index == eTags.count - 1 {
                        references.append(.reply(eventId: eventId, relayUrl: relay))
                    } else {
                        references.append(.mention(eventId: eventId, relayUrl: relay))
                    }
                }
            }
        }
        
        return references
    }
    
    /// Get the root event ID if this is part of a thread
    var rootEventId: String? {
        let refs = extractThreadReferences()
        return refs.first { 
            if case .root = $0 { return true }
            return false
        }?.eventId
    }
    
    /// Get the direct parent event ID if this is a reply
    ///
    /// A reply made straight to the event that starts a thread carries a
    /// single tag, marked `root`, and no tag marked `reply`. The root is
    /// then also the event replied to.
    var replyToEventId: String? {
        let refs = extractThreadReferences()
        let reply = refs.first {
            if case .reply = $0 { return true }
            return false
        }
        let root = refs.first {
            if case .root = $0 { return true }
            return false
        }
        return (reply ?? root)?.eventId
    }
    
    /// Get all mentioned event IDs
    var mentionedEventIds: [String] {
        let refs = extractThreadReferences()
        return refs.compactMap { 
            if case .mention(let eventId, _) = $0 { return eventId }
            return nil
        }
    }
    
    /// Check if this event is a reply
    var isReply: Bool {
        replyToEventId != nil
    }
    
    /// Check if this event is part of a thread
    var isThreaded: Bool {
        rootEventId != nil || isReply
    }
}

/// Extensions for creating threaded events
public extension NostrEvent {
    
    /// The `e` and `p` tags that make a text note a reply to `event`, as
    /// NIP-10 lays them out.
    ///
    /// A reply to the event that starts a thread carries one `e` tag, marked
    /// `root`. A reply further down carries two: the thread's root, and the
    /// event replied to, marked `reply`. Either way the reply notifies the
    /// author it answers and everyone that author's event notified.
    ///
    /// - Parameters:
    ///   - event: The event being replied to
    ///   - rootId: The id of the event that starts the thread, if the caller
    ///     knows it. Otherwise it is taken from `event`: a reply names its
    ///     thread's root, and an event that is not a reply is the root.
    ///   - relayHint: A relay on which `event` can be found
    ///   - author: The public key of whoever is replying, who is not
    ///     notified of their own reply
    /// - Returns: The tags, `e` tags first
    static func replyTags(
        to event: NostrEvent,
        rootId: String? = nil,
        relayHint: String? = nil,
        author: PublicKey
    ) -> [[String]] {
        let relay = relayHint ?? ""
        var tags: [[String]] = []
        
        if let rootId = rootId ?? event.rootEventId ?? event.replyToEventId, rootId != event.id {
            // The thread started elsewhere. Its root is named the way the
            // event replied to names it, hints and all, where it does.
            let inherited = event.tags.first { tag in
                tag.count >= 4 && tag[0] == "e" && tag[1] == rootId && tag[3] == "root"
            }
            tags.append(inherited ?? ["e", rootId, "", "root"])
            tags.append(["e", event.id, relay, "reply", event.pubkey])
        } else {
            // The event replied to starts the thread.
            tags.append(["e", event.id, relay, "root", event.pubkey])
        }
        
        // Everyone in the conversation so far: the author replied to, and
        // whoever that event notified.
        var notified: [PublicKey] = []
        let participants = [event.pubkey] + event.tags.filter { $0.count >= 2 && $0[0] == "p" }.map { $0[1] }
        for pubkey in participants where pubkey != author && !notified.contains(pubkey) {
            notified.append(pubkey)
        }
        tags.append(contentsOf: notified.map { ["p", $0] })
        
        return tags
    }
    
    /// Create a reply to another event
    /// - Parameters:
    ///   - event: The event to reply to
    ///   - root: Optional root event of the thread (if different from direct parent).
    ///     If it is not given, the root is the one `event` names, or `event`
    ///     itself if it is not a reply.
    ///   - content: The reply content
    ///   - mentions: Additional events to mention
    ///   - relayHint: A relay on which `event` can be found
    ///   - keyPair: The key pair to sign with
    /// - Returns: A new signed reply event
    static func createReply(
        to event: NostrEvent,
        root: NostrEvent? = nil,
        content: String,
        mentions: [NostrEvent] = [],
        relayHint: String? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags = replyTags(to: event, rootId: root?.id, relayHint: relayHint, author: keyPair.publicKey)
        
        // With the root event in hand, its tag can say who wrote it.
        if let root, let index = tags.firstIndex(where: { tag in
            tag.count == 4 && tag[0] == "e" && tag[1] == root.id && tag[3] == "root"
        }) {
            tags[index].append(root.pubkey)
        }
        
        // Add mentions
        for mention in mentions {
            tags.append(TagReference.mention(
                eventId: mention.id
            ).tag)
            
            // Also add p tag for mentioned authors
            if mention.pubkey != keyPair.publicKey,
               !tags.contains(where: { $0.count >= 2 && $0[0] == "p" && $0[1] == mention.pubkey }) {
                tags.append(["p", mention.pubkey])
            }
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: EventKind.textNote.rawValue,
            tags: tags,
            content: content
        )
        return try keyPair.signEvent(event)
    }
    
    /// Create a mention of events within content
    /// - Parameters:
    ///   - content: The content that mentions events
    ///   - mentionedEvents: Events being mentioned
    ///   - keyPair: The key pair to sign with
    /// - Returns: A new signed event with mentions
    static func createWithMentions(
        content: String,
        mentionedEvents: [NostrEvent],
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags: [[String]] = []
        
        // Add mention tags for each event
        for event in mentionedEvents {
            tags.append(TagReference.mention(
                eventId: event.id
            ).tag)
            
            // Also add p tag for mentioned authors (excluding self)
            if event.pubkey != keyPair.publicKey && 
               !tags.contains(where: { $0.count >= 2 && $0[0] == "p" && $0[1] == event.pubkey }) {
                tags.append(["p", event.pubkey])
            }
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: EventKind.textNote.rawValue,
            tags: tags,
            content: content
        )
        return try keyPair.signEvent(event)
    }
}

/// Convenience methods for building thread queries
public extension Filter {
    
    /// Create a filter for replies to a specific event
    ///
    /// `includeRoot` never had an effect, and cannot have one: the conditions of a
    /// filter all hold at once, so no single filter asks for an event and for the
    /// events that name it. Ask for the event itself with a second filter,
    /// `Filter(ids: [eventId])`.
    @available(*, deprecated, message: "includeRoot has no effect: use replies(to:since:limit:), and ask for the event itself with a second filter, Filter(ids:).")
    static func replies(to eventId: String, includeRoot: Bool) -> Filter {
        replies(to: eventId)
    }
    
    /// Create a filter for an entire thread
    /// - Parameters:
    ///   - rootEventId: The root event ID of the thread
    /// - Returns: A filter for all events in the thread
    static func thread(rootEventId: String) -> Filter {
        return Filter(
            kinds: [EventKind.textNote.rawValue],
            e: [rootEventId]
        )
    }
    
    /// Create a filter for events mentioning specific events
    /// - Parameters:
    ///   - eventIds: The event IDs being mentioned
    /// - Returns: A filter for mentioning events
    static func mentioning(events eventIds: [String]) -> Filter {
        return Filter(
            kinds: [EventKind.textNote.rawValue],
            e: eventIds
        )
    }
}