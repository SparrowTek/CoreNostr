//
//  SocialEventTests.swift
//  CoreNostrTests
//
//  Reposts and quotes (NIP-18), comments (NIP-22), media metadata (NIP-92), HTTP and Blossom
//  authorization (NIP-98, BUD-01), custom emoji (NIP-30), content warnings (NIP-36), and
//  what NIP-01 says about an event from its kind.
//

import Testing
@testable import CoreNostr
import Foundation

private let relay = "wss://relay.example.com"

private func keys(_ number: Int) throws -> KeyPair {
    try KeyPair(privateKey: String(repeating: "0", count: 63) + String(number))
}

private func signed(_ keyPair: KeyPair, kind: Int, tags: [[String]] = [], content: String = "", at seconds: TimeInterval = 1_700_000_000) throws -> NostrEvent {
    try keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, createdAt: Date(timeIntervalSince1970: seconds), kind: kind, tags: tags, content: content))
}

// MARK: - NIP-01 classification

@Suite("Event classification")
struct EventClassificationTests {
    @Test("Kinds are sorted into replaceable, addressable and ephemeral by their number")
    func kindRanges() throws {
        let alice = try keys(1)
        #expect(try signed(alice, kind: 0).isReplaceable)
        #expect(try signed(alice, kind: 3).isReplaceable)
        #expect(try signed(alice, kind: 10002).isReplaceable)
        #expect(try !signed(alice, kind: 1).isReplaceable)
        #expect(try signed(alice, kind: 30023).isAddressable)
        #expect(try !signed(alice, kind: 30023).isReplaceable)
        #expect(try signed(alice, kind: 24133).isEphemeral)
        #expect(try !signed(alice, kind: 1).isEphemeral)
    }

    @Test("The address of an addressable event names its kind, author and d tag")
    func addressableCoordinate() throws {
        let alice = try keys(1)
        let article = try signed(alice, kind: 30023, tags: [["title", "T"], ["d", "my-article"]])
        #expect(article.identifier == "my-article")
        #expect(article.coordinate == "30023:\(alice.publicKey):my-article")
    }

    @Test("The address of a replaceable event ends in an empty identifier; other kinds have none")
    func replaceableCoordinate() throws {
        let alice = try keys(1)
        #expect(try signed(alice, kind: 10002).coordinate == "10002:\(alice.publicKey):")
        #expect(try signed(alice, kind: 1).coordinate == nil)
        #expect(try signed(alice, kind: 30000).coordinate == "30000:\(alice.publicKey):")
    }

    @Test("A lone dash tag marks a protected event")
    func protectedEvents() throws {
        let alice = try keys(1)
        #expect(try signed(alice, kind: 1, tags: [["-"]]).isProtected)
        #expect(try !signed(alice, kind: 1, tags: [["-", "x"], ["t", "-"]]).isProtected)
    }

    @Test("An event's JSON decodes back to the same event")
    func jsonRoundTrip() throws {
        let note = try signed(try keys(1), kind: 1, tags: [["r", "https://example.com/a/b"]], content: "slashes / and \"quotes\"")
        let json = try #require(note.jsonString)
        #expect(!json.contains("\\/"))
        let decoded = try JSONDecoder().decode(NostrEvent.self, from: Data(json.utf8))
        #expect(decoded.id == note.id)
        #expect(try KeyPair.verifyEvent(decoded))
    }
}

// MARK: - NIP-18

@Suite("NIP-18: Reposts and quotes")
struct NIP18Tests {
    private let alice: KeyPair
    private let bob: KeyPair

    init() throws {
        alice = try keys(1)
        bob = try keys(2)
    }

    @Test("A text note is reposted with kind 6, an e tag with a relay, a p tag, and the note as content")
    func repostOfANote() throws {
        let note = try signed(alice, kind: 1, content: "worth reading")
        let template = NIP18.repostTemplate(of: note, relayHint: relay)

        #expect(template.kind == 6)
        #expect(template.tags == [["e", note.id, relay], ["p", alice.publicKey]])
        let embedded = try JSONDecoder().decode(NostrEvent.self, from: Data(template.content.utf8))
        #expect(embedded.id == note.id)
        #expect(embedded.sig == note.sig)
    }

