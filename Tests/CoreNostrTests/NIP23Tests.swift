//
//  NIP23Tests.swift
//  CoreNostrTests
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Testing
import Foundation
@testable import CoreNostr

@Suite("NIP-23: Long-form Content")
struct NIP23Tests {
    let keyPair: KeyPair
    
    init() throws {
        let privateKeyHex = "0000000000000000000000000000000000000000000000000000000000000001"
        self.keyPair = try KeyPair(privateKey: privateKeyHex)
    }
    
    @Test("Create long-form content")
    func testCreateLongFormContent() {
        let article = LongFormContent(
            identifier: "my-first-article",
            title: "My First Article",
            content: "# Introduction\n\nThis is my first article on Nostr!",
            summary: "A brief introduction to my Nostr journey",
            image: "https://example.com/header.jpg",
            publishedAt: Date(timeIntervalSince1970: 1234567890),
            hashtags: ["nostr", "introduction", "blog"],
            isDraft: false
        )
        
        #expect(article.identifier == "my-first-article")
        #expect(article.title == "My First Article")
        #expect(article.content.contains("Introduction"))
        #expect(article.summary == "A brief introduction to my Nostr journey")
        #expect(article.image == "https://example.com/header.jpg")
        #expect(article.publishedAt?.timeIntervalSince1970 == 1234567890)
        #expect(article.hashtags.count == 3)
        #expect(!article.isDraft)
    }
    
    @Test("Create article event")
    func testCreateArticleEvent() throws {
        let event = try CoreNostr.createArticle(
            identifier: "test-article",
            title: "Test Article",
            content: "This is a test article with **markdown** support.",
            summary: "A test article",
            image: "https://example.com/test.jpg",
            hashtags: ["test", "markdown"],
            isDraft: false,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.longFormContent.rawValue)
        #expect(event.content == "This is a test article with **markdown** support.")
        
        let tags = event.tags
        #expect(tags.contains(["d", "test-article"]))
        #expect(tags.contains(["title", "Test Article"]))
        #expect(tags.contains(["summary", "A test article"]))
        #expect(tags.contains(["image", "https://example.com/test.jpg"]))
        #expect(tags.contains(["t", "test"]))
        #expect(tags.contains(["t", "markdown"]))
        
        // Should have published_at tag
        #expect(tags.contains { $0.count >= 2 && $0[0] == "published_at" })
    }
    
    @Test("Create draft event")
    func testCreateDraftEvent() throws {
        let event = try CoreNostr.createArticle(
            identifier: "draft-article",
            title: "Draft Article",
            content: "This is a work in progress...",
            isDraft: true,
            keyPair: keyPair
        )
        
        #expect(event.kind == EventKind.longFormDraft.rawValue)
        #expect(event.content == "This is a work in progress...")
        
        let tags = event.tags
        #expect(tags.contains(["d", "draft-article"]))
        #expect(tags.contains(["title", "Draft Article"]))
        
        // Drafts should not have published_at
        #expect(!tags.contains { $0.count >= 2 && $0[0] == "published_at" })
    }
    
    @Test("Parse long-form content from event")
    func testParseLongFormContent() throws {
        let originalArticle = LongFormContent(
            identifier: "parse-test",
            title: "Parse Test Article",
            content: "Content with references",
            summary: "Testing parsing",
            image: "https://example.com/parse.jpg",
            publishedAt: Date(timeIntervalSince1970: 1234567890),
            hashtags: ["parsing", "test"]
        )
        
        let event = try CoreNostr.createLongFormContent(originalArticle, keyPair: keyPair)
        
        #expect(event.isLongFormContent)
        #expect(!event.isLongFormDraft)
        #expect(event.isLongForm)
        
        let parsed = event.parseLongFormContent()
        #expect(parsed != nil)
        #expect(parsed?.identifier == "parse-test")
        #expect(parsed?.title == "Parse Test Article")
        #expect(parsed?.content == "Content with references")
        #expect(parsed?.summary == "Testing parsing")
        #expect(parsed?.image == "https://example.com/parse.jpg")
        #expect(parsed?.publishedAt?.timeIntervalSince1970 == 1234567890)
        #expect(parsed?.hashtags == ["parsing", "test"])
        #expect(parsed?.isDraft == false)
    }
    
