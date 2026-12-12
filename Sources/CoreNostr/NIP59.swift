//
//  NIP59.swift
//  CoreNostr
//
//  NIP-59: Gift Wrap
//  https://github.com/nostr-protocol/nips/blob/master/59.md
//

import Foundation

/// NIP-59 Gift Wrap implementation
public enum NIP59 {
    
    /// Errors that can occur during gift wrapping
    public enum GiftWrapError: LocalizedError {
        case invalidEvent
        case signingFailed
        case encryptionFailed
        
        public var errorDescription: String? {
            switch self {
            case .invalidEvent:
                return "Invalid event for gift wrapping"
            case .signingFailed:
                return "Failed to sign event"
            case .encryptionFailed:
                return "Failed to encrypt event"
            }
        }
    }
    
    /// A rumor as it travels inside a seal: an event with its id and without
    /// a signature.
    ///
    /// The id is optional on the way in only. Rumors written by earlier
    /// versions of this library carried an empty one, and there is nothing
    /// lost in computing it here instead.
    private struct Rumor: Codable {
        let id: String?
        let pubkey: String
        let createdAt: Int64
        let kind: Int
        let tags: [[String]]
        let content: String
        
        enum CodingKeys: String, CodingKey {
            case id, pubkey, kind, tags, content
            case createdAt = "created_at"
        }
    }
    
    /// Create a seal (kind 13) event
    /// - Parameters:
    ///   - event: The rumor event to seal: unsigned, and authored by the
    ///     sender. Its id is computed here, whatever it was given.
    ///   - senderKeyPair: The sender's key pair
    ///   - recipientPublicKey: The recipient's public key
    /// - Returns: The sealed event
    /// - Throws: ``GiftWrapError/invalidEvent`` if the rumor is signed, or
    ///   names an author other than the sender. A receiver refuses a rumor
    ///   whose author is not the one who sealed it.
    public static func createSeal(
        rumor event: NostrEvent,
        senderKeyPair: KeyPair,
        recipientPublicKey: String
    ) throws -> NostrEvent {
        // Ensure the event is unsigned (a rumor)
        guard event.sig.isEmpty, event.pubkey == senderKeyPair.publicKey else {
            throw GiftWrapError.invalidEvent
        }
        
        let eventJSON = try rumorJSON(for: event)
        
        // Encrypt the rumor using NIP-44
        let encryptedContent = try NIP44.encrypt(
            plaintext: eventJSON,
            senderPrivateKey: senderKeyPair.privateKey,
            recipientPublicKey: recipientPublicKey
        )
        
        // Create seal event with randomized timestamp
        let sealEvent = NostrEvent(
            pubkey: senderKeyPair.publicKey,
            createdAt: randomizedTimestamp(),
            kind: EventKind.seal,
            tags: [], // No tags in seal
            content: encryptedContent
        )
        
        // Sign the seal
        let signedSeal = try senderKeyPair.signEvent(sealEvent)
        
        return signedSeal
    }
    
    /// Create a gift wrap (kind 1059) event
    /// - Parameters:
    ///   - seal: The sealed event to wrap
    ///   - recipientPublicKey: The recipient's public key
    ///   - relayUrl: A relay to name in the recipient's `p` tag
    ///   - expirationTime: Optional expiration timestamp for disappearing messages
    ///   - wrappingKeyPair: The one-time key the gift wrap is signed and
    ///     encrypted with. A new one is generated if none is given; pass one
    ///     to keep it, which is what later deleting the wrap takes.
    /// - Returns: The gift wrapped event
    public static func createGiftWrap(
        seal: NostrEvent,
        recipientPublicKey: String,
        relayUrl: String? = nil,
        expirationTime: Int64? = nil,
        wrappingKeyPair: KeyPair? = nil
    ) throws -> NostrEvent {
        // Generate random key pair for gift wrap
        let randomKeyPair = try wrappingKeyPair ?? generateRandomKeyPair()
        
        // Serialize the seal event
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let sealData = try encoder.encode(seal)
        let sealJSON = String(decoding: sealData, as: UTF8.self)
        
        // Encrypt the seal using NIP-44 with random key
        let encryptedContent = try NIP44.encrypt(
            plaintext: sealJSON,
            senderPrivateKey: randomKeyPair.privateKey,
            recipientPublicKey: recipientPublicKey
        )
        
        // Create tags
        var tags: [[String]] = []
        
        // Add p tag for recipient
        if let relayUrl = relayUrl {
            tags.append(["p", recipientPublicKey, relayUrl])
        } else {
            tags.append(["p", recipientPublicKey])
        }
        
        // Add expiration tag if specified
        if let expirationTime = expirationTime {
            tags.append(["expiration", String(expirationTime)])
        }
        
        // Create gift wrap event with randomized timestamp
        let giftWrap = NostrEvent(
            pubkey: randomKeyPair.publicKey,
            createdAt: randomizedTimestamp(),
            kind: EventKind.giftWrap,
            tags: tags,
            content: encryptedContent
        )
        
        // Sign with random key
        let signedGiftWrap = try randomKeyPair.signEvent(giftWrap)
        
        return signedGiftWrap
    }
    
