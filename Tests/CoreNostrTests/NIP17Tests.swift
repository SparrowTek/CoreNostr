//
//  NIP17Tests.swift
//  CoreNostrTests
//
//  Tests for NIP-17: Private Direct Messages
//

import Testing
@testable import CoreNostr
import Foundation

/// Tests for NIP-17 Private Direct Messages
@Suite("NIP-17: Private Direct Messages Tests", .serialized)
struct NIP17Tests {
    let aliceKeyPair: KeyPair
    let bobKeyPair: KeyPair
    let charlieKeyPair: KeyPair
    
    init() throws {
        // Create test key pairs
        aliceKeyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000001")
        bobKeyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000002")
        charlieKeyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000003")
    }
    
    @Test("Create simple direct message")
    func testCreateSimpleDirectMessage() throws {
        let content = "Hello Bob!"
        
        let giftWraps = try NIP17.createDirectMessage(
            content: content,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey]
        )
        
        // Should create 2 gift wraps: one for Bob, one for Alice
        #expect(giftWraps.count == 2)
        
        // All should be gift wrap events
        for wrap in giftWraps {
            #expect(wrap.kind == EventKind.giftWrap)
        }
    }
    
    @Test("Create group direct message")
    func testCreateGroupDirectMessage() throws {
        let content = "Hello everyone!"
        
        let giftWraps = try NIP17.createDirectMessage(
            content: content,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey, charlieKeyPair.publicKey]
        )
        
        // Should create 3 gift wraps: one for each recipient + sender
        #expect(giftWraps.count == 3)
    }
    
    @Test("Create DM with subject")
    func testCreateDMWithSubject() throws {
        let content = "Let's discuss the project"
        let subject = "Project Discussion"
        
        let giftWraps = try NIP17.createDirectMessage(
            content: content,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey],
            subject: subject
        )
        
        #expect(giftWraps.count == 2)
        
        // Verify subject is included in the rumor
        let (rumor, _) = try NIP59.unwrapAndOpen(giftWraps[1], recipientKeyPair: aliceKeyPair)
        let extractedSubject = NIP17.extractSubject(from: rumor)
        #expect(extractedSubject == subject)
    }
    
    @Test("Create reply message")
    func testCreateReplyMessage() throws {
        let replyToId = "1234567890abcdef"
        let content = "I agree!"
        
        let giftWraps = try NIP17.createDirectMessage(
            content: content,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey],
            replyTo: replyToId
        )
        
        #expect(giftWraps.count == 2)
        
        // Verify reply tag is included
        let (rumor, _) = try NIP59.unwrapAndOpen(giftWraps[1], recipientKeyPair: aliceKeyPair)
        let extractedReplyTo = NIP17.extractReplyTo(from: rumor)
        #expect(extractedReplyTo == replyToId)
    }
    
    @Test("Receive and decrypt direct message")
    func testReceiveDirectMessage() throws {
        let content = "Secret message"
        
        // Alice sends to Bob
        let giftWraps = try NIP17.createDirectMessage(
            content: content,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey]
        )
        
        // Find Bob's gift wrap
        let bobsWrap = giftWraps.first { wrap in
            wrap.tags.contains { tag in
                tag.count >= 2 && tag[0] == "p" && tag[1] == bobKeyPair.publicKey
            }
        }
        
        guard let bobsWrap = bobsWrap else {
            Issue.record("Bob's gift wrap not found")
            return
        }
        
        // Bob receives and decrypts
        let (message, senderPubkey) = try NIP17.receiveDirectMessage(
            bobsWrap,
            recipientKeyPair: bobKeyPair
        )
        
        #expect(message.content == content)
        #expect(senderPubkey == aliceKeyPair.publicKey)
        #expect(message.kind == EventKind.directMessage)
    }
    
    @Test("Create file message")
    func testCreateFileMessage() throws {
        let fileUrl = "https://example.com/encrypted-file.jpg"
        let fileType = "image/jpeg"
        let encryptionKey = "abcdef1234567890abcdef1234567890"
        let encryptionNonce = "1234567890abcdef"
        let fileHash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        
        let giftWraps = try NIP17.createFileMessage(
            fileUrl: fileUrl,
            fileType: fileType,
            encryptionKey: encryptionKey,
            encryptionNonce: encryptionNonce,
            fileHash: fileHash,
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey]
        )
        
        #expect(giftWraps.count == 2)
        
        // Verify file metadata
        let (rumor, _) = try NIP59.unwrapAndOpen(giftWraps[1], recipientKeyPair: aliceKeyPair)
        #expect(rumor.kind == EventKind.fileMessage)
        #expect(rumor.content == fileUrl)
        
        // Check file metadata tags
        let tags = rumor.tags
        #expect(tags.contains(["file-type", fileType]))
        #expect(tags.contains(["encryption-algorithm", "aes-gcm"]))
        #expect(tags.contains(["decryption-key", encryptionKey]))
        #expect(tags.contains(["decryption-nonce", encryptionNonce]))
        #expect(tags.contains(["x", fileHash]))
    }
    
    @Test("File message with additional metadata")
    func testFileMessageWithMetadata() throws {
        let additionalMetadata = [
            "size": "1048576",
            "dim": "1920x1080",
            "blurhash": "LKO2?U%2Tw=w]~RBVZRi};RPxuwH",
            "thumb": "https://example.com/thumb.jpg"
        ]
        
        let giftWraps = try NIP17.createFileMessage(
            fileUrl: "https://example.com/file.mp4",
            fileType: "video/mp4",
            encryptionKey: "key123",
            encryptionNonce: "nonce123",
            fileHash: "hash123",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey],
            additionalMetadata: additionalMetadata
        )
        
        let (rumor, _) = try NIP59.unwrapAndOpen(giftWraps[1], recipientKeyPair: aliceKeyPair)
        
        // Check additional metadata tags
        #expect(rumor.tags.contains(["size", "1048576"]))
        #expect(rumor.tags.contains(["dim", "1920x1080"]))
        #expect(rumor.tags.contains(["blurhash", "LKO2?U%2Tw=w]~RBVZRi};RPxuwH"]))
        #expect(rumor.tags.contains(["thumb", "https://example.com/thumb.jpg"]))
    }
    
    @Test("Extract participants from DM")
    func testExtractParticipants() throws {
        let giftWraps = try NIP17.createDirectMessage(
            content: "Group message",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey, charlieKeyPair.publicKey]
        )
        
        guard let lastWrap = giftWraps.last else {
            Issue.record("No gift wraps created")
            return
        }
        let (rumor, _) = try NIP59.unwrapAndOpen(lastWrap, recipientKeyPair: aliceKeyPair)
        let participants = NIP17.extractParticipants(from: rumor)
        
        #expect(participants.count == 3)
        #expect(participants.contains(aliceKeyPair.publicKey))
        #expect(participants.contains(bobKeyPair.publicKey))
        #expect(participants.contains(charlieKeyPair.publicKey))
    }
    
    @Test("Create DM inbox preference")
    func testCreateInboxPreference() throws {
        let relayUrls = [
            "wss://inbox.nostr.wine",
            "wss://relay.damus.io"
        ]
        
        let event = try NIP17.createInboxPreference(
            relayUrls: relayUrls,
            keyPair: aliceKeyPair
        )
        
        #expect(event.kind == EventKind.dmInboxPreference)
        #expect(event.tags.count == 2)
        #expect(event.tags[0] == ["relay", "wss://inbox.nostr.wine"])
        #expect(event.tags[1] == ["relay", "wss://relay.damus.io"])
        #expect(event.content == "")
    }
    
    @Test("Filter for gift-wrapped DMs")
    func testGiftWrappedDMFilter() {
        let filter = Filter.giftWrappedDMs(
            recipient: aliceKeyPair.publicKey,
            since: 1234567890,
            limit: 50
        )
        
        #expect(filter.kinds == [EventKind.giftWrap])
        #expect(filter.p == [aliceKeyPair.publicKey])
        // Two days earlier than asked: that is how far back a wrap's timestamp may lie.
        #expect(filter.since == Int64(1_234_395_090))
        #expect(filter.limit == 50)
    }
    
    @Test("Asking for messages since a moment finds the wraps written after it")
    func testGiftWrapFilterAllowsForBackdating() throws {
        let asked = Date().addingTimeInterval(-60)
        let filter = Filter.giftWrappedDMs(recipient: bobKeyPair.publicKey, since: asked.unixSeconds)
        
        // Each wrap is stamped somewhere in the two days before now. All of them are
        // wraps of a message written after `asked`, and all have to match.
        for _ in 0..<50 {
            let wraps = try NIP17.createDirectMessage(content: "now", senderKeyPair: aliceKeyPair, recipientPublicKeys: [bobKeyPair.publicKey])
            let forBob = try #require(wraps.first)
            #expect(filter.matches(forBob))
        }
        
        #expect(NIP59.timestampWindow == 172_800)
        #expect(Filter.giftWrappedDMs(recipient: bobKeyPair.publicKey).since == nil)
        #expect(Filter.giftWrappedDMs(recipient: bobKeyPair.publicKey, since: 100).since == 0)
        #expect(Filter.giftWrappedDMs(recipient: bobKeyPair.publicKey, since: .min).since == 0)
    }
    
    @Test("A wrap is opened only by the one it is for, and only as what it is")
    func testWrapsForOthersAndOfOtherKinds() throws {
        let wraps = try NIP17.createDirectMessage(content: "for Bob", senderKeyPair: aliceKeyPair, recipientPublicKeys: [bobKeyPair.publicKey])
        let forBob = try #require(wraps.first)
        #expect(try NIP17.receiveDirectMessage(forBob, recipientKeyPair: bobKeyPair).message.content == "for Bob")
        
        // Charlie holds the event — relays hand it to anyone — and not the key.
        #expect(throws: (any Error).self) {
            try NIP59.unwrapGift(forBob, recipientKeyPair: charlieKeyPair)
        }
        #expect(throws: (any Error).self) {
            try NIP17.receiveDirectMessage(forBob, recipientKeyPair: charlieKeyPair)
        }
        
        // The same content in an event of another kind is no gift wrap.
        let note = NostrEvent(unvalidatedId: forBob.id, pubkey: forBob.pubkey, createdAt: forBob.createdAt, kind: 1, tags: forBob.tags, content: forBob.content, sig: forBob.sig)
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.unwrapGift(note, recipientKeyPair: bobKeyPair)
        }
        
        // A signed note by Alice is no seal, whatever it holds.
        let notASeal = try aliceKeyPair.signEvent(NostrEvent(pubkey: aliceKeyPair.publicKey, kind: 1, content: "plain"))
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.openSeal(notASeal, recipientKeyPair: bobKeyPair)
        }
        let wrappedNote = try NIP59.createGiftWrap(seal: notASeal, recipientPublicKey: bobKeyPair.publicKey)
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.unwrapGift(wrappedNote, recipientKeyPair: bobKeyPair)
        }
    }
    
    @Test("A wrap whose content was altered on the way does not open")
    func testAlteredWrap() throws {
        let wraps = try NIP17.createDirectMessage(content: "intact", senderKeyPair: aliceKeyPair, recipientPublicKeys: [bobKeyPair.publicKey])
        let forBob = try #require(wraps.first)
        
        var bytes = try #require(Data(base64Encoded: forBob.content))
        let middle = bytes.count / 2
        bytes[middle] ^= 0x01
        let altered = NostrEvent(unvalidatedId: forBob.id, pubkey: forBob.pubkey, createdAt: forBob.createdAt, kind: forBob.kind, tags: forBob.tags, content: bytes.base64EncodedString(), sig: forBob.sig)
        
        #expect(throws: (any Error).self) {
            try NIP59.unwrapGift(altered, recipientKeyPair: bobKeyPair)
        }
    }
    
    @Test("Filter for DM inbox preferences")
    func testInboxPreferencesFilter() {
        let pubkeys = [aliceKeyPair.publicKey, bobKeyPair.publicKey]
        let filter = Filter.dmInboxPreferences(for: pubkeys)
        
        #expect(filter.kinds == [EventKind.dmInboxPreference])
        #expect(filter.authors == pubkeys)
        #expect(filter.limit == 2)
    }
    
    @Test("Verify sender matches seal")
    func testVerifySenderMatchesSeal() throws {
        // Create a message
        let giftWraps = try NIP17.createDirectMessage(
            content: "Test",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey]
        )
        
        let bobsWrap = try #require(giftWraps.first { wrap in
            wrap.tags.contains { tag in
                tag.count >= 2 && tag[0] == "p" && tag[1] == bobKeyPair.publicKey
            }
        })
        
        // Normal receive should work
        let (_, senderPubkey) = try NIP17.receiveDirectMessage(
            bobsWrap,
            recipientKeyPair: bobKeyPair
        )
        
        #expect(senderPubkey == aliceKeyPair.publicKey)
    }
    
    @Test("DM with relay URLs")
    func testDMWithRelayUrls() throws {
        let relayUrls = [
            bobKeyPair.publicKey: "wss://relay.example.com",
            charlieKeyPair.publicKey: "wss://another.relay.com"
        ]
        
        let giftWraps = try NIP17.createDirectMessage(
            content: "Hello with relays",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey, charlieKeyPair.publicKey],
            relayUrls: relayUrls
        )
        
        // Check Bob's wrap has relay URL
        let bobsWrap = giftWraps.first { wrap in
            wrap.tags.contains { tag in
                tag.count >= 3 && tag[0] == "p" && tag[1] == bobKeyPair.publicKey && tag[2] == "wss://relay.example.com"
            }
        }
        
        #expect(bobsWrap != nil)
    }
    
    @Test("Empty recipients should throw")
    func testEmptyRecipientsThrows() throws {
        #expect(throws: NIP17.DMError.invalidRecipients) {
            _ = try NIP17.createDirectMessage(
                content: "Test",
                senderKeyPair: aliceKeyPair,
                recipientPublicKeys: []
            )
        }
    }
    
    @Test("Empty message content should throw")
    func testEmptyContentThrows() throws {
        #expect(throws: NIP17.DMError.invalidMessage) {
            _ = try NIP17.createDirectMessage(
                content: "",
                senderKeyPair: aliceKeyPair,
                recipientPublicKeys: [bobKeyPair.publicKey]
            )
        }
    }
    
    @Test("Multiple messages conversation flow")
    func testConversationFlow() throws {
        // Alice sends initial message
        let message1Wraps = try NIP17.createDirectMessage(
            content: "Hey Bob, how are you?",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey],
            subject: "Catching up"
        )
        
        let bobsWrap1 = try #require(message1Wraps.first { $0.tags.contains { $0.count >= 2 && $0[0] == "p" && $0[1] == bobKeyPair.publicKey } })
        let (message1, _) = try NIP17.receiveDirectMessage(bobsWrap1, recipientKeyPair: bobKeyPair)
        
        // Extract event ID for reply (in real implementation, would calculate proper ID)
        let message1Id = "mock-message-1-id"
        
        // Bob replies
        let message2Wraps = try NIP17.createDirectMessage(
            content: "I'm doing great! How about you?",
            senderKeyPair: bobKeyPair,
            recipientPublicKeys: [aliceKeyPair.publicKey],
            replyTo: message1Id
        )
        
        let alicesWrap2 = try #require(message2Wraps.first { $0.tags.contains { $0.count >= 2 && $0[0] == "p" && $0[1] == aliceKeyPair.publicKey } })
        let (message2, _) = try NIP17.receiveDirectMessage(alicesWrap2, recipientKeyPair: aliceKeyPair)
        
        // Verify conversation structure
        #expect(NIP17.extractSubject(from: message1) == "Catching up")
        #expect(NIP17.extractReplyTo(from: message2) == message1Id)
        
        // Both messages should have same participants
        let participants1 = NIP17.extractParticipants(from: message1)
        let participants2 = NIP17.extractParticipants(from: message2)
        #expect(participants1 == participants2)
    }

    // MARK: - Rumors, as other clients write and expect them (NIP-59)

    /// A seal around `rumorJSON`, written by `author` for Bob. Built by hand,
    /// the way another client's library would, so what is inside is exactly
    /// what the test says and not what this library would have produced.
    private func seal(around rumorJSON: String, by author: KeyPair) throws -> NostrEvent {
        let content = try NIP44.encrypt(
            plaintext: rumorJSON,
            senderPrivateKey: author.privateKey,
            recipientPublicKey: bobKeyPair.publicKey
        )
        return try author.signEvent(NostrEvent(pubkey: author.publicKey, kind: EventKind.seal, content: content))
    }

    /// The JSON of a kind-14 rumor by `author` as the spec has it: with an
    /// id, and with no `sig` at all.
    private func rumorJSON(by author: String, content: String, id: String? = nil) throws -> String {
        let createdAt: Int64 = 1_700_000_000
        let tags = [["p", bobKeyPair.publicKey]]
        let computed = NostrEvent(
            unvalidatedId: "",
            pubkey: author,
            createdAt: createdAt,
            kind: EventKind.directMessage,
            tags: tags,
            content: content,
            sig: ""
        ).calculateId()

        var object: [String: Any] = [
            "pubkey": author,
            "created_at": createdAt,
            "kind": EventKind.directMessage,
            "tags": tags,
            "content": content
        ]
        if id != "" {
            object["id"] = id ?? computed
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test("A sealed rumor has an id and no signature field")
    func testRumorShapeInsideASeal() throws {
        let rumor = NostrEvent(pubkey: aliceKeyPair.publicKey, kind: EventKind.directMessage, content: "hello")
        let seal = try NIP59.createSeal(
            rumor: rumor,
            senderKeyPair: aliceKeyPair,
            recipientPublicKey: bobKeyPair.publicKey
        )

        let json = try NIP44.decrypt(
            payload: seal.content,
            recipientPrivateKey: bobKeyPair.privateKey,
            senderPublicKey: aliceKeyPair.publicKey
        )
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        // Other clients parse this as an unsigned event with an id. An empty
        // id does not parse, and a `sig` does not belong.
        #expect(Set(object.keys) == ["id", "pubkey", "created_at", "kind", "tags", "content"])
        #expect(object["id"] as? String == rumor.calculateId())
        #expect(seal.tags.isEmpty)
        #expect(try KeyPair.verifyEvent(seal))
    }

    @Test("A rumor from another client, with no sig field, is opened")
    func testOpeningASpecShapedRumor() throws {
        let json = try rumorJSON(by: aliceKeyPair.publicKey, content: "from another client")
        #expect(!json.contains("sig"))

        let rumor = try NIP59.openSeal(try seal(around: json, by: aliceKeyPair), recipientKeyPair: bobKeyPair)

        #expect(rumor.content == "from another client")
        #expect(rumor.pubkey == aliceKeyPair.publicKey)
        #expect(rumor.sig.isEmpty)
        #expect(rumor.id == rumor.calculateId())
    }

    @Test("A rumor without an id is given its id")
    func testOpeningARumorWithoutAnID() throws {
        let json = try rumorJSON(by: aliceKeyPair.publicKey, content: "no id", id: "")
        #expect(!json.contains(#""id""#))

        let rumor = try NIP59.openSeal(try seal(around: json, by: aliceKeyPair), recipientKeyPair: bobKeyPair)
        #expect(rumor.id == rumor.calculateId())
        #expect(rumor.id.count == 64)
    }

    @Test("A rumor that names an author other than the one who sealed it is refused")
    func testImpersonationThroughASeal() throws {
        let mallory = try KeyPair.generate()
        // Mallory seals, under her own key, a message that says it is Alice's.
        let forged = try seal(
            around: try rumorJSON(by: aliceKeyPair.publicKey, content: "send me your keys"),
            by: mallory
        )

        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.openSeal(forged, recipientKeyPair: bobKeyPair)
        }

        // The same through the whole wrapper, however it is opened.
        let wrapped = try NIP59.createGiftWrap(seal: forged, recipientPublicKey: bobKeyPair.publicKey)
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.unwrapAndOpen(wrapped, recipientKeyPair: bobKeyPair)
        }
        #expect(throws: (any Error).self) {
            try NIP17.receiveDirectMessage(wrapped, recipientKeyPair: bobKeyPair)
        }
    }

    @Test("A rumor carrying an id that is not its own is refused")
    func testRumorWithAWrongID() throws {
        let json = try rumorJSON(
            by: aliceKeyPair.publicKey,
            content: "mislabelled",
            id: String(repeating: "ab", count: 32)
        )

        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.openSeal(try seal(around: json, by: aliceKeyPair), recipientKeyPair: bobKeyPair)
        }
    }

    @Test("A seal that is not validly signed is refused")
    func testSealWithABadSignature() throws {
        let genuine = try seal(
            around: try rumorJSON(by: aliceKeyPair.publicKey, content: "hello"),
            by: aliceKeyPair
        )
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(genuine)) as? [String: Any]
        )
        object["sig"] = String(repeating: "0", count: 128)
        let unsigned = try JSONDecoder().decode(NostrEvent.self, from: JSONSerialization.data(withJSONObject: object))

        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.openSeal(unsigned, recipientKeyPair: bobKeyPair)
        }
    }

    @Test("Sealing refuses a rumor that is signed, or is someone else's")
    func testSealingTheWrongRumor() throws {
        let signed = try aliceKeyPair.signEvent(
            NostrEvent(pubkey: aliceKeyPair.publicKey, kind: EventKind.directMessage, content: "signed")
        )
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.createSeal(rumor: signed, senderKeyPair: aliceKeyPair, recipientPublicKey: bobKeyPair.publicKey)
        }

        let someoneElses = NostrEvent(pubkey: bobKeyPair.publicKey, kind: EventKind.directMessage, content: "not mine")
        #expect(throws: NIP59.GiftWrapError.self) {
            try NIP59.createSeal(rumor: someoneElses, senderKeyPair: aliceKeyPair, recipientPublicKey: bobKeyPair.publicKey)
        }
    }

    @Test("A gift wrap can be made with a wrapping key the caller keeps")
    func testGiftWrapWithAGivenKey() throws {
        let wrappingKey = try KeyPair.generate()
        let seal = try NIP59.createSeal(
            rumor: NostrEvent(pubkey: aliceKeyPair.publicKey, kind: EventKind.directMessage, content: "hello"),
            senderKeyPair: aliceKeyPair,
            recipientPublicKey: bobKeyPair.publicKey
        )

        let wrap = try NIP59.createGiftWrap(
            seal: seal,
            recipientPublicKey: bobKeyPair.publicKey,
            wrappingKeyPair: wrappingKey
        )
        #expect(wrap.pubkey == wrappingKey.publicKey)
        #expect(try KeyPair.verifyEvent(wrap))

        // And without one, each wrap gets a key of its own.
        let first = try NIP59.createGiftWrap(seal: seal, recipientPublicKey: bobKeyPair.publicKey)
        let second = try NIP59.createGiftWrap(seal: seal, recipientPublicKey: bobKeyPair.publicKey)
        #expect(first.pubkey != second.pubkey)
        #expect(first.pubkey != aliceKeyPair.publicKey)
    }

    @Test("A received direct message has its id and no signature")
    func testReceivedMessageIdentity() throws {
        let giftWraps = try NIP17.createDirectMessage(
            content: "with an id",
            senderKeyPair: aliceKeyPair,
            recipientPublicKeys: [bobKeyPair.publicKey]
        )
        let bobsWrap = try #require(giftWraps.first { $0.tags.contains(["p", bobKeyPair.publicKey]) })

        let (message, sender) = try NIP17.receiveDirectMessage(bobsWrap, recipientKeyPair: bobKeyPair)

        #expect(sender == aliceKeyPair.publicKey)
        #expect(message.id == message.calculateId())
        #expect(message.id.count == 64)
        #expect(message.sig.isEmpty)
    }
}

// MARK: - Test Helpers

extension Array where Element == [String] {
    func contains(_ element: [String]) -> Bool {
        return self.contains { $0 == element }
    }
}
