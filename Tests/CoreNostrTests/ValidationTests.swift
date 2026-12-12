import Testing
import Foundation
@testable import CoreNostr

@Suite("Validation: Comprehensive validation and ergonomics")
struct ValidationTests {
    
    // MARK: - Hex Validation Tests
    
    @Test("Hex string validation with specific lengths")
    func testHexValidation() {
        // Valid 64-char hex (public key, event ID)
        let validPubkey = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        #expect(Validation.isValidHex(validPubkey, length: 64))
        
        // Valid 128-char hex (signature)
        let validSig = validPubkey + validPubkey
        #expect(Validation.isValidHex(validSig, length: 128))
        
        // Invalid length
        #expect(!Validation.isValidHex("abc123", length: 64))
        
        // Invalid characters
        #expect(!Validation.isValidHex("xyz0000000000000000000000000000000000000000000000000000000000000", length: 64))
        
        // Case insensitive
        let upperHex = "3BF0C63FCB93463407AF97A5E5EE64FA883D107EF9E558472C4EB9AAAEFA459D"
        #expect(Validation.isValidHex(upperHex, length: 64))
    }

    @Test("Hex validation accepts ASCII digits only", arguments: [
        // A digit carrying combining marks: one character, several bytes.
        String(repeating: "0\u{0301}", count: 64),
        // Full-width digits and letters.
        String(repeating: "\u{FF10}", count: 64),
        String(repeating: "\u{FF21}", count: 64),
        // Arabic-Indic digits.
        String(repeating: "\u{0661}", count: 64),
        // Signs and whitespace, which integer parsing tolerates.
        "+" + String(repeating: "a", count: 63),
        " " + String(repeating: "a", count: 63),
        String(repeating: "a", count: 63) + "\n"
    ])
    func testHexValidationRejectsLookalikes(candidate: String) {
        #expect(candidate.count == 64)

        #expect(!Validation.isValidHex(candidate, length: 64))
        #expect(!Validation.isValidPublicKey(candidate))
        #expect(!Validation.isValidPrivateKey(candidate))
        #expect(!Validation.isValidEventId(candidate))
        #expect(!Validation.isValidSignature(candidate + candidate))
        #expect(!NostrCrypto.isValidEventId(candidate))
        #expect(!NostrCrypto.isValidPublicKey(candidate))
        #expect(!NostrCrypto.isValidPrivateKey(candidate))
        #expect(!NostrCrypto.isValidSignature(candidate + candidate))
    }

    @Test("Hex decoding accepts hex digits only", arguments: ["+f", "-0", "+a+b", "0x", "f\u{0301}0\u{0301}"])
    func testHexDecodingRejectsNonDigits(candidate: String) {
        #expect(Data(hex: candidate) == nil)
    }

    @Test("Hex decoding still reads mixed case and ignores spaces")
    func testHexDecoding() {
        #expect(Data(hex: "00ff10") == Data([0x00, 0xff, 0x10]))
        #expect(Data(hex: "AbCd") == Data([0xab, 0xcd]))
        #expect(Data(hex: "de ad be ef") == Data([0xde, 0xad, 0xbe, 0xef]))
        #expect(Data(hex: "") == Data())
        #expect(Data(hex: "abc") == nil)
    }

    @Test("Hex validation throws appropriate errors")
    func testHexValidationThrows() throws {
        // Too short
        #expect(throws: NostrError.self) {
            try Validation.validateHex("abc", length: 64, field: "pubkey")
        }
        