    @Test("The e tag of a repost has a third entry even when no relay is known")
    func repostWithoutRelayHint() throws {
        let note = try signed(alice, kind: 1)
        #expect(NIP18.repostTemplate(of: note).tags.first == ["e", note.id, ""])
    }

    @Test("Anything but a text note is reposted with kind 16 and a k tag")
    func genericRepost() throws {
        let picture = try signed(alice, kind: 20, content: "a picture")
        let template = NIP18.repostTemplate(of: picture, relayHint: relay)

        #expect(template.kind == 16)
        #expect(template.tags == [["e", picture.id, relay], ["p", alice.publicKey], ["k", "20"]])
    }

    @Test("A generic repost of an addressable event also names its address")
    func genericRepostOfAnArticle() throws {
        let article = try signed(alice, kind: 30023, tags: [["d", "slug"]], content: "# Title")
        let template = NIP18.repostTemplate(of: article, relayHint: relay)

        #expect(template.kind == 16)
        #expect(template.tags.contains(["k", "30023"]))
        #expect(template.tags.contains(["a", "30023:\(alice.publicKey):slug", relay]))
    }

    @Test("A protected event is reposted without its content")
    func repostOfAProtectedEvent() throws {
        let note = try signed(alice, kind: 1, tags: [["-"]], content: "only I publish this")
        #expect(NIP18.repostTemplate(of: note).content.isEmpty)
    }

    @Test("A repost gives back the event it carries when that event is what the tags say")
    func readingARepost() throws {
        let note = try signed(alice, kind: 1, content: "worth reading")
        let repost = try KeyPairSigner(bob).keyPairSign(NIP18.repostTemplate(of: note, relayHint: relay), bob)

        #expect(repost.isRepost)
        #expect(repost.repostedEventID == note.id)
        #expect(repost.repostedEventRelayHint == relay)
        #expect(repost.repostedEvent?.id == note.id)
    }

    @Test("A repost whose content is a forged event carries nothing")
    func forgedEmbeddedEventIsIgnored() throws {
        let note = try signed(alice, kind: 1, content: "what alice said")
        let forgedJSON = try #require(note.jsonString).replacingOccurrences(of: "what alice said", with: "what alice never said")
        let repost = try signed(bob, kind: 6, tags: [["e", note.id, relay], ["p", alice.publicKey]], content: forgedJSON)

        #expect(repost.repostedEventID == note.id)
        #expect(repost.repostedEvent == nil)
    }

