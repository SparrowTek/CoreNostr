//
//  NIP17.swift
//  CoreNostr
//
//  NIP-17: Private Direct Messages
//  https://github.com/nostr-protocol/nips/blob/master/17.md
//

import Foundation

/// NIP-17 Private Direct Messages implementation
public enum NIP17 {
    
    /// Errors that can occur during DM operations
    public enum DMError: LocalizedError {
        case invalidMessage
        case invalidRecipients
        case encryptionFailed
        case decryptionFailed
        case invalidSender
        
        public var errorDescription: String? {
            switch self {
            case .invalidMessage:
                return "Invalid message content"
            case .invalidRecipients:
                return "Invalid or empty recipients list"
            case .encryptionFailed:
                return "Failed to encrypt message"
            case .decryptionFailed:
                return "Failed to decrypt message"
            case .invalidSender:
                return "Sender verification failed"
            }
        }
    }
    
    /// Create a direct message event
    /// - Parameters:
    ///   - content: The message content
    ///   - senderKeyPair: The sender's key pair
    ///   - recipientPublicKeys: Array of recipient public keys
    ///   - replyTo: Optional event ID this is replying to
    ///   - subject: Optional conversation subject/title
    ///   - relayUrls: Optional relay URLs for recipients
    /// - Returns: Array of gift-wrapped events (one per recipient + one for sender)
    public static func createDirectMessage(
        content: String,
        senderKeyPair: KeyPair,
        recipientPublicKeys: [String],
        replyTo: String? = nil,
        subject: String? = nil,
        relayUrls: [String: String] = [:]
    ) throws -> [NostrEvent] {
        guard !recipientPublicKeys.isEmpty else {
            throw DMError.invalidRecipients
        }
        
        guard !content.isEmpty else {
            throw DMError.invalidMessage
        }
        
        // Create tags for the DM event
        var tags: [[String]] = []
        
        // Add p tags for recipients
        for recipientPubkey in recipientPublicKeys {
            if let relayUrl = relayUrls[recipientPubkey] {
                tags.append(["p", recipientPubkey, relayUrl])
            } else {
                tags.append(["p", recipientPubkey])
            }
        }
        
        // Add reply tag if applicable
        if let replyTo = replyTo {
            tags.append(["e", replyTo])
        }
        
        // Add subject tag if provided
        if let subject = subject {
            tags.append(["subject", subject])
        }
        
        // Create the rumor event (unsigned kind 14)
        let dmEvent = NostrEvent(
            unvalidatedId: "", // Will be calculated when needed
            pubkey: senderKeyPair.publicKey,
            createdAt: Date().unixSeconds,
            kind: EventKind.directMessage,
            tags: tags,
            content: content,
            sig: "" // Rumor - not signed
        )
        
        var giftWraps: [NostrEvent] = []
        
        // Create gift wrap for each recipient
        for recipientPubkey in recipientPublicKeys {
            let seal = try NIP59.createSeal(
                rumor: dmEvent,
                senderKeyPair: senderKeyPair,
                recipientPublicKey: recipientPubkey
            )
            
            let giftWrap = try NIP59.createGiftWrap(
                seal: seal,
                recipientPublicKey: recipientPubkey,
                relayUrl: relayUrls[recipientPubkey]
            )
            
            giftWraps.append(giftWrap)
        }
        
        // Create gift wrap for sender (for their own records)
        let senderSeal = try NIP59.createSeal(
            rumor: dmEvent,
            senderKeyPair: senderKeyPair,
            recipientPublicKey: senderKeyPair.publicKey
        )
        
        let senderGiftWrap = try NIP59.createGiftWrap(
            seal: senderSeal,
            recipientPublicKey: senderKeyPair.publicKey
        )
        
        giftWraps.append(senderGiftWrap)
        
        return giftWraps
    }
    
