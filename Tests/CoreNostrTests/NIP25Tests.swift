//
//  NIP25Tests.swift
//  CoreNostrTests
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Testing
import Foundation
@testable import CoreNostr

@Suite("NIP-25: Reactions")
struct NIP25Tests {
    let keyPair: KeyPair
    let eventId = "a3d15b5a5e8b7b5c3f1d2e4a6b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6"
    let eventPubkey = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
    
    init() throws {
        // Create a test key pair with a known private key
        let privateKeyHex = "0000000000000000000000000000000000000000000000000000000000000001"
        self.keyPair = try KeyPair(privateKey: privateKeyHex)
    }
    
    @Test("Parse reaction content types")
    func testReactionContentParsing() {
        #expect(ReactionContent(from: "+") == .plus)
        #expect(ReactionContent(from: "-") == .minus)
        #expect(ReactionContent(from: "👍") == .emoji("👍"))
        #expect(ReactionContent(from: "❤️") == .emoji("❤️"))
        #expect(ReactionContent(from: ":heart:") == .customEmoji(shortcode: "heart"))
        #expect(ReactionContent(from: ":custom_emoji:") == .customEmoji(shortcode: "custom_emoji"))
        #expect(ReactionContent(from: "random text") == .emoji("random text"))
    }
    
    @Test("Reaction content string representation")
    func testReactionContentString() {
        #expect(ReactionContent.plus.content == "+")
        #expect(ReactionContent.minus.content == "-")
        #expect(ReactionContent.emoji("👍").content == "👍")
        #expect(ReactionContent.customEmoji(shortcode: "heart").content == ":heart:")
    }
    
    @Test("Reaction interpretation flags")
    func testReactionInterpretation() {
        #expect(ReactionContent.plus.isLike == true)
        #expect(ReactionContent.plus.isDislike == false)
        #expect(ReactionContent.minus.isLike == false)
        #expect(ReactionContent.minus.isDislike == true)
        #expect(ReactionContent.emoji("👍").isLike == false)
        #expect(ReactionContent.emoji("👍").isDislike == false)
    }
    
    @Test("Create simple reaction event")
    func testCreateSimpleReaction() throws {
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            reaction: .plus,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.reaction.rawValue)
        #expect(event.content == "+")
        
        // Verify tags
        let eTags = event.tags.filter { $0[0] == "e" }
        let pTags = event.tags.filter { $0[0] == "p" }
        