    @Test("A repost whose content is another event than its e tag names carries nothing")
    func mismatchedEmbeddedEventIsIgnored() throws {
        let named = try signed(alice, kind: 1, content: "the one in the tag")
        let other = try signed(alice, kind: 1, content: "a different, valid note")
        let repost = try signed(bob, kind: 6, tags: [["e", named.id, relay]], content: try #require(other.jsonString))
        #expect(repost.repostedEvent == nil)
    }

    @Test("A kind 6 repost of something that is not a text note carries nothing")
    func kind6OnlyCarriesTextNotes() throws {
        let profile = try signed(alice, kind: 0, content: "{}")
        let repost = try signed(bob, kind: 6, tags: [["e", profile.id, relay]], content: try #require(profile.jsonString))
        #expect(repost.repostedEvent == nil)
    }

    @Test("A repost with an empty content names its target and carries nothing")
    func emptyRepost() throws {
        let id = String(repeating: "b", count: 64)
        let repost = try signed(bob, kind: 6, tags: [["e", id, ""]])
        #expect(repost.repostedEventID == id)
        #expect(repost.repostedEventRelayHint == nil)
        #expect(repost.repostedEvent == nil)
    }

    @Test("An ordinary note is not a repost")
    func notesAreNotReposts() throws {
        let note = try signed(alice, kind: 1, tags: [["e", String(repeating: "c", count: 64)]])
        #expect(!note.isRepost)
        #expect(note.repostedEventID == nil)
    }

    @Test("The quote tag is q, id, relay, author")
    func quoteTag() throws {
        let note = try signed(alice, kind: 1)
        #expect(NIP18.quoteTag(for: note, relayHint: relay) == ["q", note.id, relay, alice.publicKey])
        #expect(NIP18.quoteTag(for: note) == ["q", note.id, "", alice.publicKey])
    }

    @Test("The quote reference decodes to the quoted event, its author and its relay")
    func quoteReference() throws {
        let note = try signed(alice, kind: 1)
        let reference = try #require(NIP18.quoteReference(for: note, relayHints: [relay]))

        #expect(reference.hasPrefix("nostr:nevent1"))
        guard case .nevent(let nevent) = try Bech32Entity(from: String(reference.dropFirst("nostr:".count))) else {
            Issue.record("not an nevent")
            return
        }
        #expect(nevent.eventId == note.id)
        #expect(nevent.author == alice.publicKey)
        #expect(nevent.relays == [relay])
        #expect(nevent.kind == 1)
    }

    @Test("An addressable event is quoted by its address, which names no author beside it")
    func quoteTagOfAnAddressableEvent() throws {
        let article = try signed(alice, kind: 30023, tags: [["d", "on-relays"]])
        let address = "30023:\(alice.publicKey):on-relays"

        #expect(NIP18.quoteTag(for: article, relayHint: relay) == ["q", address, relay])
        #expect(NIP18.quoteTag(for: article) == ["q", address])

        // A note that carries the tag quotes the address, and no event id.
        let quoting = try signed(bob, kind: 1, tags: [NIP18.quoteTag(for: article)])
        #expect(quoting.quotedCoordinates == [address])
        #expect(quoting.quotedEventIDs.isEmpty)
    }

    @Test("The quote reference of an addressable event is its naddr, which outlives an edit")
    func quoteReferenceOfAnAddressableEvent() throws {
        let article = try signed(alice, kind: 30023, tags: [["d", "on-relays"]], content: "first")
        let edited = try signed(alice, kind: 30023, tags: [["d", "on-relays"]], content: "second")
        let reference = try #require(NIP18.quoteReference(for: article, relayHints: [relay]))

        #expect(reference.hasPrefix("nostr:naddr1"))
        #expect(reference == NIP18.quoteReference(for: edited, relayHints: [relay]))
        guard case .naddr(let naddr) = try Bech32Entity(from: String(reference.dropFirst("nostr:".count))) else {
            Issue.record("not an naddr")
            return
        }
        #expect(naddr.identifier == "on-relays")
        #expect(naddr.pubkey == alice.publicKey)
        #expect(naddr.kind == 30023)
        #expect(naddr.relays == [relay])
    }

    @Test("A replaceable event that is not addressable is quoted by id, like a note")
    func quoteOfAReplaceableEvent() throws {
        let profile = try signed(alice, kind: 0, content: "{}")

        let reference = try #require(NIP18.quoteReference(for: profile))

        #expect(NIP18.quoteTag(for: profile) == ["q", profile.id, "", alice.publicKey])
        #expect(reference.hasPrefix("nostr:nevent1"))
    }

    @Test("Quoted events are read from q tags and from references in the content, once each")
    func quotedEventIDs() throws {
        let first = try signed(alice, kind: 1, content: "first")
        let second = try signed(alice, kind: 1, content: "second")
        let reference = try #require(NIP18.quoteReference(for: first))
        let legacyReference = "nostr:" + (try second.id.note)

        let quoting = try signed(bob, kind: 1, tags: [NIP18.quoteTag(for: first)], content: "look \(reference) and \(legacyReference)")

        #expect(quoting.quotedEventIDs == [first.id, second.id])
    }

    @Test("A q tag that holds an address is a quoted address, not a quoted event id")
    func quotedCoordinates() throws {
        let coordinate = "30023:\(alice.publicKey):slug"
        let quoting = try signed(bob, kind: 1, tags: [["q", coordinate, relay]])
        #expect(quoting.quotedEventIDs.isEmpty)
        #expect(quoting.quotedCoordinates == [coordinate])
    }
}

private extension KeyPairSigner {
    /// Signs a template synchronously in tests that are not about signing.
    func keyPairSign(_ template: UnsignedEvent, _ keyPair: KeyPair) throws -> NostrEvent {
        try keyPair.signEvent(template.unsigned(by: keyPair.publicKey))
    }
}

// MARK: - NIP-22

@Suite("NIP-22: Comments")
struct NIP22Tests {
    private let author = "3c9849383bdea883b0bd16fece1ed36d37e37cdde3ce43b17ea4e9192ec11289"
    private let alice: KeyPair
    private let bob: KeyPair

    init() throws {
        alice = try keys(1)
        bob = try keys(2)
    }

    @Test("A top-level comment on an article points at it as root and as parent")
    func commentOnAnArticle() throws {
        let article = try signed(alice, kind: 30023, tags: [["d", "f9347ca7"]], content: "# Post")
        let template = NIP22.commentTemplate(content: "Great blog post!", root: NIP22.Target(article, relayHint: relay))
        let coordinate = "30023:\(alice.publicKey):f9347ca7"

        #expect(template.kind == 1111)
        #expect(template.content == "Great blog post!")
        #expect(template.tags == [
            ["A", coordinate, relay],
            ["E", article.id, relay, alice.publicKey],
            ["K", "30023"],
            ["P", alice.publicKey, relay],
            ["a", coordinate, relay],
            ["e", article.id, relay, alice.publicKey],
            ["k", "30023"],
            ["p", alice.publicKey, relay]
        ])
    }