    @Test("Article with Nostr references")
    func testArticleWithReferences() throws {
        // Use a valid nevent instead of note1 format
        let content = """
        Check out this event: nostr:nevent1qqsqhrasmmw0nnwjfeeka9sy4zl3c6rw5w2mtv4lugutl4luw57x7nqpr4mhxue69uhkummnw3ezucnfw33k76twv4ezuum0vd5kzmp0qyfhwumn8ghj7mmxve3ksctfdch8qatz9uq3wamnwvaz7tmjv4kxz7fwdehhxarj9e3xzmny9u76jrg5
        
        And this profile: nostr:npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6
        
        See also: nostr:naddr1qqzkjurnw4ksz9thwden5te0wfjkccte9ehx7um5wghx7un8qgs2d90kkcq3nk2jry62dyf50k0h36rhpdtd594my40w9pkal876jxgrqsqqqa28pccpzu
        """
        
        let article = LongFormContent(
            identifier: "ref-article",
            title: "Article with References",
            content: content
            // Don't pass references - they will be automatically parsed from content
        )
        
        let event = try CoreNostr.createLongFormContent(article, keyPair: keyPair)
        let references = article.references
        #expect(references.count == 3)
        
        // NIP-27: what the text cites is tagged `q`, and whoever it names `p`. No `e`
        // or `a` tag: those would make the article a reply to what it merely cites.
        let quoted = event.tags.filter { $0.count >= 2 && $0[0] == "q" }.map { $0[1] }
        let notified = event.tags.filter { $0.count >= 2 && $0[0] == "p" }.map { $0[1] }
        
        guard case .event(let eventID, _, _) = references[0].type,
              case .profile(let profile, _) = references[1].type,
              case .address(let identifier, let author, let kind, _) = references[2].type else {
            Issue.record("The three references are an event, a profile and an address")
            return
        }
        #expect(quoted == [eventID, "\(kind):\(author):\(identifier)"])
        #expect(notified.contains(profile))
        #expect(notified.contains(author))
        #expect(Set(notified).count == notified.count)
        #expect(!event.tags.contains { $0.first == "e" || $0.first == "a" })
    }
    
    @Test("Update article")
    func testUpdateArticle() throws {
        let originalPublished = Date(timeIntervalSince1970: 1234567890)
        
        let updatedEvent = try CoreNostr.updateArticle(
            identifier: "my-article",
            title: "My Updated Article",
            content: "Updated content with new information",
            summary: "Now with more details",
            originalPublishedAt: originalPublished,
            keyPair: keyPair
        )
        
        #expect(updatedEvent.kind == EventKind.longFormContent.rawValue)
        
        let tags = updatedEvent.tags
        #expect(tags.contains(["d", "my-article"]))
        #expect(tags.contains(["title", "My Updated Article"]))
        #expect(tags.contains(["summary", "Now with more details"]))
        
        // Should preserve original published_at
        #expect(tags.contains(["published_at", "1234567890"]))
    }
    
    @Test("Publish draft")
    func testPublishDraft() throws {
        let draft = LongFormContent(
            identifier: "draft-to-publish",
            title: "Ready to Publish",
            content: "This draft is now complete!",
            isDraft: true
        )
        
        let publishedEvent = try CoreNostr.publishDraft(draft, keyPair: keyPair)
        
        #expect(publishedEvent.kind == EventKind.longFormContent.rawValue)
        #expect(!publishedEvent.isLongFormDraft)
        #expect(publishedEvent.isLongFormContent)
        
        // Should have published_at tag
        let tags = publishedEvent.tags
        #expect(tags.contains { $0.count >= 2 && $0[0] == "published_at" })
    }
    