    /// Unwrap a gift wrap event
    /// - Parameters:
    ///   - giftWrap: The gift wrap event
    ///   - recipientKeyPair: The recipient's key pair
    /// - Returns: The unwrapped seal event
    public static func unwrapGift(
        _ giftWrap: NostrEvent,
        recipientKeyPair: KeyPair
    ) throws -> NostrEvent {
        // Verify this is a gift wrap event
        guard giftWrap.kind == EventKind.giftWrap else {
            throw GiftWrapError.invalidEvent
        }
        
        // Decrypt the content using the gift wrap's pubkey
        let decryptedContent = try NIP44.decrypt(
            payload: giftWrap.content,
            recipientPrivateKey: recipientKeyPair.privateKey,
            senderPublicKey: giftWrap.pubkey
        )
        
        return try seal(fromDecrypted: decryptedContent)
    }
    
    /// Open a seal event
    ///
    /// The rumor that comes back is the sealer's own: a rumor naming any
    /// other author is refused. Without that, anyone could seal a message
    /// under their own key and have it read as coming from someone else.
    ///
    /// - Parameters:
    ///   - seal: The seal event
    ///   - recipientKeyPair: The recipient's key pair
    /// - Returns: The original rumor event, unsigned, with its id filled in
    /// - Throws: ``GiftWrapError/invalidEvent`` if the seal is not validly
    ///   signed, if the rumor names an author other than the seal's, or if
    ///   the rumor carries an id that is not its own.
    public static func openSeal(
        _ seal: NostrEvent,
        recipientKeyPair: KeyPair
    ) throws -> NostrEvent {
        // Verify this is a seal event, signed by the key it names
        guard seal.kind == EventKind.seal, (try? KeyPair.verifyEvent(seal)) == true else {
            throw GiftWrapError.invalidEvent
        }
        
        // Decrypt the content using the seal's pubkey (sender)
        let decryptedContent = try NIP44.decrypt(
            payload: seal.content,
            recipientPrivateKey: recipientKeyPair.privateKey,
            senderPublicKey: seal.pubkey
        )
        
        return try rumor(fromDecrypted: decryptedContent, sealedBy: seal)
    }
    
    /// Opens a gift wrap and the seal inside it in one step.
    ///
    /// - Parameters:
    ///   - giftWrap: The gift wrap event
    ///   - recipientKeyPair: The recipient's key pair
    /// - Returns: The rumor and the seal that vouches for it
    public static func unwrapAndOpen(
        _ giftWrap: NostrEvent,
        recipientKeyPair: KeyPair
    ) throws -> (rumor: NostrEvent, seal: NostrEvent) {
        let seal = try unwrapGift(giftWrap, recipientKeyPair: recipientKeyPair)
        let rumor = try openSeal(seal, recipientKeyPair: recipientKeyPair)
        return (rumor, seal)
    }
    
    // MARK: - With a signer
    
    /// Creates a seal (kind 13) for a rumor, signed and encrypted by a ``NostrSigner``.
    ///
    /// Costs the signer one NIP-44 encryption and one signature.
    ///
    /// - Parameters:
    ///   - event: The rumor: an event by the signer's identity that has no signature
    ///   - signer: Whoever signs for the sender
    ///   - recipientPublicKey: Who the seal is for
    /// - Returns: The signed seal
    public static func createSeal(
        rumor event: NostrEvent,
        signer: any NostrSigner,
        recipientPublicKey: String
    ) async throws -> NostrEvent {
        try await createSeal(
            rumor: event,
            signer: signer,
            sender: try await signer.publicKey(),
            recipientPublicKey: recipientPublicKey
        )
    }
    
    /// The same, for a caller that already asked the signer who it is — a message to five
    /// people is six seals, and need not be six questions about the sender's key.
    static func createSeal(
        rumor event: NostrEvent,
        signer: any NostrSigner,
        sender: PublicKey,
        recipientPublicKey: String
    ) async throws -> NostrEvent {
        guard event.sig.isEmpty, event.pubkey == sender else {
            throw GiftWrapError.invalidEvent
        }
        
        let encryptedContent = try await signer.nip44Encrypt(try rumorJSON(for: event), to: recipientPublicKey)
        let template = UnsignedEvent(
            kind: EventKind.seal,
            content: encryptedContent,
            tags: [], // No tags in seal
            createdAt: randomizedTimestamp()
        )
        let seal = try await signer.signChecked(template, as: sender)
        
        // NIP-59: a seal's tags MUST be empty. A signer that added any has
        // not made a seal.
        guard seal.tags.isEmpty else {
            throw GiftWrapError.signingFailed
        }
        return seal
    }
    
    /// Decrypts a gift wrap (kind 1059) with a ``NostrSigner`` and returns the seal inside.
    ///
    /// Costs the signer one NIP-44 decryption.
    public static func unwrapGift(
        _ giftWrap: NostrEvent,
        signer: any NostrSigner
    ) async throws -> NostrEvent {
        guard giftWrap.kind == EventKind.giftWrap else {
            throw GiftWrapError.invalidEvent
        }
        return try seal(fromDecrypted: try await signer.nip44Decrypt(giftWrap.content, from: giftWrap.pubkey))
    }
    