    @Test("A comment on a regular event uses E and e tags only")
    func commentOnAFile() throws {
        let file = try signed(alice, kind: 1063, content: "a file")
        let template = NIP22.commentTemplate(content: "Great file!", root: NIP22.Target(file))

        #expect(template.tags == [
            ["E", file.id, "", alice.publicKey],
            ["K", "1063"],
            ["P", alice.publicKey],
            ["e", file.id, "", alice.publicKey],
            ["k", "1063"],
            ["p", alice.publicKey]
        ])
    }

    @Test("A reply to a comment keeps the root and points at the comment as parent")
    func replyToAComment() throws {
        let file = try signed(alice, kind: 1063)
        let comment = try signed(bob, kind: 1111, tags: NIP22.commentTemplate(content: "Great file!", root: NIP22.Target(file, relayHint: relay)).tags, content: "Great file!")

        let reply = try #require(NIP22.replyTemplate(content: "I agree", to: comment, relayHint: relay))

        #expect(reply.kind == 1111)
        #expect(reply.tags == [
            ["E", file.id, relay, alice.publicKey],
            ["K", "1063"],
            ["P", alice.publicKey, relay],
            ["e", comment.id, relay, bob.publicKey],
            ["k", "1111"],
            ["p", bob.publicKey, relay]
        ])
    }

    @Test("A reply template is only made for a comment")
    func replyRequiresAComment() throws {
        #expect(NIP22.replyTemplate(content: "hi", to: try signed(alice, kind: 1)) == nil)
        #expect(NIP22.replyTemplate(content: "hi", to: try signed(alice, kind: 1111)) == nil)
    }

    @Test("A comment on a web page uses I and i tags with the kind web")
    func commentOnAURL() {
        let template = NIP22.commentTemplate(content: "Nice article!", root: .external(value: "https://abc.com/articles/1", kind: "web", hint: nil))
        #expect(template.tags == [
            ["I", "https://abc.com/articles/1"],
            ["K", "web"],
            ["i", "https://abc.com/articles/1"],
            ["k", "web"]
        ])
    }

    @Test("The root and the parent of a comment are read from its tags")
    func readingAComment() throws {
        // The "reply to a comment" example of NIP-22.
        let fileID = "768ac8720cdeb59227cf95e98b66560ef03d8bc9a90d721779e76e68fb42f5e6"
        let fileAuthor = "fd913cd6fa9edb8405750cd02a8bbe16e158b8676c0e69fdc27436cc4a54cc9a"
        let parentID = "5c83da77af1dec6d7289834998ad7aafbd9e2191396d75ec3cc27f5a77226f36"
        let parentAuthor = "93ef2ebaaf9554661f33e79949007900bbc535d239a4c801c33a4d67d3e7f546"
        let comment = try signed(alice, kind: 1111, tags: [
            ["E", fileID, relay, fileAuthor],
            ["K", "1063"],
            ["P", fileAuthor],
            ["e", parentID, relay, parentAuthor],
            ["k", "1111"],
            ["p", parentAuthor]
        ], content: "This is a reply to \"Great file!\"")

        #expect(comment.isComment)
        let root = try #require(comment.commentRoot)
        #expect(root.eventID == fileID)
        #expect(root.kind == "1063")
        #expect(root.author == fileAuthor)
        #expect(root.relayHint == relay)
        #expect(root.coordinate == nil)

        let parent = try #require(comment.commentParent)
        #expect(parent.eventID == parentID)
        #expect(parent.kind == "1111")
        #expect(parent.author == parentAuthor)
    }

    @Test("A comment on an address reads its coordinate, and a missing P tag falls back to the E tag's author")
    func readingAnAddressComment() throws {
        let coordinate = "30023:\(author):f9347ca7"
        let comment = try signed(alice, kind: 1111, tags: [
            ["A", coordinate, relay],
            ["E", String(repeating: "a", count: 64), relay, author],
            ["K", "30023"],
            ["a", coordinate, relay],
            ["k", "30023"]
        ])
        #expect(comment.commentRoot?.coordinate == coordinate)
        #expect(comment.commentRoot?.author == author)
        #expect(comment.commentParent?.coordinate == coordinate)
        #expect(comment.commentParent?.eventID == nil)
    }

    @Test("Only kind 1111 events have a comment root")
    func notesHaveNoCommentRoot() throws {
        let note = try signed(alice, kind: 1, tags: [["E", String(repeating: "a", count: 64)], ["K", "1"]])
        #expect(!note.isComment)
        #expect(note.commentRoot == nil)
        #expect(note.commentParent == nil)
    }
}