    @Test("Article metadata")
    func testArticleMetadata() throws {
        let article = LongFormContent(
            identifier: "metadata-test",
            title: "Metadata Test",
            content: "Testing metadata extraction",
            summary: "Metadata summary",
            image: "https://example.com/meta.jpg",
            publishedAt: Date(timeIntervalSince1970: 1234567890),
            hashtags: ["meta", "test"]
        )
        
        let event = try CoreNostr.createLongFormContent(article, keyPair: keyPair)
        
        let metadata = event.getArticleMetadata()
        #expect(metadata != nil)
        #expect(metadata?.identifier == "metadata-test")
        #expect(metadata?.title == "Metadata Test")
        #expect(metadata?.summary == "Metadata summary")
        #expect(metadata?.image == "https://example.com/meta.jpg")
        #expect(metadata?.publishedAt?.timeIntervalSince1970 == 1234567890)
        #expect(metadata?.author == keyPair.publicKey)
        #expect(metadata?.hashtags == ["meta", "test"])
    }
    
    @Test("Long-form content filter")
    func testLongFormContentFilter() {
        let filter = Filter.longFormContent(
            authors: ["author1", "author2"],
            hashtags: ["nostr", "blog"],
            since: Date(timeIntervalSince1970: 1000000),
            until: Date(timeIntervalSince1970: 2000000),
            limit: 50,
            includeDrafts: true
        )
        
        #expect(filter.kinds?.contains(EventKind.longFormContent.rawValue) == true)
        #expect(filter.kinds?.contains(EventKind.longFormDraft.rawValue) == true)
        #expect(filter.authors == ["author1", "author2"])
        #expect(filter.since == 1000000)
        #expect(filter.until == 2000000)
        #expect(filter.limit == 50)
    }
    
    @Test("Article discovery helpers")
    func testArticleDiscoveryHelpers() {
        // By hashtag
        let hashtagFilter = ArticleDiscovery.byHashtag("nostr", limit: 10)
        #expect(hashtagFilter.kinds == [EventKind.longFormContent.rawValue])
        #expect(hashtagFilter.limit == 10)
        
        // By author
        let authorFilter = ArticleDiscovery.byAuthor("pubkey123", includeDrafts: true, limit: 30)
        #expect(authorFilter.authors == ["pubkey123"])
        #expect(authorFilter.kinds?.contains(EventKind.longFormContent.rawValue) == true)
        #expect(authorFilter.kinds?.contains(EventKind.longFormDraft.rawValue) == true)
        #expect(authorFilter.limit == 30)
        
        // Recent articles
        let recentFilter = ArticleDiscovery.recent(limit: 100)
        #expect(recentFilter.kinds == [EventKind.longFormContent.rawValue])
        #expect(recentFilter.limit == 100)
    }
    
    @Test("Custom tags preservation")
    func testCustomTagsPreservation() throws {
        let customTags = [
            ["custom", "value1"],
            ["another", "value2", "value3"]
        ]
        
        let article = LongFormContent(
            identifier: "custom-tags",
            title: "Custom Tags Article",
            content: "Article with custom tags",
            customTags: customTags
        )
        
        let event = try CoreNostr.createLongFormContent(article, keyPair: keyPair)
        
        // Custom tags should be preserved
        #expect(event.tags.contains(["custom", "value1"]))
        #expect(event.tags.contains(["another", "value2", "value3"]))
        
        // Parse back and check custom tags
        let parsed = event.parseLongFormContent()
        #expect(parsed?.customTags.contains(["custom", "value1"]) == true)
        #expect(parsed?.customTags.contains(["another", "value2", "value3"]) == true)
    }
    
    @Test("Invalid event parsing")
    func testInvalidEventParsing() {
        // Wrong event kind
        let wrongKindEvent = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.textNote.rawValue,
            tags: [],
            content: "Not an article"
        )
        
        #expect(wrongKindEvent.parseLongFormContent() == nil)
        #expect(!wrongKindEvent.isLongForm)
        