    /// Create a file message event
    /// - Parameters:
    ///   - fileUrl: URL of the encrypted file
    ///   - fileType: MIME type of the file before encryption
    ///   - encryptionKey: Key used to encrypt the file
    ///   - encryptionNonce: Nonce used to encrypt the file
    ///   - fileHash: SHA-256 hash of the encrypted file
    ///   - senderKeyPair: The sender's key pair
    ///   - recipientPublicKeys: Array of recipient public keys
    ///   - replyTo: The id of the message this one answers
    ///   - subject: The conversation's title
    ///   - additionalMetadata: Optional additional metadata (size, dim, blurhash, etc.)
    ///   - relayUrls: For each recipient that has one, the relay to name in
    ///     that recipient's `p` tag, by public key
    /// - Returns: Array of gift-wrapped events
    public static func createFileMessage(
        fileUrl: String,
        fileType: String,
        encryptionKey: String,
        encryptionNonce: String,
        fileHash: String,
        senderKeyPair: KeyPair,
        recipientPublicKeys: [String],
        replyTo: String? = nil,
        subject: String? = nil,
        additionalMetadata: [String: String] = [:],
        relayUrls: [String: String] = [:]
    ) throws -> [NostrEvent] {
        guard !recipientPublicKeys.isEmpty else {
            throw DMError.invalidRecipients
        }
        
        // Create tags for the file event
        var tags: [[String]] = []
        
        // Add p tags for recipients
        for recipientPubkey in recipientPublicKeys {
            if let relayUrl = relayUrls[recipientPubkey] {
                tags.append(["p", recipientPubkey, relayUrl])
            } else {
                tags.append(["p", recipientPubkey])
            }
        }
        
        // Add reply tag if applicable
        if let replyTo = replyTo {
            tags.append(["e", replyTo, "", "reply"])
        }
        
        // Add subject tag if provided
        if let subject = subject {
            tags.append(["subject", subject])
        }
        
        // Add file metadata tags
        tags.append(["file-type", fileType])
        tags.append(["encryption-algorithm", "aes-gcm"])
        tags.append(["decryption-key", encryptionKey])
        tags.append(["decryption-nonce", encryptionNonce])
        tags.append(["x", fileHash])
        
        // Add additional metadata
        for (key, value) in additionalMetadata {
            switch key {
            case "ox", "size", "dim", "blurhash", "thumb", "fallback":
                tags.append([key, value])
            default:
                continue // Ignore unknown metadata
            }
        }
        
        // Create the rumor event (unsigned kind 15)
        let fileEvent = NostrEvent(
            unvalidatedId: "",
            pubkey: senderKeyPair.publicKey,
            createdAt: Date().unixSeconds,
            kind: EventKind.fileMessage,
            tags: tags,
            content: fileUrl,
            sig: ""
        )
        
        var giftWraps: [NostrEvent] = []
        
        // Create gift wrap for each recipient
        for recipientPubkey in recipientPublicKeys {
            let seal = try NIP59.createSeal(
                rumor: fileEvent,
                senderKeyPair: senderKeyPair,
                recipientPublicKey: recipientPubkey
            )
            
            let giftWrap = try NIP59.createGiftWrap(
                seal: seal,
                recipientPublicKey: recipientPubkey,
                relayUrl: relayUrls[recipientPubkey]
            )
            
            giftWraps.append(giftWrap)
        }
        
        // Create gift wrap for sender
        let senderSeal = try NIP59.createSeal(
            rumor: fileEvent,
            senderKeyPair: senderKeyPair,
            recipientPublicKey: senderKeyPair.publicKey
        )
        
        let senderGiftWrap = try NIP59.createGiftWrap(
            seal: senderSeal,
            recipientPublicKey: senderKeyPair.publicKey
        )
        
        giftWraps.append(senderGiftWrap)
        
        return giftWraps
    }
    