// MARK: - NIP-92

@Suite("NIP-92: Media attachments")
struct NIP92Tests {
    /// The example of NIP-92.
    private let exampleTag = [
        "imeta",
        "url https://nostr.build/i/my-image.jpg",
        "m image/jpeg",
        "blurhash eVF$^OI:${M{o#*0-nNFxakD-?xVM}WEWB%iNKxvR-oetmo#R-aen$",
        "dim 3024x4032",
        "alt A scenic photo overlooking the coast of Costa Rica",
        "x 0000000000000000000000000000000000000000000000000000000000000001",
        "fallback https://nostrcheck.me/alt1.jpg",
        "fallback https://void.cat/alt1.jpg"
    ]

    @Test("The fields of an imeta tag are read, values with spaces included")
    func readingTheExample() throws {
        let attachment = try #require(MediaAttachment(imetaTag: exampleTag))

        #expect(attachment.url == "https://nostr.build/i/my-image.jpg")
        #expect(attachment.mimeType == "image/jpeg")
        #expect(attachment.blurhash == "eVF$^OI:${M{o#*0-nNFxakD-?xVM}WEWB%iNKxvR-oetmo#R-aen$")
        #expect(attachment.dimensions == MediaAttachment.Dimensions(width: 3024, height: 4032))
        #expect(attachment.alt == "A scenic photo overlooking the coast of Costa Rica")
        #expect(attachment.sha256 == "0000000000000000000000000000000000000000000000000000000000000001")
        #expect(attachment.fallbacks == ["https://nostrcheck.me/alt1.jpg", "https://void.cat/alt1.jpg"])
        #expect(attachment.isImage)
        #expect(!attachment.isVideo)
        #expect(attachment.hasMetadata)
    }

    @Test("An attachment round-trips through its tag")
    func roundTrip() throws {
        let original = MediaAttachment(
            url: "https://example.com/v.mp4", mimeType: "video/mp4", blurhash: "LKO2?U%2Tw=w]~RBVZRi};RPxuwH",
            dimensions: .init(width: 1920, height: 1080), alt: "a clip with spaces", sha256: String(repeating: "a", count: 64),
            originalSha256: String(repeating: "b", count: 64), size: 123_456, previewImage: "https://example.com/v.jpg",
            fallbacks: ["https://mirror.example.com/v.mp4"]
        )
        #expect(MediaAttachment(imetaTag: original.imetaTag) == original)
        #expect(original.isVideo)
    }

    @Test("A tag without a URL, or that is not an imeta tag, is not an attachment")
    func invalidTags() {
        #expect(MediaAttachment(imetaTag: ["imeta", "m image/png", "dim 1x1"]) == nil)
        #expect(MediaAttachment(imetaTag: ["e", "url https://example.com/a.png"]) == nil)
        #expect(MediaAttachment(imetaTag: []) == nil)
    }

