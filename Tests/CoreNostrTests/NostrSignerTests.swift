//
//  NostrSignerTests.swift
//  CoreNostrTests
//
//  The signer protocol, the signer that holds a key, and the helpers that take a signer
//  where their originals take a key pair.
//

import Testing
@testable import CoreNostr
import Foundation

/// A signer that answers with something other than what it was asked for.
private struct UnfaithfulSigner: NostrSigner {
    enum Fault { case otherContent, otherAuthor, brokenSignature }

    let keyPair: KeyPair
    let impostor: KeyPair
    let fault: Fault

    func publicKey() async throws -> PublicKey { keyPair.publicKey }

    func sign(_ template: UnsignedEvent) async throws -> NostrEvent {
        switch fault {
        case .otherContent:
            let altered = UnsignedEvent(kind: template.kind, content: template.content + "!", tags: template.tags, createdAt: template.createdAt)
            return try keyPair.signEvent(altered.unsigned(by: keyPair.publicKey))
        case .otherAuthor:
            return try impostor.signEvent(template.unsigned(by: impostor.publicKey))
        case .brokenSignature:
            let signed = try keyPair.signEvent(template.unsigned(by: keyPair.publicKey))
            return NostrEvent(
                unvalidatedId: signed.id, pubkey: signed.pubkey, createdAt: signed.createdAt, kind: signed.kind,
                tags: signed.tags, content: signed.content, sig: String(repeating: "0", count: 128)
            )
        }
    }

    func nip44Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String { try keyPair.encryptNIP44(message: plaintext, to: peer) }
    func nip44Decrypt(_ payload: String, from peer: PublicKey) async throws -> String { try keyPair.decryptNIP44(payload: payload, from: peer) }
    func nip04Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String { try keyPair.encrypt(message: plaintext, to: peer) }
    func nip04Decrypt(_ ciphertext: String, from peer: PublicKey) async throws -> String { try keyPair.decrypt(message: ciphertext, from: peer) }
}

/// Counts what a signer is asked to do, to pin the cost of an operation.
private actor CountingSigner: NostrSigner {
    private let inner: KeyPairSigner
    private(set) var signatures = 0
    private(set) var encryptions = 0
    private(set) var decryptions = 0
    private(set) var publicKeyRequests = 0

    init(_ keyPair: KeyPair) { inner = KeyPairSigner(keyPair) }

    func publicKey() async throws -> PublicKey {
        publicKeyRequests += 1
        return try await inner.publicKey()
    }
    func sign(_ template: UnsignedEvent) async throws -> NostrEvent {
        signatures += 1
        return try await inner.sign(template)
    }
    func nip44Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String {
        encryptions += 1
        return try await inner.nip44Encrypt(plaintext, to: peer)
    }
    func nip44Decrypt(_ payload: String, from peer: PublicKey) async throws -> String {
        decryptions += 1
        return try await inner.nip44Decrypt(payload, from: peer)
    }
    func nip04Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String {
        encryptions += 1
        return try await inner.nip04Encrypt(plaintext, to: peer)
    }
    func nip04Decrypt(_ ciphertext: String, from peer: PublicKey) async throws -> String {
        decryptions += 1
        return try await inner.nip04Decrypt(ciphertext, from: peer)
    }
}

@Suite("NostrSigner")
struct NostrSignerTests {
    private let alice: KeyPair
    private let bob: KeyPair
    private let carol: KeyPair

    init() throws {
        alice = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000001")
        bob = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000002")
        carol = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000003")
    }

    // MARK: KeyPairSigner

    @Test("A key pair signer signs the template as its own key, and the event verifies")
    func keyPairSignerSigns() async throws {
        let signer = KeyPairSigner(alice)
        let template = UnsignedEvent(kind: 1, content: "hello", tags: [["t", "nostr"]], createdAt: Date(timeIntervalSince1970: 1_700_000_000))

        let event = try await signer.sign(template)

        #expect(try await signer.publicKey() == alice.publicKey)
        #expect(event.pubkey == alice.publicKey)
        #expect(event.kind == 1)
        #expect(event.content == "hello")
        #expect(event.tags == [["t", "nostr"]])
        #expect(event.createdAt == 1_700_000_000)
        #expect(try KeyPair.verifyEvent(event))
        #expect(template.isTemplate(of: event))
    }

