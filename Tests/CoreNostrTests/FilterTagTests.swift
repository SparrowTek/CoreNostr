//
//  FilterTagTests.swift
//  CoreNostrTests
//
//  Tag conditions of a filter beyond #e and #p, and matching events against a filter.
//

import Testing
@testable import CoreNostr
import Foundation

@Suite("Filter: tag conditions")
struct FilterTagTests {
    private let keyPair: KeyPair

    init() throws {
        keyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000001")
    }

    private func json(_ filter: Filter) throws -> [String: Any] {
        let data = try JSONEncoder().encode(filter)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func event(kind: Int = 1, tags: [[String]], createdAt: Date = Date()) throws -> NostrEvent {
        try keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, createdAt: createdAt, kind: kind, tags: tags, content: "hello"))
    }

    // MARK: Encoding

    @Test("A hashtag condition is written as #t")
    func hashtagConditionIsEncoded() throws {
        let object = try json(Filter(kinds: [1], tags: ["t": ["nostr"]]))
        #expect(object["#t"] as? [String] == ["nostr"])
        #expect(object["kinds"] as? [Int] == [1])
        #expect(object["tags"] == nil)
    }

    @Test("Upper-case and lower-case tag names are different conditions")
    func caseOfTagNamesIsKept() throws {
        let object = try json(Filter(tags: ["E": ["root"], "e": ["parent"]]))
        #expect(object["#E"] as? [String] == ["root"])
        #expect(object["#e"] as? [String] == ["parent"])
    }

    @Test("A filter without tag conditions encodes exactly the members it has")
    func plainFilterIsUnchanged() throws {
        let filter = Filter(
            ids: ["a"], authors: ["b"], kinds: [1, 6],
            since: Date(timeIntervalSince1970: 100), until: Date(timeIntervalSince1970: 200),
            limit: 10, e: ["c"], p: ["d"], search: "swift"
        )
        let object = try json(filter)
        #expect(Set(object.keys) == ["ids", "authors", "kinds", "since", "until", "limit", "#e", "#p", "search"])
        #expect(object["since"] as? Int == 100)
        #expect(object["until"] as? Int == 200)
        #expect(object["#e"] as? [String] == ["c"])
        #expect(object["#p"] as? [String] == ["d"])
    }

    @Test("An empty filter encodes as an empty object")
    func emptyFilterIsAnEmptyObject() throws {
        #expect(try json(Filter()).isEmpty)
    }

    @Test("An e entry in tags is merged with the e property, the property's values first")
    func dedicatedPropertiesAndTagsAreMerged() throws {
        let filter = Filter(e: ["one", "two"], tags: ["e": ["two", "three"], "p": ["four"]])
        #expect(filter.tagConditions["e"] == ["one", "two", "three"])
        #expect(filter.tagConditions["p"] == ["four"])

        let object = try json(filter)
        #expect(object["#e"] as? [String] == ["one", "two", "three"])
        #expect(object["#p"] as? [String] == ["four"])
    }

    // MARK: Decoding

    @Test("Every #-key is decoded: e and p into their properties, the rest into tags")
    func tagKeysAreDecoded() throws {
        let data = Data(##"{"kinds":[1],"#e":["x"],"#p":["y"],"#t":["nostr","swift"],"#d":["article"]}"##.utf8)
        let filter = try JSONDecoder().decode(Filter.self, from: data)
        #expect(filter.kinds == [1])
        #expect(filter.e == ["x"])
        #expect(filter.p == ["y"])
        #expect(filter.tags == ["t": ["nostr", "swift"], "d": ["article"]])
    }

    @Test("A tag condition this package has no name for survives decoding and encoding")
    func unknownTagConditionsRoundTrip() throws {
        let data = Data(##"{"#x":["abc"],"#Z":["1","2"]}"##.utf8)
        let filter = try JSONDecoder().decode(Filter.self, from: data)
        let object = try json(filter)
        #expect(object["#x"] as? [String] == ["abc"])
        #expect(object["#Z"] as? [String] == ["1", "2"])
    }

    @Test("Keys that are not part of a filter are ignored")
    func foreignKeysAreIgnored() throws {
        let data = Data(##"{"kinds":[7],"somethingElse":true,"#":["bare"]}"##.utf8)
        let filter = try JSONDecoder().decode(Filter.self, from: data)
        #expect(filter.kinds == [7])
        #expect(filter.tags == nil)
    }

    @Test("A filter round-trips through JSON with every member set")
    func fullRoundTrip() throws {
        let original = Filter(
            ids: ["i"], authors: ["a"], kinds: [30023],
            since: Date(timeIntervalSince1970: 1), until: Date(timeIntervalSince1970: 2),
            limit: 3, e: ["e"], p: ["p"], search: "s", tags: ["d": ["slug"], "A": ["30023:a:slug"]]
        )
        let decoded = try JSONDecoder().decode(Filter.self, from: JSONEncoder().encode(original))
        #expect(decoded.ids == original.ids)
        #expect(decoded.authors == original.authors)
        #expect(decoded.kinds == original.kinds)
        #expect(decoded.since == original.since)
        #expect(decoded.until == original.until)
        #expect(decoded.limit == original.limit)
        #expect(decoded.e == original.e)
        #expect(decoded.p == original.p)
        #expect(decoded.search == original.search)
        #expect(decoded.tags == original.tags)
    }

    // MARK: Builder

    @Test("The builder's hashtags are lower-case t conditions without the #")
    func builderHashtags() {
        let filter = FilterBuilder().kinds([1]).hashtags(["#Nostr", "Swift"]).build()
        #expect(filter.tags == ["t": ["nostr", "swift"]])
    }

    @Test("The builder sends e and p to their own properties")
    func builderTagged() {
        let filter = FilterBuilder().tagged("e", ["id"]).tagged("p", ["key"]).tagged("d", ["slug"]).build()
        #expect(filter.e == ["id"])
        #expect(filter.p == ["key"])
        #expect(filter.tags == ["d": ["slug"]])
    }

    // MARK: Matching

    @Test("An event matches a tag condition when one of its tags of that name has one of the values")
    func matchingByTag() throws {
        let tagged = try event(tags: [["t", "nostr"], ["t", "swift"], ["client", "Plume"]])
        #expect(Filter(tags: ["t": ["swift"]]).matches(tagged))
        #expect(Filter(tags: ["t": ["rust", "nostr"]]).matches(tagged))
        #expect(!Filter(tags: ["t": ["rust"]]).matches(tagged))
        #expect(!Filter(tags: ["d": ["nostr"]]).matches(tagged))
    }

    @Test("Every condition of a filter has to hold")
    func allConditionsMustHold() throws {
        let note = try event(kind: 1, tags: [["e", "parent"], ["p", "someone"]], createdAt: Date(timeIntervalSince1970: 1_000))

        #expect(Filter(authors: [keyPair.publicKey], kinds: [1], e: ["parent"], p: ["someone"]).matches(note))
        #expect(!Filter(kinds: [7], e: ["parent"]).matches(note))
        #expect(!Filter(authors: ["someone-else"], e: ["parent"]).matches(note))
        #expect(!Filter(e: ["parent"], p: ["nobody"]).matches(note))
        #expect(Filter(ids: [note.id]).matches(note))
        #expect(!Filter(ids: ["other"]).matches(note))
    }

    @Test("since and until include their own second")
    func timeBoundsAreInclusive() throws {
        let note = try event(tags: [], createdAt: Date(timeIntervalSince1970: 1_000))
        #expect(Filter(since: Date(timeIntervalSince1970: 1_000), until: Date(timeIntervalSince1970: 1_000)).matches(note))
        #expect(!Filter(since: Date(timeIntervalSince1970: 1_001)).matches(note))
        #expect(!Filter(until: Date(timeIntervalSince1970: 999)).matches(note))
    }

    @Test("limit and search say nothing about a single event")
    func limitAndSearchAreIgnoredWhenMatching() throws {
        let note = try event(tags: [])
        #expect(Filter(limit: 0, search: "no such words").matches(note))
    }

    @Test("A tag with only a name never satisfies a condition")
    func bareTagsDoNotMatch() throws {
        let odd = try event(tags: [["t"], ["-"]])
        #expect(!Filter(tags: ["t": [""]]).matches(odd))
    }
}