        #expect(eTags.count == 1)
        #expect(eTags[0][1] == eventId)
        #expect(pTags.count == 1)
        #expect(pTags[0][1] == eventPubkey)
    }
    
    @Test("Create reaction with event kind")
    func testCreateReactionWithKind() throws {
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            eventKind: .textNote,
            reaction: .minus,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.reaction.rawValue)
        #expect(event.content == "-")
        
        // Verify kind tag
        let kTags = event.tags.filter { $0[0] == "k" }
        #expect(kTags.count == 1)
        #expect(kTags[0][1] == "1") // textNote kind = 1
    }
    
    @Test("Create emoji reaction")
    func testCreateEmojiReaction() throws {
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            reaction: .emoji("🚀"),
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.reaction.rawValue)
        #expect(event.content == "🚀")
    }
    
    @Test("Create custom emoji reaction")
    func testCreateCustomEmojiReaction() throws {
        let emojiURL = try #require(URL(string: "https://example.com/emoji/custom.png"))
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            reaction: .customEmoji(shortcode: "custom"),
            customEmojiURL: emojiURL,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.reaction.rawValue)
        #expect(event.content == ":custom:")
        
        // Verify emoji tag
        let emojiTags = event.tags.filter { $0[0] == "emoji" }
        #expect(emojiTags.count == 1)
        #expect(emojiTags[0][1] == "custom")
        #expect(emojiTags[0][2] == emojiURL.absoluteString)
    }
    
    @Test("Create reaction with relay hint")
    func testCreateReactionWithRelayHint() throws {
        let relayHint = "wss://relay.example.com"
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            eventKind: .textNote,
            reaction: .plus,
            relayHint: relayHint,
            keyPair: keyPair
        )
        
        // The tags of NIP-25's own example: relay and author as hints in `e`, relay in `p`.
        #expect(event.tags == [
            ["e", eventId, relayHint, eventPubkey],
            ["p", eventPubkey, relayHint],
            ["k", "1"]
        ])
    }

    @Test("Without a relay hint the author is still named in the e tag")
    func testCreateReactionWithoutRelayHint() throws {
        let event = try CoreNostr.createReaction(to: eventId, eventPubkey: eventPubkey, reaction: .plus, keyPair: keyPair)

        #expect(event.tags == [["e", eventId, "", eventPubkey], ["p", eventPubkey]])
    }

    @Test("A reaction to an addressable event carries its address as well")
    func testCreateReactionToAddressableEvent() throws {
        let coordinate = "30023:\(eventPubkey):article"
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            eventCoordinate: coordinate,
            eventKind: .longFormContent,
            reaction: .plus,
            relayHint: "wss://relay.example.com",
            keyPair: keyPair
        )

        #expect(event.tags == [
            ["e", eventId, "wss://relay.example.com", eventPubkey],
            ["a", coordinate, "wss://relay.example.com", eventPubkey],
            ["p", eventPubkey, "wss://relay.example.com"],
            ["k", "30023"]
        ])

        let reaction = try #require(event.parseReaction())
        #expect(reaction.eventCoordinate == coordinate)
        #expect(reaction.eventKind == .longFormContent)
    }
    
    @Test("Create website reaction")
    func testCreateWebsiteReaction() throws {
        let url = try #require(URL(string: "https://example.com/page"))
        let event = try CoreNostr.createWebsiteReaction(
            to: url,
            reaction: .plus,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.websiteReaction.rawValue)
        #expect(event.content == "+")
        
        // The page is named as NIP-73 names external content
        #expect(event.tags == [["k", "web"], ["i", "https://example.com/page"]])
    }
    
    @Test("Parse reaction event")
    func testParseReaction() throws {
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            eventKind: .textNote,
            reaction: .plus,
            relayHint: "wss://relay.example.com",
            keyPair: keyPair
        )
        
        let reaction = event.parseReaction()
        #expect(reaction != nil)
        #expect(reaction?.eventId == eventId)
        #expect(reaction?.eventPubkey == eventPubkey)
        #expect(reaction?.eventKind == .textNote)
        #expect(reaction?.reaction == .plus)
        #expect(reaction?.relayHint == "wss://relay.example.com")
    }
    
    @Test("Parse custom emoji reaction")
    func testParseCustomEmojiReaction() throws {
        let emojiURL = try #require(URL(string: "https://example.com/emoji/heart.png"))
        let event = try CoreNostr.createReaction(
            to: eventId,
            eventPubkey: eventPubkey,
            reaction: .customEmoji(shortcode: "heart"),
            customEmojiURL: emojiURL,
            keyPair: keyPair
        )
        
        let reaction = event.parseReaction()
        #expect(reaction != nil)
        #expect(reaction?.reaction == .customEmoji(shortcode: "heart"))
        #expect(reaction?.customEmojiURL == emojiURL)
    }
    
    @Test("Parse website reaction")
    func testParseWebsiteReaction() throws {
        let url = try #require(URL(string: "https://example.com/page"))
        let event = try CoreNostr.createWebsiteReaction(
            to: url,
            reaction: .emoji("👍"),
            keyPair: keyPair
        )
        
        let reaction = event.parseWebsiteReaction()
        #expect(reaction != nil)
        #expect(reaction?.url.absoluteString == "https://example.com/page")
        #expect(reaction?.reaction == .emoji("👍"))
    }
    
    @Test("URL normalization")
    func testURLNormalization() throws {
        // Test trailing slash removal
        let url1 = try #require(URL(string: "https://example.com/page/"))
        let event1 = try CoreNostr.createWebsiteReaction(
            to: url1,
            reaction: .plus,
            keyPair: keyPair
        )
        let iTag1 = event1.tags.first { $0[0] == "i" }
        #expect(iTag1?[1] == "https://example.com/page")
        
        // Test fragment removal
        let url2 = try #require(URL(string: "https://example.com/page#section"))
        let event2 = try CoreNostr.createWebsiteReaction(
            to: url2,
            reaction: .plus,
            keyPair: keyPair
        )
        let iTag2 = event2.tags.first { $0[0] == "i" }
        #expect(iTag2?[1] == "https://example.com/page")
        
        // Test case normalization
        let url3 = try #require(URL(string: "HTTPS://EXAMPLE.COM/page"))
        let event3 = try CoreNostr.createWebsiteReaction(
            to: url3,
            reaction: .plus,
            keyPair: keyPair
        )
        let iTag3 = event3.tags.first { $0[0] == "i" }
        #expect(iTag3?[1] == "https://example.com/page")
    }
    
    @Test("Invalid reaction parsing returns nil")
    func testInvalidReactionParsing() throws {
        // Create an event without required tags
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: [], // Missing required e and p tags
            content: "+"
        )
        
        let reaction = event.parseReaction()
        #expect(reaction == nil)
    }
    
    @Test("Non-reaction event returns nil when parsing")
    func testNonReactionEventParsing() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.textNote.rawValue,
            tags: [["e", eventId], ["p", eventPubkey]],
            content: "This is not a reaction"
        )
        
        let reaction = event.parseReaction()
        let websiteReaction = event.parseWebsiteReaction()
        #expect(reaction == nil)
        #expect(websiteReaction == nil)
    }

    // MARK: - Website URLs

    @Test("Reacting to a URL with no scheme does not crash", arguments: [
        "example.com/",
        "example.com/path/",
        "/just/a/path/",
        "//example.com/"
    ])
    func testWebsiteReactionToSchemelessURL(address: String) throws {
        let url = try #require(URL(string: address))

        // Nothing a browser could be sent to: refused, and without a crash.
        #expect(throws: NostrError.self) {
            try CoreNostr.createWebsiteReaction(to: url, reaction: .plus, keyPair: keyPair)
        }
    }

    @Test("What is no web address is no page to react to", arguments: [
        "ftp://example.com/file", "mailto:bob@example.com", "nostr:npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg", "https:///path"
    ])
    func testWebsiteReactionToOtherSchemes(address: String) throws {
        let url = try #require(URL(string: address))

        #expect(throws: NostrError.self) {
            try CoreNostr.createWebsiteReaction(to: url, reaction: .plus, keyPair: keyPair)
        }
    }

    @Test("A website reaction written with an r tag, as this library used to, is still read")
    func testLegacyWebsiteReaction() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.websiteReaction.rawValue,
            tags: [["r", "https://example.com/page"]],
            content: "+"
        )

        #expect(event.parseWebsiteReaction()?.url.absoluteString == "https://example.com/page")
    }

    @Test("The i tag counts before an r tag, and other external content is no page")
    func testWebsiteReactionTagPrecedence() throws {
        let both = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.websiteReaction.rawValue,
            tags: [["r", "https://example.com/old"], ["k", "web"], ["i", "https://example.com/new"]],
            content: "⭐"
        )
        #expect(both.parseWebsiteReaction()?.url.absoluteString == "https://example.com/new")

        // NIP-25's podcast example: external content, but not a page.
        let podcast = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.websiteReaction.rawValue,
            tags: [["k", "podcast:guid"], ["i", "podcast:guid:917393e3-1b1e-5cef-ace4-edaa54e1f810", "https://fountain.fm/show/QRT0l2EfrKXNGDlRrmjL"]],
            content: "+"
        )
        #expect(podcast.parseWebsiteReaction() == nil)
    }

    // MARK: - Reactions that say less than they should

    @Test("A reaction without a p tag is still a reaction")
    func testReactionWithoutAuthor() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: [["e", eventId]],
            content: "+"
        )

        let reaction = try #require(event.parseReaction())
        #expect(reaction.eventId == eventId)
        #expect(reaction.eventPubkey == nil)
        #expect(reaction.relayHint == nil)
        #expect(reaction.reaction == .plus)
    }

    @Test("Without a p tag the author is taken from the hint in the e tag")
    func testReactionAuthorFromHint() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: [["e", eventId, "", eventPubkey]],
            content: "+"
        )

        let reaction = try #require(event.parseReaction())
        #expect(reaction.eventPubkey == eventPubkey)
        #expect(reaction.relayHint == nil)
    }

    @Test("A p tag counts before the hint, and a hint that is no key is no author")
    func testReactionAuthorPrecedence() throws {
        let other = String(repeating: "cd", count: 32)
        let withBoth = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: [["e", eventId, "wss://relay.example.com", other], ["p", eventPubkey]],
            content: "+"
        )
        #expect(withBoth.parseReaction()?.eventPubkey == eventPubkey)
        #expect(withBoth.parseReaction()?.relayHint == "wss://relay.example.com")

        let withMarker = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.reaction.rawValue,
            tags: [["e", eventId, "", "reply"]],
            content: "+"
        )
        #expect(withMarker.parseReaction()?.eventPubkey == nil)
    }
}