        // A text note that calls itself an article in its tags is no article either
        let dressedUp = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.textNote.rawValue,
            tags: [["d", "identifier"], ["title", "Title"]],
            content: "Not an article"
        )
        
        #expect(dressedUp.parseLongFormContent() == nil)
        #expect(dressedUp.getArticleMetadata() == nil)
    }
    
    @Test("Hashtag handling")
    func testHashtagHandling() throws {
        // Test hashtags with and without # prefix
        let article = LongFormContent(
            identifier: "hashtag-test",
            title: "Hashtag Test",
            content: "Testing hashtags",
            hashtags: ["#nostr", "bitcoin", "#lightning"]
        )
        
        let event = try CoreNostr.createLongFormContent(article, keyPair: keyPair)
        
        // All hashtags should be stored without # prefix
        let tTags = event.tags.filter { $0.count >= 2 && $0[0] == "t" }.map { $0[1] }
        #expect(tTags.contains("nostr"))
        #expect(tTags.contains("bitcoin"))
        #expect(tTags.contains("lightning"))
        #expect(!tTags.contains("#nostr"))
        #expect(!tTags.contains("#lightning"))
    }
    
    // MARK: - What NIP-23 leaves optional
    
    @Test("An article without a title is an article")
    func articleWithoutTitle() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.longFormContent.rawValue,
            tags: [["d", "untitled"]],
            content: "Only text."
        )
        
        let article = try #require(event.parseLongFormContent())
        #expect(article.identifier == "untitled")
        #expect(article.title == nil)
        #expect(article.summary == nil)
        #expect(article.image == nil)
        #expect(article.publishedAt == nil)
        #expect(article.hashtags.isEmpty)
        #expect(article.customTags.isEmpty)
        #expect(article.toTags() == [["d", "untitled"]])
        
        let metadata = try #require(event.getArticleMetadata())
        #expect(metadata.title == nil)
        #expect(metadata.coordinate == "30023:\(keyPair.publicKey):untitled")
    }
    
    @Test("An article without a d tag is the one with the empty identifier")
    func articleWithoutIdentifier() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.longFormDraft.rawValue,
            tags: [["title", "Notes"]],
            content: "…"
        )
        
        let article = try #require(event.parseLongFormContent())
        #expect(article.identifier.isEmpty)
        #expect(article.title == "Notes")
        #expect(article.isDraft)
        #expect(event.getArticleMetadata()?.coordinate == "30024:\(keyPair.publicKey):")
    }
    
    @Test("Empty values say nothing, and a date that is no number is not a date")
    func emptyAndOddValues() throws {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.longFormContent.rawValue,
            tags: [
                ["d", "odd"],
                ["title", ""],
                ["title", "The second title is the first that says something"],
                ["summary"],
                ["published_at", "last Tuesday"],
                ["published_at", "1296962229"]
            ],
            content: "…"
        )
        
        let article = try #require(event.parseLongFormContent())
        #expect(article.title == "The second title is the first that says something")
        #expect(article.summary == nil)
        #expect(article.publishedAt == Date(timeIntervalSince1970: 1_296_962_229))
        // What was not understood is kept, not thrown away.
        #expect(article.customTags == [["title", ""], ["summary"], ["published_at", "last Tuesday"]])
    }
    
    @Test("A date that cannot be written in seconds leaves the article without one")
    func unrepresentableDate() {
        let article = LongFormContent(identifier: "when", content: "…", publishedAt: Date(timeIntervalSince1970: .infinity))
        
        #expect(article.toTags() == [["d", "when"]])
    }
    
    // MARK: - Publishing again
    
    @Test("NIP-23's own example reads, and written back has every tag once")
    func specExampleRoundTrip() throws {
        let tags = [
            ["d", "lorem-ipsum"],
            ["title", "Lorem Ipsum"],
            ["published_at", "1296962229"],
            ["t", "placeholder"],
            ["e", "b3e392b11f5d4f28321cedd09303a748acfd0487aea5a7450b3481c60b6e4f87", "wss://relay.example.com"],
            ["a", "30023:a695f6b60119d9521934a691347d9f78e8770b56da16bb255ee286ddf9fda919:ipsum", "wss://relay.nostr.org"]
        ]
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: 30023,
            tags: tags,
            content: "Lorem [ipsum][nostr:nevent1qqst8cujky046negxgwwm5ynqwn53t8aqjr6afd8g59nfqwxpdhylpcpzamhxue69uhhyetvv9ujuetcv9khqmr99e3k7mg8arnc9] dolor sit amet.\n\nRead more at nostr:naddr1qqzkjurnw4ksz9thwden5te0wfjkccte9ehx7um5wghx7un8qgs2d90kkcq3nk2jry62dyf50k0h36rhpdtd594my40w9pkal876jxgrqsqqqa28pccpzu."
        )
        
        let article = try #require(event.parseLongFormContent())
        #expect(article.identifier == "lorem-ipsum")
        #expect(article.title == "Lorem Ipsum")
        #expect(article.publishedAt == Date(timeIntervalSince1970: 1_296_962_229))
        #expect(article.hashtags == ["placeholder"])
        #expect(article.references.count == 2)
        #expect(article.customTags == Array(tags.suffix(2)))
        
        // Both citations are tagged already: nothing is added, nothing is lost.
        #expect(article.toTags() == tags)
    }
    
    @Test("Changing an article keeps the tags this type has no property for")
    func editKeepsUnknownTags() throws {
        let original = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: 30023,
            tags: [
                ["d", "on-relays"],
                ["title", "On relays"],
                ["client", "Some Editor"],
                ["zap", String(repeating: "ab", count: 32), "wss://relay.example.com", "1"],
                ["t", "nostr"],
                ["alt", "An article about relays"]
            ],
            content: "First version."
        )
        
        var article = try #require(original.parseLongFormContent())
        article.content = "Second version."
        article.title = "On relays, again"
        let republished = try CoreNostr.createLongFormContent(article, keyPair: keyPair)
        
        #expect(republished.content == "Second version.")
        #expect(republished.tags == [
            ["d", "on-relays"],
            ["title", "On relays, again"],
            ["t", "nostr"],
            ["client", "Some Editor"],
            ["zap", String(repeating: "ab", count: 32), "wss://relay.example.com", "1"],
            ["alt", "An article about relays"]
        ])
    }
    
    @Test("A published draft is the same article, with its tags and a date")
    func publishedDraftKeepsTags() throws {
        let draft = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: 30024,
            tags: [["d", "wip"], ["title", "Work in progress"], ["client", "Some Editor"], ["t", "draft"]],
            content: "Nearly there."
        )
        let article = try #require(draft.parseLongFormContent())
        #expect(article.isDraft)
        
        let published = try CoreNostr.publishDraft(article, keyPair: keyPair)
        
        #expect(published.kind == 30023)
        #expect(published.identifier == "wip")
        #expect(published.tags.contains(["client", "Some Editor"]))
        #expect(published.tags.contains(["t", "draft"]))
        #expect(published.parseLongFormContent()?.publishedAt != nil)
        
        // A draft that already names its date keeps it.
        var dated = article
        dated.publishedAt = Date(timeIntervalSince1970: 1_296_962_229)
        #expect(try CoreNostr.publishDraft(dated, keyPair: keyPair).tags.contains(["published_at", "1296962229"]))
    }
    
    // MARK: - Citations
    
    @Test("A cited event's author goes in the author's place, not the relay's")
    func citedEventWithoutRelay() throws {
        let id = String(repeating: "cd", count: 32)
        let author = String(repeating: "ab", count: 32)
        let nevent = try Bech32Entity.nevent(NEvent(eventId: id, relays: nil, author: author, kind: nil)).encoded
        
        let article = LongFormContent(identifier: "cites", content: "See nostr:\(nevent).")
        
        #expect(article.toTags() == [["d", "cites"], ["q", id, "", author], ["p", author]])
    }
    
    @Test("What is cited twice is tagged once, and so is who is named twice")
    func citationsOnce() throws {
        let author = String(repeating: "ab", count: 32)
        let npub = try Bech32Entity.npub(author).encoded
        let first = try Bech32Entity.nevent(NEvent(eventId: String(repeating: "cd", count: 32), relays: ["wss://relay.example.com"], author: author, kind: nil)).encoded
        let second = try Bech32Entity.nevent(NEvent(eventId: String(repeating: "ef", count: 32), relays: nil, author: author, kind: nil)).encoded
        
        let article = LongFormContent(
            identifier: "twice",
            content: "nostr:\(first) and again nostr:\(first), then nostr:\(second), by nostr:\(npub) — nostr:\(npub)."
        )
        
        #expect(article.toTags() == [
            ["d", "twice"],
            ["q", String(repeating: "cd", count: 32), "wss://relay.example.com", author],
            ["p", author],
            ["q", String(repeating: "ef", count: 32), "", author]
        ])
    }
    
    @Test("A citation added to an article is tagged; the ones it had are left alone")
    func newCitationInAnOldArticle() throws {
        let known = String(repeating: "cd", count: 32)
        let new = String(repeating: "ef", count: 32)
        let knownLink = try Bech32Entity.note(known).encoded
        let newLink = try Bech32Entity.note(new).encoded
        let original = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: 30023,
            tags: [["d", "grows"], ["e", known, "wss://relay.example.com"]],
            content: "nostr:\(knownLink)"
        )
        
        var article = try #require(original.parseLongFormContent())
        article.content += " and nostr:\(newLink)"
        
        #expect(article.toTags() == [["d", "grows"], ["q", new], ["e", known, "wss://relay.example.com"]])
    }
    
    // MARK: - Topics
    
    @Test("Topics are written in lower case, each once")
    func topicsNormalised() {
        let article = LongFormContent(identifier: "topics", content: "…", hashtags: ["Nostr", "#nostr", "NOSTR", "#", "", "Bitcoin"])
        
        #expect(article.toTags() == [["d", "topics"], ["t", "nostr"], ["t", "bitcoin"]])
    }
    
    // MARK: - For a signer
    
    @Test("The article as a template is what the key pair would sign")
    func templateForSigner() async throws {
        let article = LongFormContent(identifier: "signed-elsewhere", title: "Signed elsewhere", content: "Text.", hashtags: ["nostr"], isDraft: true)
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        
        let template = article.template(createdAt: moment)
        #expect(template.kind == 30024)
        #expect(template.content == "Text.")
        #expect(template.tags == article.toTags())
        #expect(template.created_at == 1_700_000_000)
        
        let signed = try await KeyPairSigner(keyPair).signChecked(template)
        #expect(signed.pubkey == keyPair.publicKey)
        #expect(try CoreNostr.verifyEvent(signed))
        #expect(signed.parseLongFormContent() == article)
    }
    
    // MARK: - Filters
    
    @Test("The filter asks relays for the identifiers and topics it is given")
    func filterSendsTagConditions() throws {
        let filter = Filter.longFormContent(identifiers: ["lorem-ipsum"], hashtags: ["#Nostr", "bitcoin"])
        
        #expect(filter.tags == ["d": ["lorem-ipsum"], "t": ["nostr", "bitcoin"]])
        #expect(Filter.longFormContent(authors: ["author"]).tags == nil)
        
        let json = try #require(String(data: try JSONEncoder().encode(filter), encoding: .utf8))
        #expect(json.contains(##""#d":["lorem-ipsum"]"##))
        #expect(json.contains(##""#t":["nostr","bitcoin"]"##))
    }
    
    @Test("The filter for one article names it")
    func filterForOneArticle() {
        let filter = Filter.article(identifier: "lorem-ipsum", author: keyPair.publicKey)
        
        #expect(filter.kinds == [30023])
        #expect(filter.authors == [keyPair.publicKey])
        #expect(filter.tags == ["d": ["lorem-ipsum"]])
        
        let mine = NostrEvent(pubkey: keyPair.publicKey, kind: 30023, tags: [["d", "lorem-ipsum"]], content: "")
        let other = NostrEvent(pubkey: keyPair.publicKey, kind: 30023, tags: [["d", "dolor"]], content: "")
        #expect(filter.matches(mine))
        #expect(!filter.matches(other))
        
        #expect(Filter.article(identifier: "wip", author: keyPair.publicKey, kind: .longFormDraft).kinds == [30024])
    }
    
    @Test("Articles by topic are asked for by topic")
    func discoveryByHashtag() {
        #expect(ArticleDiscovery.byHashtag("#Nostr").tags == ["t": ["nostr"]])
    }
}