    /// Decrypts a seal (kind 13) with a ``NostrSigner`` and returns the rumor inside.
    ///
    /// Costs the signer one NIP-44 decryption. The seal's signature is checked first, and
    /// the rumor has to be by the seal's author.
    public static func openSeal(
        _ seal: NostrEvent,
        signer: any NostrSigner
    ) async throws -> NostrEvent {
        guard seal.kind == EventKind.seal, (try? KeyPair.verifyEvent(seal)) == true else {
            throw GiftWrapError.invalidEvent
        }
        return try rumor(
            fromDecrypted: try await signer.nip44Decrypt(seal.content, from: seal.pubkey),
            sealedBy: seal
        )
    }
    
    /// Opens a gift wrap and the seal inside it with a ``NostrSigner``: two decryptions.
    public static func unwrapAndOpen(
        _ giftWrap: NostrEvent,
        signer: any NostrSigner
    ) async throws -> (rumor: NostrEvent, seal: NostrEvent) {
        let seal = try await unwrapGift(giftWrap, signer: signer)
        let rumor = try await openSeal(seal, signer: signer)
        return (rumor, seal)
    }
    
    // MARK: - Shared steps
    
    /// A rumor as the JSON that goes into a seal. A rumor has an id like any
    /// event, and no `sig` field at all — not an empty one.
    private static func rumorJSON(for event: NostrEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let eventData = try encoder.encode(Rumor(
            id: event.calculateId(),
            pubkey: event.pubkey,
            createdAt: event.createdAt,
            kind: event.kind,
            tags: event.tags,
            content: event.content
        ))
        return String(decoding: eventData, as: UTF8.self)
    }
    
    /// The seal a gift wrap's decrypted content holds.
    private static func seal(fromDecrypted json: String) throws -> NostrEvent {
        let seal = try JSONDecoder().decode(NostrEvent.self, from: Data(json.utf8))
        
        // Verify it's a seal event
        guard seal.kind == EventKind.seal else {
            throw GiftWrapError.invalidEvent
        }
        
        return seal
    }
    
    /// The rumor a seal's decrypted content holds.
    private static func rumor(fromDecrypted json: String, sealedBy seal: NostrEvent) throws -> NostrEvent {
        // Parse the rumor. It is an unsigned event, so it is not decoded as
        // a signed one: that would demand a `sig` no rumor should have.
        let rumor = try JSONDecoder().decode(Rumor.self, from: Data(json.utf8))
        
        // The seal is what vouches for the rumor, and it vouches only for
        // its own author's words.
        guard rumor.pubkey == seal.pubkey else {
            throw GiftWrapError.invalidEvent
        }
        
        let unidentified = NostrEvent(
            unvalidatedId: "",
            pubkey: rumor.pubkey,
            createdAt: rumor.createdAt,
            kind: rumor.kind,
            tags: rumor.tags,
            content: rumor.content,
            sig: ""
        )
        let id = unidentified.calculateId()
        
        // An id that is given has to be the right one. Replies and reactions
        // refer to a message by it.
        if let claimed = rumor.id, !claimed.isEmpty, claimed != id {
            throw GiftWrapError.invalidEvent
        }
        
        return NostrEvent(
            unvalidatedId: id,
            pubkey: rumor.pubkey,
            createdAt: rumor.createdAt,
            kind: rumor.kind,
            tags: rumor.tags,
            content: rumor.content,
            sig: ""
        )
    }
    
    /// How far into the past the timestamp of a seal or a gift wrap may be moved, in
    /// seconds: two days (NIP-59).
    ///
    /// Whoever asks a relay for gift wraps "since" some moment has to ask this much
    /// earlier, or misses messages written after it.
    public static let timestampWindow: TimeInterval = 2 * 24 * 60 * 60
    
    /// Generate a randomized timestamp up to 2 days in the past.
    /// Delegates to the shared `CoreNostr.randomizedPastTimestamp(window:)`
    /// helper so other privacy-oriented NIPs (NIP-17 DMs, future NIPs) can
    /// share the same backdating policy.
    private static func randomizedTimestamp() -> Date {
        CoreNostr.randomizedPastTimestamp(window: timestampWindow)
    }
    
    /// Generate a random key pair for gift wrapping
    private static func generateRandomKeyPair() throws -> KeyPair {
        // Generate random 32 bytes for private key
        var privateKeyData = Data(count: 32)
        let result = privateKeyData.withUnsafeMutableBytes { bytes -> Int32 in
            guard let baseAddress = bytes.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, 32, baseAddress)
        }
        
        guard result == errSecSuccess else {
            throw GiftWrapError.encryptionFailed
        }
        
        return try KeyPair(privateKey: privateKeyData.hex)
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// Seal event (NIP-59)
    public static let seal = 13
    
    /// Gift wrap event (NIP-59)
    public static let giftWrap = 1059
}