        // Invalid characters
        #expect(throws: NostrError.self) {
            try Validation.validateHex("ghijklmnop", length: 10, field: "test")
        }
    }
    
    // MARK: - Timestamp Validation Tests
    
    @Test("Timestamp validation with skew limits")
    func testTimestampValidation() {
        let now = Int64(Date().timeIntervalSince1970)
        
        // Current timestamp should be valid
        #expect(Validation.isValidTimestamp(now))
        
        // 5 minutes in future should be valid (within 15 min default)
        let fiveMinFuture = now + 300
        #expect(Validation.isValidTimestamp(fiveMinFuture))
        
        // 20 minutes in future should be invalid
        let twentyMinFuture = now + 1200
        #expect(!Validation.isValidTimestamp(twentyMinFuture))
        
        // 6 months ago should be valid (within 1 year default)
        let sixMonthsAgo = now - (180 * 24 * 60 * 60)
        #expect(Validation.isValidTimestamp(sixMonthsAgo))
        
        // 2 years ago should be invalid
        let twoYearsAgo = now - (2 * 365 * 24 * 60 * 60)
        #expect(!Validation.isValidTimestamp(twoYearsAgo))
        
        // Custom skew limits
        #expect(Validation.isValidTimestamp(now + 30, maxFutureSkew: 60))
        #expect(!Validation.isValidTimestamp(now + 90, maxFutureSkew: 60))
    }
    
    @Test("Timestamp validation throws with details")
    func testTimestampValidationThrows() throws {
        let now = Int64(Date().timeIntervalSince1970)
        
        // Too far in future
        let farFuture = now + 10000
        #expect(throws: NostrError.self) {
            try Validation.validateTimestamp(farFuture)
        }
        
        // Too far in past
        let farPast = now - (2 * 365 * 24 * 60 * 60)
        #expect(throws: NostrError.self) {
            try Validation.validateTimestamp(farPast)
        }
    }
    
    // MARK: - Tag Schema Validation Tests
    
    @Test("Tag schema validation for common tags")
    func testCommonTagValidation() throws {
        // Valid e tag
        let validEventId = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        try Validation.validateTagSchema(tags: [["e", validEventId]], for: 1)
        
        // Valid e tag with relay
        try Validation.validateTagSchema(tags: [["e", validEventId, "wss://relay.example.com"]], for: 1)
        
        // Valid e tag with relay and marker
        try Validation.validateTagSchema(tags: [["e", validEventId, "wss://relay.example.com", "reply"]], for: 1)
        
        // Invalid e tag (bad event ID)
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["e", "not-valid"]], for: 1)
        }
        
        // Invalid e tag marker
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["e", validEventId, "", "invalid-marker"]], for: 1)
        }
        
        // Valid p tag
        let validPubkey = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        try Validation.validateTagSchema(tags: [["p", validPubkey]], for: 1)
        
        // Invalid p tag (bad pubkey)
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["p", "invalid"]], for: 1)
        }
        
        // Empty tag
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [[]], for: 1)
        }
    }
    
    @Test("Tag schema validation for kind-specific requirements")
    func testKindSpecificTagValidation() throws {
        let validPubkey = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        
        // Kind 4 (DM) must have exactly one p tag
        try Validation.validateTagSchema(tags: [["p", validPubkey]], for: 4)
        
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [], for: 4)
        }
        
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["p", validPubkey], ["p", validPubkey]], for: 4)
        }
        
        // Parameterized replaceable (30000-39999) must have d tag
        try Validation.validateTagSchema(tags: [["d", "identifier"]], for: 30023)
        
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [], for: 30023)
        }
    }
    
    @Test("Complex tag validation scenarios")
    func testComplexTagValidation() throws {
        // Delegation tag
        let validPubkey = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        try Validation.validateTagSchema(
            tags: [["delegation", validPubkey, "kind=1", "sig123"]],
            for: 1
        )
        
        // Invalid delegation (missing fields)
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(
                tags: [["delegation", validPubkey]],
                for: 1
            )
        }
        
        // Nonce tag for PoW
        try Validation.validateTagSchema(
            tags: [["nonce", "12345", "16"]],
            for: 1
        )
        
        // Invalid nonce (missing difficulty)
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(
                tags: [["nonce", "12345"]],
                for: 1
            )
        }
        
        // Address tag (a tag)
        try Validation.validateTagSchema(
            tags: [["a", "30023:author-pubkey:d-tag-value"]],
            for: 1
        )
        
        // Invalid address format
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(
                tags: [["a", "invalid-format"]],
                for: 1
            )
        }
    }
    
    // MARK: - URL Validation Tests
    
    @Test("Relay URL validation")
    func testRelayURLValidation() {
        // Valid URLs
        #expect(Validation.isValidRelayURL("wss://relay.example.com"))
        #expect(Validation.isValidRelayURL("ws://localhost:8080"))
        #expect(Validation.isValidRelayURL("wss://relay.nostr.band/path"))
        
        // Invalid URLs
        #expect(!Validation.isValidRelayURL("https://example.com"))
        #expect(!Validation.isValidRelayURL("http://example.com"))
        #expect(!Validation.isValidRelayURL("not-a-url"))
        #expect(!Validation.isValidRelayURL(""))
        
        // Throws on invalid
        #expect(throws: NostrError.self) {
            try Validation.validateRelayURL("https://example.com")
        }
    }

    @Test("A relay URL names a host", arguments: ["wss://", "ws://", "wss:", "wss:relay.example.com", "wss:///path", "wss://?x=1", "wss://:443"])
    func relayURLWithoutHost(url: String) {
        #expect(!Validation.isValidRelayURL(url))
        #expect(throws: NostrError.self) {
            try Validation.validateRelayURL(url)
        }
    }

    @Test("The scheme of a relay URL may be written in any case, and the host may be an address", arguments: [
        "WSS://relay.example.com", "wss://127.0.0.1:7777", "ws://[::1]:7777", "wss://relay.example.com:443/sub/path?x=1"
    ])
    func relayURLForms(url: String) {
        #expect(Validation.isValidRelayURL(url))
    }
    
    // MARK: - Event Validation Tests
    
    @Test("Complete event validation")
    func testCompleteEventValidation() throws {
        // Valid event
        let validEvent = NostrEvent(
            pubkey: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            createdAt: Date(),
            kind: 1,
            tags: [["t", "nostr"]],
            content: "Hello, Nostr!"
        )
        
        try Validation.validateNostrEvent(validEvent)
        
        // Invalid pubkey
        let invalidPubkey = NostrEvent(
            pubkey: "invalid",
            createdAt: Date(),
            kind: 1,
            tags: [],
            content: "Test"
        )
        
        #expect(throws: NostrError.self) {
            try Validation.validateNostrEvent(invalidPubkey)
        }
        
        // Invalid timestamp (too far future)
        let futureEvent = NostrEvent(
            pubkey: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            createdAt: Date().addingTimeInterval(3600), // 1 hour future
            kind: 1,
            tags: [],
            content: "Future"
        )
        
        #expect(throws: NostrError.self) {
            try Validation.validateNostrEvent(futureEvent)
        }
        
        // Content too large
        let largeContent = String(repeating: "x", count: 300 * 1024) // 300KB
        let largeEvent = NostrEvent(
            pubkey: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            createdAt: Date(),
            kind: 1,
            tags: [],
            content: largeContent
        )
        
        #expect(throws: NostrError.self) {
            try Validation.validateNostrEvent(largeEvent)
        }
    }
    
    // MARK: - EventBuilder Tests
    
    @Test("EventBuilder text note creation")
    func testEventBuilderTextNote() throws {
        let keyPair = try KeyPair.generate()
        
        let event = try EventBuilder.text("Hello, Nostr!")
            .hashtag("nostr")
            .hashtag("test")
            .build(with: keyPair)
        
        #expect(event.kind == 1)
        #expect(event.content == "Hello, Nostr!")
        #expect(event.tags.contains { $0 == ["t", "nostr"] })
        #expect(event.tags.contains { $0 == ["t", "test"] })
        #expect(!event.sig.isEmpty)
        #expect(!event.id.isEmpty)
    }
    
    @Test("EventBuilder reply chain")
    func testEventBuilderReplyChain() throws {
        let keyPair = try KeyPair.generate()
        let rootId = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        let replyId = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        
        let event = try EventBuilder.text("This is a reply")
            .root(rootId, relay: "wss://relay.example.com")
            .reply(to: replyId)
            .build(with: keyPair)
        
        #expect(event.kind == 1)
        #expect(event.tags.contains { tag in
            tag.count >= 4 && tag[0] == "e" && tag[1] == rootId && tag[3] == "root"
        })
        #expect(event.tags.contains { tag in
            tag.count >= 4 && tag[0] == "e" && tag[1] == replyId && tag[3] == "reply"
        })
    }
    
    @Test("EventBuilder metadata creation")
    func testEventBuilderMetadata() throws {
        let keyPair = try KeyPair.generate()
        
        let event = try EventBuilder.metadata(
            name: "Test User",
            about: "Testing Nostr",
            picture: "https://example.com/pic.jpg",
            nip05: "test@example.com"
        ).build(with: keyPair)
        
        #expect(event.kind == 0)
        
        let metadata = try JSONSerialization.jsonObject(with: Data(event.content.utf8)) as? [String: String]
        #expect(metadata?["name"] == "Test User")
        #expect(metadata?["about"] == "Testing Nostr")
        #expect(metadata?["picture"] == "https://example.com/pic.jpg")
        #expect(metadata?["nip05"] == "test@example.com")
    }
    
    @Test("EventBuilder article creation")
    func testEventBuilderArticle() throws {
        let keyPair = try KeyPair.generate()
        
        let event = try EventBuilder.article(
            identifier: "my-article",
            title: "Test Article",
            content: "# Article Content\n\nThis is the content.",
            summary: "A test article",
            image: "https://example.com/header.jpg"
        ).build(with: keyPair)
        
        #expect(event.kind == 30023)
        #expect(event.tags.contains { $0 == ["d", "my-article"] })
        #expect(event.tags.contains { $0 == ["title", "Test Article"] })
        #expect(event.tags.contains { $0 == ["summary", "A test article"] })
        #expect(event.tags.contains { $0 == ["image", "https://example.com/header.jpg"] })
    }
    
    @Test("EventBuilder validation during build")
    func testEventBuilderValidation() throws {
        let invalidPubkey = "not-valid"
        
        #expect(throws: NostrError.self) {
            _ = try EventBuilder.text("Test").buildUnsigned(pubkey: invalidPubkey)
        }
    }
    
    // MARK: - FilterBuilder Tests
    
    @Test("FilterBuilder basic usage")
    func testFilterBuilderBasic() {
        let filter = FilterBuilder()
            .kinds([1, 6, 7])
            .author("79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")
            .limit(50)
            .build()
        
        #expect(filter.kinds == [1, 6, 7])
        #expect(filter.authors == ["79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"])
        #expect(filter.limit == 50)
    }
    
    @Test("FilterBuilder time filtering")
    func testFilterBuilderTimeFiltering() throws {
        let now = Date()
        let yesterday = now.addingTimeInterval(-86400)
        let tomorrow = now.addingTimeInterval(86400)
        
        let filter = FilterBuilder()
            .between(yesterday, and: tomorrow)
            .build()
        
        #expect(filter.since == Int64(yesterday.timeIntervalSince1970))
        #expect(filter.until == Int64(tomorrow.timeIntervalSince1970))
        
        // Last hours helper
        let recentFilter = FilterBuilder()
            .lastHours(24)
            .build()
        
        let since = try #require(recentFilter.since)
        let timeDiff = Date().timeIntervalSince1970 - Double(since)
        #expect(timeDiff < 86401 && timeDiff > 86399) // Allow 1 second tolerance
    }
    
    @Test("FilterBuilder convenience methods")
    func testFilterBuilderConvenience() {
        // Text notes filter
        let textFilter = FilterBuilder().textNotes().build()
        #expect(textFilter.kinds == [1])
        
        // Direct messages filter
        let dmFilter = FilterBuilder().directMessages().build()
        #expect(dmFilter.kinds == [4])
        
        // Articles filter
        let articleFilter = FilterBuilder().articles().build()
        #expect(articleFilter.kinds == [30023])
    }
    
    @Test("FilterBuilder static factories")
    func testFilterBuilderFactories() {
        let pubkey = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        
        // User posts
        let postsFilter = FilterBuilder.userPosts(pubkey).build()
        #expect(postsFilter.authors == [pubkey])
        #expect(postsFilter.kinds == [1, 6, 7])
        #expect(postsFilter.limit == 20)
        
        // User profile
        let profileFilter = FilterBuilder.userProfile(pubkey).build()
        #expect(profileFilter.authors == [pubkey])
        #expect(profileFilter.kinds == [0])
        #expect(profileFilter.limit == 1)
        
        // Replies
        let eventId = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        let repliesFilter = FilterBuilder.replies(to: eventId).build()
        #expect(repliesFilter.kinds == [1])
        #expect(repliesFilter.e == [eventId])
        #expect(repliesFilter.limit == 50)
        
        // Global feed
        let globalFilter = FilterBuilder.globalFeed().build()
        #expect(globalFilter.kinds == [1])
        #expect(globalFilter.limit == 100)
    }
    
    @Test("Filter fluent API extension")
    func testFilterFluentAPI() {
        let baseFilter = Filter(kinds: [1])
        
        let enhancedFilter = baseFilter.fluent
            .author("79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")
            .lastHours(1)
            .limit(10)
            .build()
        
        #expect(enhancedFilter.kinds == [1])
        #expect(enhancedFilter.authors?.count == 1)
        #expect(enhancedFilter.since != nil)
        #expect(enhancedFilter.limit == 10)
    }
    
    @Test("Filter build closure syntax")
    func testFilterBuildClosure() {
        let filter = Filter.build { builder in
            builder
                .textNotes()
                .lastDays(7)
                .limit(100)
        }
        
        #expect(filter.kinds == [1])
        #expect(filter.since != nil)
        #expect(filter.limit == 100)
    }

    // MARK: - Verifying is not validating

    /// Signed events of the kinds and shapes other clients publish, which
    /// this library's own rules for composing events do not all allow.
    static let unusualButAuthentic: [(label: String, kind: Int, age: TimeInterval, tags: [[String]])] = {
        let id = String(repeating: "ab", count: 32)
        let key = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        return [
            ("a note from three years ago", 1, 3 * 365 * 86_400, []),
            ("a reply that names the author without a marker (NIP-10)", 1, 0, [["e", id, "wss://relay.example.com", "", key]]),
            ("a comment, with the author after the relay (NIP-22)", 1111, 0, [["e", id, "wss://relay.example.com", key]]),
            ("a report, with its type after the id (NIP-56)", 1984, 0, [["e", id, "spam"], ["p", key, "spam"]]),
            ("a group's admins, with roles (NIP-29)", 39001, 0, [["d", "group"], ["p", key, "ceo"]]),
            ("an addressable event without a d tag", 30023, 0, []),
            ("a reference to a replaceable event", 1, 0, [["a", "10002:\(key):"]]),
            ("an old direct message to two keys", 4, 0, [["p", key], ["p", key]])
        ]
    }()

    @Test(
        "An authentic event verifies whatever its age, kind or tags",
        arguments: unusualButAuthentic.indices
    )
    func testVerificationIsOnlyCryptographic(index: Int) throws {
        let sample = Self.unusualButAuthentic[index]
        let keyPair = try KeyPair.generate()
        let event = try keyPair.signEvent(NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date().addingTimeInterval(-sample.age),
            kind: sample.kind,
            tags: sample.tags,
            content: sample.label
        ))

        // Who wrote an event does not depend on when, or on whether this
        // library would have written it that way.
        #expect(try CoreNostr.verifyEvent(event), "\(sample.label)")
        #expect(try KeyPair.verifyEvent(event))
    }

    @Test("Verification still refuses an event that was altered")
    func testVerificationRefusesAlteredEvents() throws {
        let keyPair = try KeyPair.generate()
        let event = try keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, kind: 1, content: "as written"))
        let altered = try NostrEvent(
            id: event.id,
            pubkey: event.pubkey,
            createdAt: event.createdAt,
            kind: event.kind,
            tags: event.tags,
            content: "as altered",
            sig: event.sig
        )
        let stranger = try KeyPair.generate()
        let unsigned = NostrEvent(pubkey: stranger.publicKey, kind: 1, content: "as written")
        let misattributed = try NostrEvent(
            id: unsigned.calculateId(),
            pubkey: unsigned.pubkey,
            createdAt: unsigned.createdAt,
            kind: unsigned.kind,
            tags: unsigned.tags,
            content: unsigned.content,
            sig: event.sig
        )

        #expect(throws: NostrError.self) { try CoreNostr.verifyEvent(altered) }
        #expect(try CoreNostr.verifyEvent(misattributed) == false)
    }

    // MARK: - Tag layouts

    @Test("Tag layouts that other NIPs define are not refused when composing")
    func testTagLayoutsOfOtherKinds() throws {
        let id = String(repeating: "ab", count: 32)
        let key = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"

        // NIP-10: an empty marker, so that the author can follow it.
        try Validation.validateTagSchema(tags: [["e", id, "", "", key]], for: 1)
        try Validation.validateTagSchema(tags: [["e", id, "wss://relay.example.com", "root", key]], for: 1)
        // NIP-22 and NIP-25: the author where a note has its marker.
        try Validation.validateTagSchema(tags: [["e", id, "wss://relay.example.com", key]], for: 1111)
        try Validation.validateTagSchema(tags: [["e", id, "wss://relay.example.com", key]], for: 7)
        // NIP-56: the report type where a note has a relay.
        try Validation.validateTagSchema(tags: [["e", id, "spam"], ["p", key, "impersonation"]], for: 1984)
        // NIP-29: a role where a note has a relay.
        try Validation.validateTagSchema(tags: [["d", "group"], ["p", key, "moderator"]], for: 39001)
        // A coordinate with an empty identifier, and one whose identifier
        // has colons in it.
        try Validation.validateTagSchema(tags: [["a", "10002:\(key):"]], for: 1)
        try Validation.validateTagSchema(tags: [["a", "30023:\(key):2026:12:01"]], for: 1)
    }

    @Test("What is known about a kind's tags is still enforced")
    func testKnownTagLayoutsAreEnforced() {
        let id = String(repeating: "ab", count: 32)
        let key = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"

        // A marker that is none of NIP-10's.
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["e", id, "", "quote"]], for: 1)
        }
        // A pet name where the relay belongs, in a follow list.
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["p", key, "alice"]], for: 3)
        }
        #expect(throws: NostrError.self) {
            try Validation.validateTagSchema(tags: [["e", id, "https://not-a-relay.example.com"]], for: 1)
        }
        // Coordinates missing a part.
        for coordinate in ["30023", "30023:\(key)", ":\(key):article", "30023::article"] {
            #expect(throws: NostrError.self, "\(coordinate)") {
                try Validation.validateTagSchema(tags: [["a", coordinate]], for: 1)
            }
        }
    }

    // MARK: - Kind ranges

    @Test(
        "Kinds are classed as NIP-01 classes them",
        arguments: [
            (0, Validation.EventKindRange.replaceable),
            (1, .regular),
            (2, .regular),
            (3, .replaceable),
            (4, .regular),
            (7, .regular),
            (44, .regular),
            (45, .unknown),
            (999, .unknown),
            (1000, .regular),
            (1984, .regular),
            (9999, .regular),
            (10000, .replaceable),
            (10002, .replaceable),
            (19999, .replaceable),
            (20000, .ephemeral),
            (24133, .ephemeral),
            (29999, .ephemeral),
            (30000, .parameterizedReplaceable),
            (30023, .parameterizedReplaceable),
            (39999, .parameterizedReplaceable),
            (40000, .unknown),
            (-1, .unknown)
        ]
    )
    func testEventKindRange(kind: Int, expected: Validation.EventKindRange) {
        #expect(Validation.eventKindRange(kind) == expected)
    }
}