    /// Receive and decrypt a direct message
    /// - Parameters:
    ///   - giftWrap: The gift wrap event
    ///   - recipientKeyPair: The recipient's key pair
    /// - Returns: The decrypted message event and sender's public key
    public static func receiveDirectMessage(
        _ giftWrap: NostrEvent,
        recipientKeyPair: KeyPair
    ) throws -> (message: NostrEvent, senderPubkey: String) {
        // Unwrap and open the gift
        let (rumor, seal) = try NIP59.unwrapAndOpen(
            giftWrap,
            recipientKeyPair: recipientKeyPair
        )
        
        // Verify it's a DM event
        guard rumor.kind == EventKind.directMessage ||
              rumor.kind == EventKind.fileMessage else {
            throw DMError.invalidMessage
        }
        
        // Verify sender matches
        guard rumor.pubkey == seal.pubkey else {
            throw DMError.invalidSender
        }
        
        return (rumor, seal.pubkey)
    }
    
    /// Extract conversation participants from a DM event
    /// - Parameter event: The DM event (rumor)
    /// - Returns: Set of participant public keys including sender
    public static func extractParticipants(from event: NostrEvent) -> Set<String> {
        var participants = Set<String>()
        
        // Add sender
        participants.insert(event.pubkey)
        
        // Add recipients from p tags
        for tag in event.tags {
            if tag.count >= 2 && tag[0] == "p" {
                participants.insert(tag[1])
            }
        }
        
        return participants
    }
    
    /// Extract conversation subject from a DM event
    /// - Parameter event: The DM event (rumor)
    /// - Returns: The subject if present
    public static func extractSubject(from event: NostrEvent) -> String? {
        for tag in event.tags {
            if tag.count >= 2 && tag[0] == "subject" {
                return tag[1]
            }
        }
        return nil
    }
    
    /// Check if a DM event is a reply
    /// - Parameter event: The DM event (rumor)
    /// - Returns: The event ID being replied to, if any
    public static func extractReplyTo(from event: NostrEvent) -> String? {
        for tag in event.tags {
            if tag.count >= 2 && tag[0] == "e" {
                return tag[1]
            }
        }
        return nil
    }
    
    /// Create DM inbox preference event (kind 10050)
    /// - Parameters:
    ///   - relayUrls: List of preferred relay URLs for receiving DMs
    ///   - keyPair: User's key pair
    /// - Returns: Signed kind 10050 event
    public static func createInboxPreference(
        relayUrls: [String],
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags: [[String]] = []
        
        for relayUrl in relayUrls {
            tags.append(["relay", relayUrl])
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: EventKind.dmInboxPreference,
            tags: tags,
            content: ""
        )
        
        return try keyPair.signEvent(event)
    }
    
    // MARK: - With a signer
    
    /// Creates the gift wraps of a private direct message, with a ``NostrSigner`` doing the
    /// sender's signing and encrypting.
    ///
    /// The message is sealed once per recipient and once for the sender, so the signer is
    /// asked for one NIP-44 encryption and one signature for each of them. With a remote
    /// signer every one of those is a round trip that may wait for approval.
    ///
    /// - Parameters:
    ///   - content: The message text
    ///   - signer: Whoever signs for the sender
    ///   - recipientPublicKeys: Who the message is for
    ///   - replyTo: The id of the message this one answers
    ///   - subject: The conversation's title
    ///   - relayUrls: A relay hint per recipient public key
    ///   - createdAt: When the message was written (the rumor's own timestamp)
    /// - Returns: One gift wrap for each recipient, in order, then one for the sender
    public static func createDirectMessage(
        content: String,
        signer: any NostrSigner,
        recipientPublicKeys: [String],
        replyTo: String? = nil,
        subject: String? = nil,
        relayUrls: [String: String] = [:],
        createdAt: Date = Date()
    ) async throws -> [NostrEvent] {
        guard !recipientPublicKeys.isEmpty else {
            throw DMError.invalidRecipients
        }
        
        guard !content.isEmpty else {
            throw DMError.invalidMessage
        }
        
        let sender = try await signer.publicKey()
        
        var tags: [[String]] = recipientPublicKeys.map { recipient in
            relayUrls[recipient].map { ["p", recipient, $0] } ?? ["p", recipient]
        }
        if let replyTo {
            tags.append(["e", replyTo])
        }
        if let subject {
            tags.append(["subject", subject])
        }
        
        // The rumor: a kind 14 event that is never signed
        let rumor = NostrEvent(
            unvalidatedId: "",
            pubkey: sender,
            createdAt: createdAt.unixSeconds,
            kind: EventKind.directMessage,
            tags: tags,
            content: content,
            sig: ""
        )
        
        var giftWraps: [NostrEvent] = []
        for recipient in recipientPublicKeys + [sender] {
            let seal = try await NIP59.createSeal(
                rumor: rumor,
                signer: signer,
                sender: sender,
                recipientPublicKey: recipient
            )
            giftWraps.append(try NIP59.createGiftWrap(
                seal: seal,
                recipientPublicKey: recipient,
                relayUrl: recipient == sender ? nil : relayUrls[recipient]
            ))
        }
        return giftWraps
    }
    