    @Test("What one signer encrypts with NIP-44 the other decrypts")
    func nip44RoundTrip() async throws {
        let aliceSigner = KeyPairSigner(alice), bobSigner = KeyPairSigner(bob)
        let payload = try await aliceSigner.nip44Encrypt("a secret", to: bob.publicKey)
        #expect(payload != "a secret")
        #expect(try await bobSigner.nip44Decrypt(payload, from: alice.publicKey) == "a secret")
    }

    @Test("What one signer encrypts with NIP-04 the other decrypts")
    func nip04RoundTrip() async throws {
        let aliceSigner = KeyPairSigner(alice), bobSigner = KeyPairSigner(bob)
        let ciphertext = try await aliceSigner.nip04Encrypt("an older secret", to: bob.publicKey)
        #expect(ciphertext.contains("?iv="))
        #expect(try await bobSigner.nip04Decrypt(ciphertext, from: alice.publicKey) == "an older secret")
    }

    // MARK: Checked signing

    @Test("A faithful answer passes the check")
    func signCheckedAcceptsAFaithfulSigner() async throws {
        let template = UnsignedEvent(kind: 1, content: "hello", tags: [])
        let event = try await KeyPairSigner(alice).signChecked(template, as: alice.publicKey)
        #expect(event.pubkey == alice.publicKey)
    }

    @Test("Tags a signer added are accepted; tags it dropped or reordered are not")
    func tagsMayBeAddedButNotTakenAway() throws {
        let template = UnsignedEvent(kind: 1, content: "hi", tags: [["t", "a"], ["t", "b"]], createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        func event(tags: [[String]]) throws -> NostrEvent {
            try alice.signEvent(NostrEvent(pubkey: alice.publicKey, createdAt: Date(timeIntervalSince1970: 1_700_000_000), kind: 1, tags: tags, content: "hi"))
        }
        
        #expect(template.isTemplate(of: try event(tags: [["t", "a"], ["t", "b"]])))
        #expect(template.isTemplate(of: try event(tags: [["p", "added"], ["t", "a"], ["client", "x"], ["t", "b"], ["t", "c"]])))
        #expect(!template.isTemplate(of: try event(tags: [["t", "a"]])))
        #expect(!template.isTemplate(of: try event(tags: [["t", "b"], ["t", "a"]])))
        #expect(!template.isTemplate(of: try event(tags: [])))
        #expect(UnsignedEvent(kind: 1, content: "hi", tags: [], createdAt: Date(timeIntervalSince1970: 1_700_000_000)).isTemplate(of: try event(tags: [["t", "a"]])))
    }
    
    @Test("An answer with another timestamp or kind is refused")
    func otherTimestampOrKindIsRefused() throws {
        let signed = try alice.signEvent(NostrEvent(pubkey: alice.publicKey, createdAt: Date(timeIntervalSince1970: 1_700_000_000), kind: 1, tags: [], content: "hi"))
        #expect(!UnsignedEvent(kind: 1, content: "hi", tags: [], createdAt: Date(timeIntervalSince1970: 1_700_000_001)).isTemplate(of: signed))
        #expect(!UnsignedEvent(kind: 6, content: "hi", tags: [], createdAt: Date(timeIntervalSince1970: 1_700_000_000)).isTemplate(of: signed))
    }
    
    @Test("An answer with other content is refused")
    func signCheckedRefusesAlteredContent() async throws {
        let signer = UnfaithfulSigner(keyPair: alice, impostor: bob, fault: .otherContent)
        await #expect(throws: SignerError.signedDifferentEvent) {
            try await signer.signChecked(UnsignedEvent(kind: 1, content: "hello", tags: []))
        }
    }