    @Test("Dimensions that are not two positive numbers are ignored, the rest of the tag is kept")
    func malformedDimensions() throws {
        for dim in ["0x10", "axb", "100", "10x", "-4x4", "1x2x3"] {
            let attachment = try #require(MediaAttachment(imetaTag: ["imeta", "url https://example.com/a.png", "dim \(dim)", "m image/png"]))
            #expect(attachment.dimensions == nil, "dim \(dim)")
            #expect(attachment.mimeType == "image/png")
        }
    }

    @Test("The aspect ratio is width over height")
    func aspectRatio() {
        #expect(MediaAttachment.Dimensions(width: 1600, height: 900).aspectRatio == 1600.0 / 900.0)
        #expect(MediaAttachment.Dimensions("3024x4032")?.description == "3024x4032")
    }

    @Test("thumb stands in for image as the preview, and image wins when both are given")
    func previewImage() throws {
        let onlyThumb = try #require(MediaAttachment(imetaTag: ["imeta", "url https://e.com/v.mp4", "thumb https://e.com/t.jpg"]))
        #expect(onlyThumb.previewImage == "https://e.com/t.jpg")
        let both = try #require(MediaAttachment(imetaTag: ["imeta", "url https://e.com/v.mp4", "thumb https://e.com/t.jpg", "image https://e.com/i.jpg"]))
        #expect(both.previewImage == "https://e.com/i.jpg")
    }

    @Test("An event's attachments come in tag order, one per URL")
    func attachmentsOfAnEvent() throws {
        let event = try signed(try keys(1), kind: 1, tags: [
            ["imeta", "url https://e.com/1.jpg", "m image/jpeg"],
            ["t", "photo"],
            ["imeta", "url https://e.com/2.jpg", "dim 10x20"],
            ["imeta", "url https://e.com/1.jpg", "m image/png"]
        ], content: "https://e.com/1.jpg https://e.com/2.jpg")

        #expect(event.mediaAttachments.map(\.url) == ["https://e.com/1.jpg", "https://e.com/2.jpg"])
        #expect(event.mediaAttachments.first?.mimeType == "image/jpeg")
    }

    @Test("An attachment that knows only its URL says so")
    func bareAttachment() {
        let bare = MediaAttachment(url: "https://e.com/x")
        #expect(!bare.hasMetadata)
        #expect(bare.imetaTag == ["imeta", "url https://e.com/x"])
    }
}

// MARK: - NIP-98 and Blossom

@Suite("NIP-98 and Blossom: authorization events")
struct HTTPAuthorizationTests {
    @Test("An HTTP authorization names the URL and the method")
    func httpAuthorization() {
        let template = NIP98.authorizationTemplate(url: "https://api.snort.social/api/v1/n5sp/list", method: "get")
        #expect(template.kind == 27235)
        #expect(template.content.isEmpty)
        #expect(template.tags == [["u", "https://api.snort.social/api/v1/n5sp/list"], ["method", "GET"]])
    }

    @Test("A request with a body adds the body's hash as payload")
    func httpAuthorizationWithPayload() {
        let hash = String(repeating: "AB", count: 32)
        let template = NIP98.authorizationTemplate(url: "https://files.example.com/upload", method: "POST", payloadSHA256: hash)
        #expect(template.tags.last == ["payload", hash.lowercased()])
    }

    @Test("The header value is Nostr and the base64 of the signed event")
    func headerValue() throws {
        let alice = try keys(1)
        let event = try signed(alice, kind: 27235, tags: [["u", "https://example.com/a?b=c"], ["method", "GET"]])
        let header = try #require(NIP98.headerValue(for: event))

        #expect(header.hasPrefix("Nostr "))
        let data = try #require(Data(base64Encoded: String(header.dropFirst("Nostr ".count))))
        let decoded = try JSONDecoder().decode(NostrEvent.self, from: data)
        #expect(decoded.id == event.id)
        #expect(try KeyPair.verifyEvent(decoded))
        #expect(Blossom.headerValue(for: event) == header)
    }

    @Test("A Blossom upload authorization names the action, the blob and when it expires")
    func blossomUpload() {
        let hash = String(repeating: "c", count: 64)
        let template = Blossom.authorizationTemplate(
            action: .upload,
            sha256: [hash],
            expiration: Date(timeIntervalSince1970: 1_708_858_680),
            description: "Upload bitcoin.pdf",
            createdAt: Date(timeIntervalSince1970: 1_708_773_959)
        )
        #expect(template.kind == 24242)
        #expect(template.content == "Upload bitcoin.pdf")
        #expect(template.tags == [["t", "upload"], ["x", hash], ["expiration", "1708858680"]])
        #expect(template.created_at == 1_708_773_959)
    }

