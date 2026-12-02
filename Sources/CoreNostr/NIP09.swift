import Foundation

/// NIP-09: Event Deletion
/// https://github.com/nostr-protocol/nips/blob/master/09.md
///
/// A special event with kind 5 that can be published by an event author to request deletion of their previous events.

public extension NostrEvent {
    /// Check if this event is a deletion request
    var isDeletionEvent: Bool {
        kind == EventKind.deletion.rawValue
    }
    
    /// Extract the event IDs that this deletion event is requesting to delete
    var deletedEventIds: [String] {
        guard isDeletionEvent else { return [] }
        
        return tags
            .filter { $0.count >= 2 && $0[0] == "e" }
            .map { $0[1] }
    }
    
    /// Extract the coordinates (`kind:pubkey:identifier`) of the replaceable
    /// events that this deletion event is requesting to delete
    var deletedEventCoordinates: [String] {
        guard isDeletionEvent else { return [] }
        
        return tags
            .filter { $0.count >= 2 && $0[0] == "a" }
            .map { $0[1] }
    }
    
    /// Extract the reason for deletion if provided
    ///
    /// The reason is the event's content (NIP-09). A `reason` tag, which
    /// earlier versions of this library wrote, is read when the content is
    /// empty.
    var deletionReason: String? {
        guard isDeletionEvent else { return nil }
        
        if !content.isEmpty {
            return content
        }
        return tags.first { $0.count >= 2 && $0[0] == "reason" }?[1]
    }
    
    /// Get deletion information for a specific event ID
    func deletionInfo(for eventId: String) -> (isDeleted: Bool, reason: String?) {
        guard isDeletionEvent else { return (false, nil) }
        
        let isDeleted = deletedEventIds.contains(eventId)
        return (isDeleted, isDeleted ? deletionReason : nil)
    }
}

public extension CoreNostr {
    /// Create a deletion event for the specified event IDs
    /// - Parameters:
    ///   - eventIds: Array of event IDs to request deletion for
    ///   - reason: Optional reason for the deletion
    ///   - keyPair: The key pair to sign the deletion event with (must be the author of the events being deleted)
    /// - Returns: A signed deletion event
    /// - Throws: NostrError if the event creation or signing fails
    static func createDeletionEvent(
        eventIds: [String],
        reason: String? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        guard !eventIds.isEmpty else {
            throw NostrError.validationError(field: "eventIds", reason: "At least one event ID must be provided for deletion")
        }
        
        var tags: [[String]] = []
        
        // Add e tags for each event to delete
        for eventId in eventIds {
            tags.append(["e", eventId])
        }
        
        // Add reason tag if provided
        if let reason = reason {
            tags.append(["reason", reason])
        }
        
        // Create the deletion event. The reason is its content (NIP-09);
        // the tag above is this library's own and is kept for those who
        // read it.
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: EventKind.deletion.rawValue,
            tags: tags,
            content: reason ?? ""
        )
        
        return try keyPair.signEvent(event)
    }
    
    /// Create a deletion event for a single event
    /// - Parameters:
    ///   - eventId: The event ID to request deletion for
    ///   - reason: Optional reason for the deletion
    ///   - keyPair: The key pair to sign the deletion event with
    /// - Returns: A signed deletion event
    /// - Throws: NostrError if the event creation or signing fails
    static func createDeletionEvent(
        for eventId: String,
        reason: String? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        try createDeletionEvent(
            eventIds: [eventId],
            reason: reason,
            keyPair: keyPair
        )
    }
}

/// Filter extensions for deletion events
public extension Filter {
    /// Create a filter for deletion events
    /// - Parameters:
    ///   - authors: Optional array of authors to filter by
    ///   - deletedEventIds: Optional array of event IDs that are being deleted
    /// - Returns: A filter for deletion events
    static func deletionEvents(
        authors: [PublicKey]? = nil,
        deletedEventIds: [EventID]? = nil
    ) -> Filter {
        return Filter(
            authors: authors,
            kinds: [EventKind.deletion.rawValue],
            e: deletedEventIds
        )
    }
    
