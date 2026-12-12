//
//  EventBuilderTests.swift
//  CoreNostrTests
//
//  The parts of EventBuilder that follow a NIP's tag layout: contacts (NIP-02),
//  reposts (NIP-18), and events of a kind the builder has no factory for.
//

import Testing
import Foundation
@testable import CoreNostr

@Suite("EventBuilder")
struct EventBuilderTests {
    private let keyPair: KeyPair
    private let other = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
    private let noteID = "45326f5d6962881b52ba562a2e5e0b43c90e6e3c5f30a1c7e305c6b99f5f1a5e"

    init() throws {
        keyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000001")
    }

    // MARK: - Contacts

    @Test("A petname without a relay stays in the petname's place")
    func petnameWithoutRelay() throws {
        let event = try EventBuilder.contactList()
            .contact(pubkey: other, petname: "alice")
            .build(with: keyPair)

        #expect(event.tags == [["p", other, "", "alice"]])
        #expect(try CoreNostr.verifyEvent(event))
    }

    @Test("A contact is written with what is known about it")
    func contactForms() throws {
        let event = try EventBuilder.contactList()
            .contact(pubkey: other)
            .contact(pubkey: other, relay: "wss://relay.example.com")
            .contact(pubkey: other, relay: "wss://relay.example.com", petname: "alice")
            .build(with: keyPair)

        #expect(event.kind == 3)
        #expect(event.tags == [
            ["p", other],
            ["p", other, "wss://relay.example.com"],
            ["p", other, "wss://relay.example.com", "alice"]
        ])
    }

    // MARK: - Reposts

    @Test("A repost by id names the relay's place and, where known, the author")
    func repostByID() throws {
        let bare = try EventBuilder.repost(eventId: noteID).build(with: keyPair)
        #expect(bare.kind == 6)
        #expect(bare.tags == [["e", noteID, ""]])

        let full = try EventBuilder.repost(eventId: noteID, relay: "wss://relay.example.com", author: other).build(with: keyPair)
        #expect(full.tags == [["e", noteID, "wss://relay.example.com"], ["p", other]])
        #expect(full.isRepost)
        #expect(full.repostedEventID == noteID)
    }

    @Test("A repost of a note carries the note, and names its author")
    func repostOfNote() throws {
        let author = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000002")
        let note = try EventBuilder.text("gm").build(with: author)

        let repost = try EventBuilder.repost(note, relay: "wss://relay.example.com").build(with: keyPair)

        #expect(repost.kind == 6)
        #expect(repost.tags == [["e", note.id, "wss://relay.example.com"], ["p", author.publicKey]])
        #expect(repost.repostedEvent?.id == note.id)
        #expect(repost.repostedEvent?.content == "gm")
        #expect(try CoreNostr.verifyEvent(repost))
    }

    @Test("A repost of anything but a note is a generic repost that says which kind")
    func repostOfArticle() throws {
        let author = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000002")
        let article = try EventBuilder.article(identifier: "on-relays", title: "On relays", content: "…").build(with: author)

        let repost = try EventBuilder.repost(article).build(with: keyPair)

        #expect(repost.kind == 16)
        #expect(repost.tags == [
            ["e", article.id, ""],
            ["p", author.publicKey],
            ["k", "30023"],
            ["a", "30023:\(author.publicKey):on-relays"]
        ])
    }

    // MARK: - Any kind

    @Test("An event of a kind without a factory can be built")
    func anyKind() throws {
        let moment = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 60).rounded(.down))
        let event = try EventBuilder(kind: 30078, content: #"{"theme":"dark"}"#)
            .tag(["d", "app-settings"])
            .timestamp(moment)
            .build(with: keyPair)

        #expect(event.kind == 30078)
        #expect(event.content == #"{"theme":"dark"}"#)
        #expect(event.tags == [["d", "app-settings"]])
        #expect(event.createdAt == Int64(moment.timeIntervalSince1970))
        #expect(try CoreNostr.verifyEvent(event))
    }

    @Test("The same event as a template, for a signer")
    func anyKindAsTemplate() async throws {
        let builder = EventBuilder(kind: 10_015).hashtag("Nostr").hashtag("#swift")

        let template = try builder.template()
        #expect(template.kind == 10_015)
        #expect(template.tags == [["t", "nostr"], ["t", "swift"]])

        let signed = try await builder.build(with: KeyPairSigner(keyPair))
        #expect(signed.pubkey == keyPair.publicKey)
        #expect(try CoreNostr.verifyEvent(signed))
    }
}