    @Test("A Blossom list authorization needs no blob")
    func blossomList() {
        let template = Blossom.authorizationTemplate(action: .list, expiration: Date(timeIntervalSince1970: 10), description: "List Blobs")
        #expect(template.tags == [["t", "list"], ["expiration", "10"]])
    }

    @Test("A server list gives its servers in order, once each")
    func blossomServers() throws {
        let alice = try keys(1)
        let list = try signed(alice, kind: 10063, tags: [
            ["server", "https://blossom.self.hosted"],
            ["server", "https://cdn.blossom.cloud"],
            ["server", "https://blossom.self.hosted"],
            ["server", ""],
            ["r", "https://not-a-server.example"]
        ])
        #expect(Blossom.servers(from: list) == ["https://blossom.self.hosted", "https://cdn.blossom.cloud"])
        #expect(Blossom.servers(from: try signed(alice, kind: 10002, tags: [["server", "https://x.example"]])).isEmpty)
        #expect(Blossom.serverListTemplate(servers: ["https://a.example"]).tags == [["server", "https://a.example"]])
    }

    @Test("A blob descriptor decodes from a server's answer")
    func blobDescriptor() throws {
        let json = #"{"url":"https://cdn.example.com/b1674191a88ec5cdd733e4240a81803105dc412d6c6708d53ab94fc248f4f553.pdf","sha256":"b1674191a88ec5cdd733e4240a81803105dc412d6c6708d53ab94fc248f4f553","size":184292,"type":"application/pdf","uploaded":1725105921}"#
        let descriptor = try JSONDecoder().decode(Blossom.BlobDescriptor.self, from: Data(json.utf8))
        #expect(descriptor.size == 184_292)
        #expect(descriptor.type == "application/pdf")
        #expect(descriptor.uploaded == 1_725_105_921)

        let minimal = try JSONDecoder().decode(Blossom.BlobDescriptor.self, from: Data(#"{"url":"https://a.example/x","sha256":"00","size":1}"#.utf8))
        #expect(minimal.type == nil)
    }
}

// MARK: - NIP-30 and NIP-36

@Suite("NIP-30 and NIP-36: custom emoji and content warnings")
struct EmojiAndWarningTests {
    @Test("Emoji tags define shortcodes; malformed ones are ignored and the first definition holds")
    func customEmoji() throws {
        let event = try signed(try keys(1), kind: 1, tags: [
            ["emoji", "soapbox", "https://gleasonator.com/emoji/Gleasonator/soapbox.png"],
            ["emoji", "soapbox", "https://example.com/another.png"],
            ["emoji", "not valid", "https://example.com/a.png"],
            ["emoji", "script", "javascript:alert(1)"],
            ["emoji", "file", "file:///etc/passwd"],
            ["emoji", "short"],
            ["emoji", "ditto_1", "http://example.com/ditto.png"]
        ], content: "Hello :soapbox: :ditto_1:")

        #expect(event.customEmoji == [
            "soapbox": URL(string: "https://gleasonator.com/emoji/Gleasonator/soapbox.png"),
            "ditto_1": URL(string: "http://example.com/ditto.png")
        ])
    }

    @Test("Shortcodes are ASCII letters, digits and underscores")
    func shortcodeValidation() {
        #expect(NIP30.isValidShortcode("gleasonator_2"))
        #expect(!NIP30.isValidShortcode(""))
        #expect(!NIP30.isValidShortcode("with-dash"))
        #expect(!NIP30.isValidShortcode("ünïcode"))
        #expect(!NIP30.isValidShortcode(":wrapped:"))
    }

    @Test("A content warning is nil when absent, empty without a reason, and the reason otherwise")
    func contentWarning() throws {
        let alice = try keys(1)
        #expect(try signed(alice, kind: 1).contentWarning == nil)
        #expect(try signed(alice, kind: 1, tags: [["content-warning"]]).contentWarning == "")
        #expect(try signed(alice, kind: 1, tags: [["t", "x"], ["content-warning", "spoilers"]]).contentWarning == "spoilers")
    }
}