    /// Opens a gift-wrapped direct message with a ``NostrSigner``.
    ///
    /// Costs the signer two NIP-44 decryptions.
    ///
    /// - Parameters:
    ///   - giftWrap: The gift wrap (kind 1059) addressed to the signer's identity
    ///   - signer: Whoever decrypts for the recipient
    /// - Returns: The message (an unsigned kind 14 or 15 event) and who sent it
    public static func receiveDirectMessage(
        _ giftWrap: NostrEvent,
        signer: any NostrSigner
    ) async throws -> (message: NostrEvent, senderPubkey: String) {
        let (rumor, seal) = try await NIP59.unwrapAndOpen(giftWrap, signer: signer)
        
        guard rumor.kind == EventKind.directMessage ||
              rumor.kind == EventKind.fileMessage else {
            throw DMError.invalidMessage
        }
        
        guard rumor.pubkey == seal.pubkey else {
            throw DMError.invalidSender
        }
        
        return (rumor, seal.pubkey)
    }
    
    /// The kind 10050 event that names the relays an identity receives private messages on,
    /// as a template for a ``NostrSigner``.
    public static func inboxPreferenceTemplate(
        relayUrls: [String],
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        UnsignedEvent(
            kind: EventKind.dmInboxPreference,
            content: "",
            tags: relayUrls.map { ["relay", $0] },
            createdAt: createdAt
        )
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// Direct message event (NIP-17)
    public static let directMessage = 14
    
    /// File message event (NIP-17)
    public static let fileMessage = 15
    
    /// DM inbox preference (NIP-17)
    public static let dmInboxPreference = 10050
}

// MARK: - Filter Extensions for DMs

public extension Filter {
    /// Create a filter for receiving gift-wrapped DMs
    ///
    /// A gift wrap does not say when its message was written: NIP-59 moves the wrap's
    /// own timestamp up to two days into the past, so that it tells an observer
    /// nothing. A message sent a minute ago may therefore sit on the relay under a
    /// time two days old. The filter allows for that — it asks from
    /// ``NIP59/timestampWindow`` before `since` — and so returns wraps of older
    /// messages too; the real time of each is in the rumor, once it is opened.
    /// - Parameters:
    ///   - recipientPubkey: The recipient's public key
    ///   - since: The time from which messages are wanted
    ///   - limit: Maximum number of events to return
    /// - Returns: A filter for gift-wrapped events
    static func giftWrappedDMs(
        recipient recipientPubkey: String,
        since: Int64? = nil,
        limit: Int? = nil
    ) -> Filter {
        var filter = Filter()
        filter.kinds = [EventKind.giftWrap]
        filter.p = [recipientPubkey]
        filter.since = since.map { moment in
            // Never below zero, and never an overflow: what is taken off is at most the value itself.
            let wanted = max(moment, 0)
            return wanted - min(wanted, Int64(NIP59.timestampWindow))
        }
        filter.limit = limit
        return filter
    }
    
    /// Create a filter for DM inbox preferences
    /// - Parameter pubkeys: Public keys to get preferences for
    /// - Returns: A filter for kind 10050 events
    static func dmInboxPreferences(for pubkeys: [String]) -> Filter {
        var filter = Filter()
        filter.kinds = [EventKind.dmInboxPreference]
        filter.authors = pubkeys
        filter.limit = pubkeys.count
        return filter
    }
}