    /// Create a filter for deletion events that delete specific events
    /// - Parameter eventIds: The event IDs to find deletion events for
    /// - Returns: A filter for deletion events
    static func deletionsOf(eventIds: [EventID]) -> Filter {
        return Filter(
            kinds: [EventKind.deletion.rawValue],
            e: eventIds
        )
    }
}

/// Helper to track deletion status
///
/// A deletion request counts for the events of whoever made it and for no
/// one else's: anyone can publish a kind 5 event naming any event id. Ask
/// ``isDeleted(_:)-(NostrEvent)`` with the event in hand, so that its author
/// can be compared; the variant that takes only an id cannot know who wrote
/// the event and says only that someone has asked for it to be deleted.
///
/// The tracker does not verify signatures. Give it deletion events that have
/// been verified.
public struct DeletionTracker: Sendable {
    /// The requests naming each event id, in the order they were processed.
    private var deletions: [EventID: [DeletionInfo]] = [:]
    
    /// The requests naming each coordinate (`kind:pubkey:identifier`).
    private var coordinateDeletions: [String: [DeletionInfo]] = [:]
    
    public struct DeletionInfo: Sendable {
        public let deletionEventId: EventID
        public let deletionTimestamp: Date
        public let reason: String?
        public let authorPubkey: PublicKey
    }
    
    public init() {}
    
    /// Process a deletion event and track its deletions
    public mutating func processDeletionEvent(_ event: NostrEvent) {
        guard event.isDeletionEvent else { return }
        
        let info = DeletionInfo(
            deletionEventId: event.id,
            deletionTimestamp: Date(timeIntervalSince1970: TimeInterval(event.createdAt)),
            reason: event.deletionReason,
            authorPubkey: event.pubkey
        )
        
        // Every request is kept. Were a later one to take the place of an
        // earlier one, a stranger's request for an event would hide the
        // author's own.
        for eventId in event.deletedEventIds where deletions[eventId]?.contains(where: { $0.deletionEventId == event.id }) != true {
            deletions[eventId, default: []].append(info)
        }
        for coordinate in event.deletedEventCoordinates where coordinateDeletions[coordinate]?.contains(where: { $0.deletionEventId == event.id }) != true {
            coordinateDeletions[coordinate, default: []].append(info)
        }
    }
    
    /// Check if anyone has requested that the event with an id be deleted
    ///
    /// This cannot tell whether the request came from the event's author,
    /// which is what makes a request count. With the event in hand, use
    /// ``isDeleted(_:)-(NostrEvent)``.
    public func isDeleted(_ eventId: EventID) -> Bool {
        deletions[eventId]?.isEmpty == false
    }
    
    /// Check if an event has been deleted by its author
    public func isDeleted(_ event: NostrEvent) -> Bool {
        deletionInfo(for: event) != nil
    }
    
    /// Get deletion info for an event
    ///
    /// The first request that named the id, whoever made it; see
    /// ``deletionInfo(for:)-(NostrEvent)``.
    public func deletionInfo(for eventId: EventID) -> DeletionInfo? {
        deletions[eventId]?.first
    }
    
    /// Get the deletion request that the author of `event` made for it, if
    /// there is one: by the event's id, or, for a replaceable event, by its
    /// coordinate, which covers the versions that existed when the request
    /// was made.
    public func deletionInfo(for event: NostrEvent) -> DeletionInfo? {
        // A deletion request cannot be deleted (NIP-09).
        guard !event.isDeletionEvent else { return nil }
        
        if let byId = deletions[event.id]?.first(where: { $0.authorPubkey == event.pubkey }) {
            return byId
        }
        
        let identifier = event.tags.first { $0.count >= 2 && $0[0] == "d" }?[1] ?? ""
        return coordinateDeletions["\(event.kind):\(event.pubkey):\(identifier)"]?.first { info in
            info.authorPubkey == event.pubkey
                && TimeInterval(event.createdAt) <= info.deletionTimestamp.timeIntervalSince1970
        }
    }
    
    /// Remove deletion tracking for an event
    public mutating func untrack(_ eventId: EventID) {
        deletions.removeValue(forKey: eventId)
    }
    
    /// Clear all deletion tracking
    public mutating func clear() {
        deletions.removeAll()
        coordinateDeletions.removeAll()
    }
}
