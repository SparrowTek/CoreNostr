//
//  ReplaceableEventEditorTests.swift
//  CoreNostrTests
//
//  The next version of a replaceable event keeps everything it was not asked to change.
//  Also: regressions for parsing faults found while auditing (reactions, relay hints in
//  bech32 entities, the case of the nostr: scheme, hashtags, relay list items).
//

import Testing
@testable import CoreNostr
import Foundation

private func keys(_ number: Int) throws -> KeyPair {
    try KeyPair(privateKey: String(repeating: "0", count: 63) + String(number))
}

private func signed(_ keyPair: KeyPair, kind: Int, tags: [[String]] = [], content: String = "") throws -> NostrEvent {
    try keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, createdAt: Date(timeIntervalSince1970: 1_700_000_000), kind: kind, tags: tags, content: content))
}

@Suite("ReplaceableEventEditor")
struct ReplaceableEventEditorTests {
    private let alice: KeyPair
    private let bob: String
    private let carol: String
    private let dave: String

    init() throws {
        alice = try keys(1)
        bob = try keys(2).publicKey
        carol = try keys(3).publicKey
        dave = try keys(4).publicKey
    }

    // MARK: Follow list

    @Test("Following adds one p tag and leaves every other tag and the content alone")
    func followKeepsEverythingElse() throws {
        let current = try signed(alice, kind: 3, tags: [
            ["p", bob, "wss://bob.example", "bobby"],
            ["t", "nostr"],
            ["a", "34550:\(carol):community"]
        ], content: #"{"wss://relay.example":{"read":true,"write":true}}"#)

        let next = ReplaceableEventEditor.followList(from: current, following: [carol])

        #expect(next.kind == 3)
        #expect(next.tags == [
            ["p", bob, "wss://bob.example", "bobby"],
            ["t", "nostr"],
            ["a", "34550:\(carol):community"],
            ["p", carol]
        ])
        #expect(next.content == current.content)
    }

    @Test("Following someone already followed changes nothing, and keeps their relay and petname")
    func followIsIdempotent() throws {
        let current = try signed(alice, kind: 3, tags: [["p", bob, "wss://bob.example", "bobby"]])
        let next = ReplaceableEventEditor.followList(from: current, following: [bob, bob])
        #expect(next.tags == current.tags)
    }

    @Test("Unfollowing removes that account's tag and nothing else")
    func unfollow() throws {
        let current = try signed(alice, kind: 3, tags: [["p", bob], ["p", carol, "", "c"], ["t", "nostr"]], content: "kept")
        let next = ReplaceableEventEditor.followList(from: current, unfollowing: [carol])
        #expect(next.tags == [["p", bob], ["t", "nostr"]])
        #expect(next.content == "kept")
    }

    @Test("Several changes are applied in one new version")
    func severalChangesAtOnce() throws {
        let current = try signed(alice, kind: 3, tags: [["p", bob]])
        let next = ReplaceableEventEditor.followList(from: current, following: [carol, dave], unfollowing: [bob])
        #expect(next.tags == [["p", carol], ["p", dave]])
    }

    @Test("An account with no follow list starts one")
    func firstFollow() {
        let next = ReplaceableEventEditor.followList(from: nil, following: [bob], createdAt: Date(timeIntervalSince1970: 42))
        #expect(next.kind == 3)
        #expect(next.tags == [["p", bob]])
        #expect(next.content.isEmpty)
        #expect(next.created_at == 42)
    }

    // MARK: Tag lists

    @Test("A mute list gains a word and keeps its people, its hashtags and its private part")
    func addingToAMuteList() throws {
        let current = try signed(alice, kind: 10000, tags: [["p", bob], ["t", "politics"]], content: "encrypted-private-part")
        let next = ReplaceableEventEditor.tagList(kind: 10000, from: current, adding: [["word", "spoiler"]])
        #expect(next.tags == [["p", bob], ["t", "politics"], ["word", "spoiler"]])
        #expect(next.content == "encrypted-private-part")
    }

    @Test("Removing an item takes out every tag that names it, whatever else the tag carries")
    func removingFromAList() throws {
        let id = String(repeating: "a", count: 64)
        let current = try signed(alice, kind: 10003, tags: [["e", id, "wss://relay.example"], ["a", "30023:\(bob):slug"], ["e", id]])
        let next = ReplaceableEventEditor.tagList(kind: 10003, from: current, removing: [["e", id]])
        #expect(next.tags == [["a", "30023:\(bob):slug"]])
    }

    @Test("The private part is replaced only when a new one is given")
    func replacingThePrivatePart() throws {
        let current = try signed(alice, kind: 10000, tags: [["p", bob]], content: "old")
        #expect(ReplaceableEventEditor.tagList(kind: 10000, from: current, content: "new").content == "new")
        #expect(ReplaceableEventEditor.tagList(kind: 10000, from: current, content: "").content.isEmpty)
        #expect(ReplaceableEventEditor.tagList(kind: 10000, from: current).content == "old")
    }

    @Test("A new follow set gets its d tag and title from the tags that are added")
    func newAddressableList() {
        let next = ReplaceableEventEditor.tagList(kind: 30000, from: nil, adding: [["d", "friends"], ["title", "Friends"], ["p", bob]])
        #expect(next.tags == [["d", "friends"], ["title", "Friends"], ["p", bob]])
    }

    @Test("A tag with only a name is kept and can be added")
    func bareTags() throws {
        let current = try signed(alice, kind: 10003, tags: [["-"], ["e", String(repeating: "a", count: 64)]])
        let next = ReplaceableEventEditor.tagList(kind: 10003, from: current, adding: [["x"]], removing: [["e", String(repeating: "a", count: 64)]])
        #expect(next.tags == [["-"], ["x"]])
    }

    // MARK: Whole-tag-set replacement

    @Test("A relay list's r tags are replaced and tags of other names survive")
    func replacingARelayList() throws {
        let current = try signed(alice, kind: 10002, tags: [["r", "wss://old.example"], ["client", "something"], ["r", "wss://older.example", "read"]])
        let next = ReplaceableEventEditor.replacingTags(
            kind: 10002, from: current, named: ["r"],
            with: [["r", "wss://new.example"], ["r", "wss://inbox.example", "read"]]
        )
        #expect(next.tags == [["r", "wss://new.example"], ["r", "wss://inbox.example", "read"], ["client", "something"]])
    }

    @Test("Replacing with nothing empties the list")
    func emptyingAList() throws {
        let current = try signed(alice, kind: 10050, tags: [["relay", "wss://dm.example"]])
        #expect(ReplaceableEventEditor.replacingTags(kind: 10050, from: current, named: ["relay"], with: []).tags.isEmpty)
    }

    // MARK: Profile

    private func fields(_ template: UnsignedEvent) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(template.content.utf8)) as? [String: Any])
    }

    @Test("Changing one profile field leaves the others — also those this package does not know")
    func profileKeepsUnknownFields() throws {
        let current = try signed(alice, kind: 0, tags: [["emoji", "wave", "https://example.com/wave.png"]], content: #"{"name":"alice","about":"hi :wave:","pronouns":"she/her","bot":false,"birthday":{"year":1990}}"#)

        let next = try ReplaceableEventEditor.profile(from: current, changes: ["about": "new bio"])
        let object = try fields(next)

        #expect(next.kind == 0)
        #expect(object["name"] as? String == "alice")
        #expect(object["about"] as? String == "new bio")
        #expect(object["pronouns"] as? String == "she/her")
        #expect(object["bot"] as? Bool == false)
        #expect((object["birthday"] as? [String: Any])?["year"] as? Int == 1990)
        #expect(next.tags == [["emoji", "wave", "https://example.com/wave.png"]])
    }

    @Test("A nil value removes a field")
    func profileFieldRemoval() throws {
        let current = try signed(alice, kind: 0, content: #"{"name":"alice","website":"https://alice.example"}"#)
        let object = try fields(try ReplaceableEventEditor.profile(from: current, changes: ["website": nil]))
        #expect(object["website"] == nil)
        #expect(object["name"] as? String == "alice")
    }

    @Test("A first profile holds exactly the fields given")
    func firstProfile() throws {
        let next = try ReplaceableEventEditor.profile(from: nil, changes: ["name": "alice", "picture": "https://example.com/a/b.png"])
        #expect(next.content == #"{"name":"alice","picture":"https://example.com/a/b.png"}"#)
        #expect(next.tags.isEmpty)
    }

    @Test("A current profile whose content is not a JSON object is replaced by the changed fields")
    func unreadableProfile() throws {
        let current = try signed(alice, kind: 0, content: "not json")
        let object = try fields(try ReplaceableEventEditor.profile(from: current, changes: ["name": "alice"]))
        #expect(object.count == 1)
    }
}

// MARK: - Parsing faults

@Suite("Parsing faults")
struct ParsingFaultTests {
    private let alice: KeyPair
    private let target = String(repeating: "a", count: 64)
    private let root = String(repeating: "b", count: 64)

    init() throws {
        alice = try keys(1)
    }

    // NIP-25

    @Test("A reaction with an empty content is a like")
    func emptyReactionIsALike() {
        #expect(ReactionContent(from: "") == .plus)
        #expect(ReactionContent(from: "").isLike)
        #expect(ReactionContent(from: "+").isLike)
        #expect(!ReactionContent(from: "-").isLike)
    }

    @Test("A reaction is to the event in its last e tag, by the author in its last p tag")
    func reactionTargetIsTheLastTag() throws {
        let rootAuthor = try keys(2).publicKey, targetAuthor = try keys(3).publicKey
        let event = try signed(alice, kind: 7, tags: [["e", root], ["p", rootAuthor], ["e", target, "wss://relay.example"], ["p", targetAuthor]], content: "+")

        let reaction = try #require(event.parseReaction())
        #expect(reaction.eventId == target)
        #expect(reaction.eventPubkey == targetAuthor)
    }

    // NIP-19

    private func tlv(_ type: UInt8, _ value: Data) -> Data {
        Data([type, UInt8(value.count)]) + value
    }

    private func hexData(_ hex: String) throws -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(try #require(UInt8(hex[index..<next], radix: 16)))
            index = next
        }
        return data
    }

    @Test("An nprofile with a relay hint that is not a relay URL still decodes, without that hint")
    func nprofileWithABadRelayHint() throws {
        let payload = tlv(0, try hexData(alice.publicKey)) + tlv(1, Data("https://not-a-relay.example".utf8)) + tlv(1, Data("wss://relay.example".utf8))
        let encoded = try Bech32.encode(hrp: "nprofile", data: payload)

        guard case .nprofile(let profile) = try Bech32Entity(from: encoded) else {
            Issue.record("not an nprofile")
            return
        }
        #expect(profile.pubkey == alice.publicKey)
        #expect(profile.relays == ["wss://relay.example"])
    }

    @Test("An nevent with only unusable relay hints decodes to the bare event id")
    func neventWithABadRelayHint() throws {
        let payload = tlv(0, try hexData(target)) + tlv(1, Data("relay.example".utf8))
        let encoded = try Bech32.encode(hrp: "nevent", data: payload)

        guard case .nevent(let event) = try Bech32Entity(from: encoded) else {
            Issue.record("not an nevent")
            return
        }
        #expect(event.eventId == target)
        #expect(event.relays == nil)
    }

    @Test("An naddr with a bad relay hint still decodes")
    func naddrWithABadRelayHint() throws {
        var kind = UInt32(30023).bigEndian
        let kindData = Data(bytes: &kind, count: 4)
        let payload = tlv(0, Data("slug".utf8)) + tlv(1, Data("ftp://x.example".utf8)) + tlv(2, try hexData(alice.publicKey)) + tlv(3, kindData)
        let encoded = try Bech32.encode(hrp: "naddr", data: payload)

        guard case .naddr(let address) = try Bech32Entity(from: encoded) else {
            Issue.record("not an naddr")
            return
        }
        #expect(address.identifier == "slug")
        #expect(address.kind == 30023)
        #expect(address.relays == nil)
    }

    // NIP-21 / NIP-27

    @Test("The nostr: scheme is recognised whatever its case")
    func schemeIsCaseInsensitive() throws {
        let npub = try alice.publicKey.npub
        for scheme in ["nostr:", "Nostr:", "NOSTR:", "web+Nostr:", "nostr://"] {
            let uri = try #require(NostrURI(from: scheme + npub), "\(scheme)")
            #expect(uri.bech32String == npub)
        }
    }

    @Test("A reference with an upper-case scheme is found in text")
    func referencesWithAnUpperCaseScheme() throws {
        let npub = try alice.publicKey.npub
        let references = NostrTextProcessor.findReferences(in: "hello Nostr:\(npub) and NOSTR:\(npub)!")
        #expect(references.count == 2)
        #expect(references.allSatisfy { $0.reference.type == .profile(pubkey: alice.publicKey, relays: []) })
    }

    // EventBuilder

    @Test("A hashtag is written lower-case, without its #, once")
    func hashtagsAreLowercased() throws {
        let template = try EventBuilder.text("hi").hashtag("#Nostr").hashtag("nostr").hashtag("NOSTR").hashtag("#").template()
        #expect(template.tags == [["t", "nostr"]])
    }

    @Test("smartText tags hashtags and leaves URL fragments alone")
    func urlFragmentsAreNotHashtags() throws {
        let template = try EventBuilder.smartText("Read https://example.com/page#section and docs.example.com/a?b=1#frag — #Nostr is #fun (#swift)").template()
        #expect(template.tags == [["t", "nostr"], ["t", "fun"], ["t", "swift"]])
    }

    // NIP-51

    @Test("A relay item is a relay tag in the kinds that list relays that way, and an r tag elsewhere")
    func relayItemsByKind() {
        let item = ListItem.relay("wss://relay.example")
        for kind in [10006, 10007, 10050, 30002] {
            #expect(item.toTag(inListOfKind: kind) == ["relay", "wss://relay.example"], "kind \(kind)")
        }
        #expect(item.toTag(inListOfKind: 10003) == ["r", "wss://relay.example"])
        #expect(item.toTag() == ["r", "wss://relay.example"])
        #expect(ListItem.hashtag("nostr").toTag(inListOfKind: 10007) == ["t", "nostr"])
    }

    @Test("Both spellings of a relay item are read")
    func relayItemsAreReadFromEitherTag() {
        #expect(ListItem(fromTag: ["relay", "wss://relay.example"]) == .relay("wss://relay.example"))
        #expect(ListItem(fromTag: ["r", "wss://relay.example"]) == .relay("wss://relay.example"))
    }

    @Test("A search relay list is created with relay tags")
    func searchRelayListUsesRelayTags() throws {
        let list = StandardList(kind: .searchRelays, publicItems: [.relay("wss://search.example")], encryptedContent: nil)
        let event = try CoreNostr.createList(list, keyPair: alice)
        #expect(event.tags == [["relay", "wss://search.example"]])
    }
}