    @Test("An answer signed by another key is refused when the author is known")
    func signCheckedRefusesAnotherAuthor() async throws {
        let signer = UnfaithfulSigner(keyPair: alice, impostor: bob, fault: .otherAuthor)
        let template = UnsignedEvent(kind: 1, content: "hello", tags: [])
        await #expect(throws: SignerError.signedDifferentEvent) {
            try await signer.signChecked(template, as: alice.publicKey)
        }
        // Without an expectation about the author the event is a valid one by somebody.
        #expect(try await signer.signChecked(template).pubkey == bob.publicKey)
    }

    @Test("An answer whose signature does not verify is refused")
    func signCheckedRefusesABrokenSignature() async throws {
        let signer = UnfaithfulSigner(keyPair: alice, impostor: bob, fault: .brokenSignature)
        await #expect(throws: SignerError.invalidSignature) {
            try await signer.signChecked(UnsignedEvent(kind: 1, content: "hello", tags: []))
        }
    }

    // MARK: EventBuilder

    @Test("The builder's template is what its key-pair build signs")
    func builderTemplateMatchesKeyPairBuild() throws {
        // The builder refuses timestamps more than a year old, so not a fixed date.
        let builder = EventBuilder.text("hello #nostr")
            .hashtag("Nostr")
            .timestamp(Date(timeIntervalSinceNow: -60))

        let template = try builder.template()
        let built = try builder.build(with: alice)

        #expect(template.isTemplate(of: built))
        #expect(template.tags == [["t", "nostr"]])
    }

    @Test("Building with a key pair signer gives the event that building with the key pair gives")
    func builderWithSignerMatchesKeyPairBuild() async throws {
        let builder = EventBuilder.text("the same either way").timestamp(Date(timeIntervalSinceNow: -60))

        let fromSigner = try await builder.build(with: KeyPairSigner(alice))
        let fromKeyPair = try builder.build(with: alice)

        // Schnorr signatures are randomized; the id covers everything that was signed.
        #expect(fromSigner.id == fromKeyPair.id)
        #expect(try KeyPair.verifyEvent(fromSigner))
    }

    @Test("A builder never returns what an unfaithful signer made of its event")
    func builderRefusesAnUnfaithfulSigner() async throws {
        let signer = UnfaithfulSigner(keyPair: alice, impostor: bob, fault: .otherContent)
        await #expect(throws: SignerError.signedDifferentEvent) {
            try await EventBuilder.text("hello").build(with: signer)
        }
    }

    // MARK: NIP-59

    @Test("A seal made by a signer is opened by the recipient's key pair")
    func sealFromSignerOpensWithKeyPair() async throws {
        let rumor = NostrEvent(unvalidatedId: "", pubkey: alice.publicKey, createdAt: 1_700_000_000, kind: 14, tags: [["p", bob.publicKey]], content: "hi", sig: "")

        let seal = try await NIP59.createSeal(rumor: rumor, signer: KeyPairSigner(alice), recipientPublicKey: bob.publicKey)

        #expect(seal.kind == EventKind.seal)
        #expect(seal.pubkey == alice.publicKey)
        #expect(seal.tags.isEmpty)
        #expect(try KeyPair.verifyEvent(seal))

        let opened = try NIP59.openSeal(seal, recipientKeyPair: bob)
        #expect(opened.content == "hi")
        #expect(opened.pubkey == alice.publicKey)
        #expect(opened.id == rumor.calculateId())
    }

    @Test("A seal can only be made for a rumor by the signer's own identity")
    func sealRequiresTheSignersOwnRumor() async throws {
        let foreign = NostrEvent(unvalidatedId: "", pubkey: bob.publicKey, createdAt: 1_700_000_000, kind: 14, tags: [], content: "hi", sig: "")
        await #expect(throws: NIP59.GiftWrapError.self) {
            try await NIP59.createSeal(rumor: foreign, signer: KeyPairSigner(alice), recipientPublicKey: carol.publicKey)
        }
    }

    @Test("A gift wrap made with a key pair is opened by the recipient's signer with two decryptions")
    func giftWrapOpensWithSigner() async throws {
        let rumor = NostrEvent(unvalidatedId: "", pubkey: alice.publicKey, createdAt: 1_700_000_000, kind: 14, tags: [["p", bob.publicKey]], content: "wrapped", sig: "")
        let seal = try NIP59.createSeal(rumor: rumor, senderKeyPair: alice, recipientPublicKey: bob.publicKey)
        let wrap = try NIP59.createGiftWrap(seal: seal, recipientPublicKey: bob.publicKey)

        let signer = CountingSigner(bob)
        let (opened, openedSeal) = try await NIP59.unwrapAndOpen(wrap, signer: signer)

        #expect(opened.content == "wrapped")
        #expect(openedSeal.id == seal.id)
        #expect(await signer.decryptions == 2)
        #expect(await signer.signatures == 0)
    }

    @Test("A seal whose signature does not verify is not opened")
    func forgedSealIsRefused() async throws {
        let rumor = NostrEvent(unvalidatedId: "", pubkey: alice.publicKey, createdAt: 1_700_000_000, kind: 14, tags: [], content: "hi", sig: "")
        let seal = try NIP59.createSeal(rumor: rumor, senderKeyPair: alice, recipientPublicKey: bob.publicKey)
        let forged = NostrEvent(
            unvalidatedId: seal.id, pubkey: seal.pubkey, createdAt: seal.createdAt, kind: seal.kind,
            tags: seal.tags, content: seal.content, sig: String(repeating: "0", count: 128)
        )
        await #expect(throws: NIP59.GiftWrapError.self) {
            try await NIP59.openSeal(forged, signer: KeyPairSigner(bob))
        }
    }

    // MARK: NIP-17

    @Test("A message made with a signer has one wrap per recipient and one for the sender, each readable by its addressee")
    func directMessageWithSigner() async throws {
        let wraps = try await NIP17.createDirectMessage(
            content: "hello both",
            signer: KeyPairSigner(alice),
            recipientPublicKeys: [bob.publicKey, carol.publicKey],
            subject: "greetings"
        )

        #expect(wraps.count == 3)
        #expect(wraps.allSatisfy { $0.kind == EventKind.giftWrap })
        #expect(wraps.map { $0.tags.first?[1] } == [bob.publicKey, carol.publicKey, alice.publicKey])

        for (wrap, reader) in zip(wraps, [bob, carol, alice]) {
            let (message, sender) = try NIP17.receiveDirectMessage(wrap, recipientKeyPair: reader)
            #expect(message.content == "hello both")
            #expect(sender == alice.publicKey)
            #expect(NIP17.extractSubject(from: message) == "greetings")
            #expect(NIP17.extractParticipants(from: message) == [alice.publicKey, bob.publicKey, carol.publicKey])
        }
    }

    @Test("Sending to two people costs the signer three encryptions, three signatures and one question about its key")
    func directMessageCost() async throws {
        let signer = CountingSigner(alice)
        _ = try await NIP17.createDirectMessage(content: "count me", signer: signer, recipientPublicKeys: [bob.publicKey, carol.publicKey])

        #expect(await signer.encryptions == 3)
        #expect(await signer.signatures == 3)
        #expect(await signer.publicKeyRequests == 1)
    }

    @Test("A message made with a key pair is read by the recipient's signer")
    func receiveDirectMessageWithSigner() async throws {
        let wraps = try NIP17.createDirectMessage(content: "for bob", senderKeyPair: alice, recipientPublicKeys: [bob.publicKey])
        let (message, sender) = try await NIP17.receiveDirectMessage(try #require(wraps.first), signer: KeyPairSigner(bob))
        #expect(message.content == "for bob")
        #expect(message.kind == EventKind.directMessage)
        #expect(sender == alice.publicKey)
    }

    @Test("A signer cannot read a message wrapped for someone else")
    func strangerCannotReadAMessage() async throws {
        let wraps = try NIP17.createDirectMessage(content: "for bob", senderKeyPair: alice, recipientPublicKeys: [bob.publicKey])
        await #expect(throws: (any Error).self) {
            try await NIP17.receiveDirectMessage(try #require(wraps.first), signer: KeyPairSigner(carol))
        }
    }

    @Test("An empty message or an empty list of recipients is refused before the signer is asked anything")
    func directMessageValidation() async throws {
        let signer = CountingSigner(alice)
        await #expect(throws: NIP17.DMError.self) {
            try await NIP17.createDirectMessage(content: "", signer: signer, recipientPublicKeys: [bob.publicKey])
        }
        await #expect(throws: NIP17.DMError.self) {
            try await NIP17.createDirectMessage(content: "hi", signer: signer, recipientPublicKeys: [])
        }
        #expect(await signer.publicKeyRequests == 0)
    }

    @Test("The inbox preference template lists each relay in a relay tag")
    func inboxPreferenceTemplate() throws {
        let template = NIP17.inboxPreferenceTemplate(relayUrls: ["wss://one.example", "wss://two.example"])
        let signed = try NIP17.createInboxPreference(relayUrls: ["wss://one.example", "wss://two.example"], keyPair: alice)
        #expect(template.kind == 10050)
        #expect(template.tags == [["relay", "wss://one.example"], ["relay", "wss://two.example"]])
        #expect(template.tags == signed.tags)
        #expect(template.content == signed.content)
    }

    // MARK: Other templates

    @Test("The authentication template is the event the key-pair function signs")
    func authenticationTemplate() throws {
        let challenge = AuthChallenge(challenge: "abc123", relayURL: "WSS://Relay.Example.com/")
        let template = try CoreNostr.authenticationTemplate(challenge: challenge)
        let signed = try CoreNostr.createAuthenticationEvent(challenge: challenge, keyPair: alice)

        #expect(template.kind == 22242)
        #expect(template.tags == [["relay", "wss://relay.example.com"], ["challenge", "abc123"]])
        #expect(template.tags == signed.tags)
        #expect(template.content.isEmpty)
    }

    @Test("An expired challenge gets no authentication template")
    func expiredChallengeIsRefused() {
        let old = AuthChallenge(challenge: "abc", relayURL: "wss://relay.example.com", receivedAt: Date(timeIntervalSinceNow: -3_600))
        #expect(throws: AuthenticationError.self) {
            try CoreNostr.authenticationTemplate(challenge: old)
        }
    }

    @Test("The report template is the event the key-pair function signs")
    func reportTemplate() throws {
        let eventID = String(repeating: "a", count: 64)
        let template = NIP56.reportTemplate(reportedPubkey: bob.publicKey, reportedEventId: eventID, reportType: .spam, content: "ads")
        let signed = try NIP56.createReport(reportedPubkey: bob.publicKey, reportedEventId: eventID, reportType: .spam, content: "ads", reporterKeyPair: alice)

        #expect(template.kind == 1984)
        #expect(template.tags == [["p", bob.publicKey, "spam"], ["e", eventID, "spam"]])
        #expect(template.tags == signed.tags)
        #expect(template.content == "ads")
    }

    @Test("The relay list template is the event the key-pair function signs")
    func relayListTemplate() throws {
        let metadata = RelayListMetadata(relays: [
            RelayPreference(url: "wss://both.example", usage: .readWrite),
            RelayPreference(url: "wss://read.example", usage: .read),
            RelayPreference(url: "wss://write.example", usage: .write)
        ])
        let template = CoreNostr.relayListTemplate(metadata)
        let signed = try CoreNostr.createRelayListMetadata(metadata, keyPair: alice)

        #expect(template.kind == 10002)
        #expect(template.tags == [["r", "wss://both.example"], ["r", "wss://read.example", "read"], ["r", "wss://write.example", "write"]])
        #expect(template.tags == signed.tags)
    }

    // MARK: NIP-51 private items

    @Test("Private list items are encrypted to the owner with NIP-44 and read back")
    func privateItemsRoundTrip() async throws {
        let signer = KeyPairSigner(alice)
        let items = [["p", bob.publicKey], ["word", "spoilers"], ["t", "politics"]]

        let content = try await NIP51.encryptPrivateItems(items, signer: signer)

        #expect(!content.contains("?iv="))
        #expect(!content.contains("spoilers"))
        #expect(try await NIP51.decryptPrivateItems(from: content, signer: signer) == items)
    }

    @Test("No private items means an empty content, and an empty content means no items")
    func emptyPrivateItems() async throws {
        let signer = CountingSigner(alice)
        #expect(try await NIP51.encryptPrivateItems([], signer: signer).isEmpty)
        #expect(try await NIP51.decryptPrivateItems(from: "", signer: signer).isEmpty)
        #expect(await signer.encryptions == 0)
        #expect(await signer.decryptions == 0)
    }

    @Test("Private items written with NIP-04 by an older client are still read")
    func legacyPrivateItemsAreRead() async throws {
        let items = [["p", carol.publicKey]]
        let json = String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        let legacy = try alice.encrypt(message: json, to: alice.publicKey)

        #expect(try await NIP51.decryptPrivateItems(from: legacy, signer: KeyPairSigner(alice)) == items)
    }

    @Test("Somebody else's private items cannot be read")
    func foreignPrivateItemsAreUnreadable() async throws {
        let content = try await NIP51.encryptPrivateItems([["p", carol.publicKey]], signer: KeyPairSigner(alice))
        await #expect(throws: (any Error).self) {
            try await NIP51.decryptPrivateItems(from: content, signer: KeyPairSigner(bob))
        }
    }
}
