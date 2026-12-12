//
//  Bech32Tests.swift
//  CoreNostrTests
//
//  The bech32 coder against BIP-173's vectors, and the NIP-19 entities against
//  NIP-19's own examples and against payloads no well-behaved writer produces.
//

import Testing
import Foundation
@testable import CoreNostr

private enum BIP173 {
    /// The valid strings of BIP-173.
    static let valid = [
        "A12UEL5L",
        "a12uel5l",
        "an83characterlonghumanreadablepartthatcontainsthenumber1andtheexcludedcharactersbio1tt5tgs",
        "abcdef1qpzry9x8gf2tvdw0s3jn54khce6mua7lmqqqxw",
        "11qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqc8247j",
        "split1checkupstagehandshakeupstreamerranterredcaperred2y9e3w",
        "?1ezyfcl"
    ]

    /// The invalid strings of BIP-173, with the reason the document gives.
    static let invalid = [
        ("\u{20}1nwldj5", "HRP character out of range"),
        ("\u{7F}1axkwrx", "HRP character out of range"),
        ("\u{80}1eym55h", "HRP character out of range"),
        ("pzry9x0s0muk", "No separator character"),
        ("1pzry9x0s0muk", "Empty HRP"),
        ("x1b4n0q5v", "Invalid data character"),
        ("li1dgmt3", "Too short checksum"),
        ("de1lg7wt\u{FF}", "Invalid character in checksum"),
        ("A1G7SGD8", "checksum calculated with uppercase form of HRP"),
        ("10a06t8", "empty HRP"),
        ("1qzzfhee", "empty HRP")
    ]

    /// The string BIP-173 refuses for being longer than ninety characters.
    static let longerThanNinetyCharacters = "an84characterslonghumanreadablepartthatcontainsthenumber1andtheexcludedcharactersbio1569pvx"
}

@Suite("Bech32: BIP-173")
struct Bech32Tests {
    @Test("The valid strings of BIP-173 decode and encode back", arguments: BIP173.valid)
    func validStrings(string: String) throws {
        let (hrp, words) = try Bech32.decodeWords(string)

        #expect(hrp == String(string.lowercased().prefix(upTo: try #require(string.lastIndex(of: "1")))))
        #expect(try Bech32.encode(hrp: hrp, words: words) == string.lowercased())
    }

    @Test("The invalid strings of BIP-173 are refused", arguments: BIP173.invalid)
    func invalidStrings(string: String, reason: String) {
        #expect(throws: NostrError.self, "\(reason)") {
            try Bech32.decodeWords(string)
        }
    }

    @Test("The ninety-character limit is lifted, as NIP-19 and BOLT 11 lift it")
    func noLengthLimit() throws {
        #expect(BIP173.longerThanNinetyCharacters.count > 90)
        #expect(try Bech32.decodeWords(BIP173.longerThanNinetyCharacters).words.isEmpty)
    }

    @Test("A string in mixed case is refused, whichever part the other case is in", arguments: [
        "A12uEL5L",
        "a12UEL5L",
        "A12uel5l",
        "Npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg",
        "npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptG",
        "npub10ELFCS4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg"
    ])
    func mixedCase(string: String) {
        #expect(throws: NostrError.self) {
            try Bech32.decodeWords(string)
        }
        #expect(throws: NostrError.self) {
            try Bech32.decode(string)
        }
        #expect(string.bech32Entity == nil)
    }

    @Test("A string all in upper case reads as the same string in lower case")
    func upperCase() throws {
        let npub = "npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg"
        let lower = try Bech32.decode(npub)
        let upper = try Bech32.decode(npub.uppercased())

        #expect(upper.hrp == "npub")
        #expect(upper.data == lower.data)
    }

    @Test("Five-bit groups pass through unchanged, whatever their number")
    func words() throws {
        // Seven groups are thirty-five bits: no whole number of bytes.
        let words: [UInt8] = [0, 1, 2, 31, 30, 15, 31]
        let encoded = try Bech32.encode(hrp: "test", words: words)

        #expect(try Bech32.decodeWords(encoded).words == words)
        #expect(try Bech32.decodeWords(encoded).hrp == "test")
        // As bytes the same string has bits left over, which is an error there.
        #expect(throws: NostrError.self) {
            try Bech32.decode(encoded)
        }
    }

    @Test("A group that does not fit five bits, or an unusable prefix, is not encoded")
    func unencodable() {
        #expect(throws: NostrError.self) { try Bech32.encode(hrp: "test", words: [32]) }
        #expect(throws: NostrError.self) { try Bech32.encode(hrp: "", words: [1]) }
        #expect(throws: NostrError.self) { try Bech32.encode(hrp: "te st", words: [1]) }
        #expect(throws: NostrError.self) { try Bech32.encode(hrp: "tést", words: [1]) }
    }

    @Test("A prefix is written in lower case")
    func prefixCase() throws {
        #expect(try Bech32.encode(hrp: "NPUB", data: Data(repeating: 0, count: 32)).hasPrefix("npub1"))
    }

    @Test("Any single wrong character is caught")
    func singleCharacterErrors() throws {
        let npub = Array("npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg")
        for index in npub.indices where index > 4 {
            var altered = npub
            altered[index] = altered[index] == "q" ? "p" : "q"
            #expect(String(altered).bech32Entity == nil, "position \(index)")
        }
    }
}

@Suite("NIP-19: entities")
struct NIP19EntityTests {
    private let pubkey = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
    private let otherPubkey = "7e7e9c42a91bfef19fa929e5fda1b72e0ebc1a4c1141673e2794234d86addf4e"
    private let eventID = "d1b3f0c8a2e5d7f9b1c3e5a7d9f1b3c5e7a9d1f3b5c7e9a1d3f5b7c9e1a3d5f7"
    private let otherEventID = String(repeating: "ab", count: 32)

    private func bytes(_ hex: String) throws -> Data {
        try #require(Data(hex: hex))
    }

    /// One TLV record.
    private func record(_ type: UInt8, _ value: Data) -> Data {
        Data([type, UInt8(truncatingIfNeeded: value.count)]) + value
    }

    private func kind(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    // MARK: - The examples of NIP-19

    @Test("NIP-19's npub example, both ways")
    func npubExample() throws {
        let npub = "npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg"
        let hex = "7e7e9c42a91bfef19fa929e5fda1b72e0ebc1a4c1141673e2794234d86addf4e"

        guard case .npub(let decoded) = try Bech32Entity(from: npub) else {
            Issue.record("Expected an npub")
            return
        }
        #expect(decoded == hex)
        #expect(try Bech32Entity.npub(hex).encoded == npub)
        #expect(try hex.npub == npub)
    }

    @Test("NIP-19's nsec example, both ways")
    func nsecExample() throws {
        let nsec = "nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5"
        let hex = "67dea2ed018072d675f5415ecfaed7d2597555e202d85b3d65ea4e58d2d92ffa"

        guard case .nsec(let decoded) = try Bech32Entity(from: nsec) else {
            Issue.record("Expected an nsec")
            return
        }
        #expect(decoded == hex)
        #expect(try Bech32Entity.nsec(hex).encoded == nsec)
    }

    @Test("NIP-19's nprofile example, both ways")
    func nprofileExample() throws {
        let nprofile = "nprofile1qqsrhuxx8l9ex335q7he0f09aej04zpazpl0ne2cgukyawd24mayt8gpp4mhxue69uhhytnc9e3k7mgpz4mhxue69uhkg6nzv9ejuumpv34kytnrdaksjlyr9p"

        guard case .nprofile(let profile) = try Bech32Entity(from: nprofile) else {
            Issue.record("Expected an nprofile")
            return
        }
        #expect(profile.pubkey == pubkey)
        #expect(profile.relays == ["wss://r.x.com", "wss://djbas.sadkb.com"])
        #expect(try Bech32Entity.nprofile(profile).encoded == nprofile)
    }

    // MARK: - Keys and ids are 32 bytes

    @Test("A key or an id that is not 32 bytes is not encoded", arguments: [
        "",
        "3bf0c63fcb93463407af97a5e5ee64fa",
        "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa45",
        "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459",
        "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d00",
        "xyf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d",
        "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459dé"
    ])
    func wrongSizes(hex: String) {
        #expect(throws: NostrError.self) { try Bech32Entity.npub(hex).encoded }
        #expect(throws: NostrError.self) { try Bech32Entity.nsec(hex).encoded }
        #expect(throws: NostrError.self) { try Bech32Entity.note(hex).encoded }
        #expect(throws: NostrError.self) { try hex.npub }
        #expect(throws: NostrError.self) { try hex.nsec }
        #expect(throws: NostrError.self) { try hex.note }
    }

    @Test("A payload of another size than 32 bytes is no key and no id", arguments: [0, 1, 20, 31, 33, 64])
    func wrongPayloadSizes(count: Int) throws {
        for prefix in ["npub", "nsec", "note"] {
            let string = try Bech32.encode(hrp: prefix, data: Data(repeating: 7, count: count))
            #expect(throws: NostrError.self, "\(prefix) of \(count) bytes") {
                try Bech32Entity(from: string)
            }
        }
    }

    @Test("Hex in upper case encodes to the same string as in lower case")
    func hexCase() throws {
        #expect(try Bech32Entity.npub(pubkey.uppercased()).encoded == Bech32Entity.npub(pubkey).encoded)
    }

    // MARK: - Relays

    @Test("A relay is written as a TLV record")
    func nrelayIsTLV() throws {
        let url = "wss://relay.nostr.band"
        let encoded = try Bech32Entity.nrelay(url).encoded

        #expect(try Bech32.decode(encoded).data == record(0, Data(url.utf8)))
        guard case .nrelay(let decoded) = try Bech32Entity(from: encoded) else {
            Issue.record("Expected an nrelay")
            return
        }
        #expect(decoded == url)
    }

    @Test("A relay written the way this library used to write it is still read")
    func legacyNrelay() throws {
        let url = "wss://relay.nostr.band"
        let legacy = try Bech32.encode(hrp: "nrelay", data: Data(url.utf8))

        guard case .nrelay(let decoded) = try Bech32Entity(from: legacy) else {
            Issue.record("Expected an nrelay")
            return
        }
        #expect(decoded == url)
    }

    @Test("What is not a relay address is no nrelay", arguments: [
        "", "relay.example.com", "https://relay.example.com", "wss://", "javascript:alert(1)"
    ])
    func notARelay(url: String) throws {
        #expect(throws: NostrError.self) {
            try Bech32Entity.nrelay(url).encoded
        }
        for payload in [Data(url.utf8), record(0, Data(url.utf8))] {
            let string = try Bech32.encode(hrp: "nrelay", data: payload)
            #expect(throws: NostrError.self) {
                try Bech32Entity(from: string)
            }
        }
    }

    // MARK: - Repeated and unknown records

    @Test("The first key of an nprofile counts")
    func nprofileFirstKeyWins() throws {
        let payload = record(0, try bytes(pubkey)) + record(0, try bytes(otherPubkey))
        let string = try Bech32.encode(hrp: "nprofile", data: payload)

        guard case .nprofile(let profile) = try Bech32Entity(from: string) else {
            Issue.record("Expected an nprofile")
            return
        }
        #expect(profile.pubkey == pubkey)
    }

    @Test("The first id, author and kind of an nevent count")
    func neventFirstRecordsWin() throws {
        let payload = record(0, try bytes(eventID)) + record(2, try bytes(pubkey)) + record(3, kind(1))
            + record(0, try bytes(otherEventID)) + record(2, try bytes(otherPubkey)) + record(3, kind(30023))
        let string = try Bech32.encode(hrp: "nevent", data: payload)

        guard case .nevent(let event) = try Bech32Entity(from: string) else {
            Issue.record("Expected an nevent")
            return
        }
        #expect(event.eventId == eventID)
        #expect(event.author == pubkey)
        #expect(event.kind == 1)
    }

    @Test("The first identifier, author and kind of an naddr count")
    func naddrFirstRecordsWin() throws {
        let payload = record(0, Data("first".utf8)) + record(2, try bytes(pubkey)) + record(3, kind(30023))
            + record(0, Data("second".utf8)) + record(2, try bytes(otherPubkey)) + record(3, kind(30024))
        let string = try Bech32.encode(hrp: "naddr", data: payload)

        guard case .naddr(let address) = try Bech32Entity(from: string) else {
            Issue.record("Expected an naddr")
            return
        }
        #expect(address.identifier == "first")
        #expect(address.pubkey == pubkey)
        #expect(address.kind == 30023)
    }

    @Test("A first key of the wrong size is not passed over for a later one")
    func malformedFirstRecord() throws {
        let profile = try Bech32.encode(hrp: "nprofile", data: record(0, Data(repeating: 1, count: 31)) + record(0, try bytes(pubkey)))
        let event = try Bech32.encode(hrp: "nevent", data: record(0, Data(repeating: 1, count: 33)) + record(0, try bytes(eventID)))
        let address = try Bech32.encode(
            hrp: "naddr",
            data: record(0, Data("d".utf8)) + record(2, Data(repeating: 1, count: 31)) + record(2, try bytes(pubkey)) + record(3, kind(30023))
        )

        #expect(throws: NostrError.self) { try Bech32Entity(from: profile) }
        #expect(throws: NostrError.self) { try Bech32Entity(from: event) }
        #expect(throws: NostrError.self) { try Bech32Entity(from: address) }
    }

    @Test("An author or kind that is malformed leaves an nevent without one")
    func malformedOptionalRecords() throws {
        let payload = record(0, try bytes(eventID)) + record(2, Data(repeating: 1, count: 20)) + record(3, Data())
            + record(2, try bytes(pubkey)) + record(3, kind(1))
        let string = try Bech32.encode(hrp: "nevent", data: payload)

        guard case .nevent(let event) = try Bech32Entity(from: string) else {
            Issue.record("Expected an nevent")
            return
        }
        #expect(event.eventId == eventID)
        #expect(event.author == nil)
        #expect(event.kind == nil)
    }

    @Test("Records of a type nobody knows are ignored")
    func unknownRecords() throws {
        let payload = record(9, Data("future".utf8)) + record(0, try bytes(pubkey)) + record(200, Data())
            + record(1, Data("wss://relay.example.com".utf8))
        let string = try Bech32.encode(hrp: "nprofile", data: payload)

        guard case .nprofile(let profile) = try Bech32Entity(from: string) else {
            Issue.record("Expected an nprofile")
            return
        }
        #expect(profile.pubkey == pubkey)
        #expect(profile.relays == ["wss://relay.example.com"])
    }

    @Test("A relay hint that is no relay address is left out, the entity stays")
    func unusableRelayHints() throws {
        let payload = record(0, try bytes(pubkey)) + record(1, Data("https://example.com".utf8))
            + record(1, Data([0xFF, 0xFE])) + record(1, Data("wss://relay.example.com".utf8))
        let string = try Bech32.encode(hrp: "nprofile", data: payload)

        guard case .nprofile(let profile) = try Bech32Entity(from: string) else {
            Issue.record("Expected an nprofile")
            return
        }
        #expect(profile.relays == ["wss://relay.example.com"])
    }

    @Test("A payload that ends inside a record is refused", arguments: ["nprofile", "nevent", "naddr"])
    func truncatedPayloads(prefix: String) throws {
        let whole = record(0, try bytes(pubkey)) + record(2, try bytes(pubkey)) + record(3, kind(30023))

        // A type byte with nothing behind it, and a record shorter than it says.
        for payload in [whole + Data([1]), whole + Data([1, 10, 0x77])] {
            let string = try Bech32.encode(hrp: prefix, data: payload)
            #expect(throws: NostrError.self) {
                try Bech32Entity(from: string)
            }
        }
    }

    @Test("A kind is read from four bytes, and from fewer")
    func kindWidths() throws {
        for (bytes, expected) in [(Data([0, 0, 0x75, 0x47]), 30023), (Data([0x75, 0x47]), 30023), (Data([1]), 1)] {
            let payload = record(0, Data("d".utf8)) + record(2, try self.bytes(pubkey)) + record(3, bytes)
            guard case .naddr(let address) = try Bech32Entity(from: try Bech32.encode(hrp: "naddr", data: payload)) else {
                Issue.record("Expected an naddr")
                continue
            }
            #expect(address.kind == expected)
        }

        let tooWide = record(0, Data("d".utf8)) + record(2, try bytes(pubkey)) + record(3, Data([0, 0, 0, 0x75, 0x47]))
        #expect(throws: NostrError.self) {
            try Bech32Entity(from: try Bech32.encode(hrp: "naddr", data: tooWide))
        }
    }

    @Test("A kind is written as four bytes")
    func kindIsFourBytes() throws {
        let address = try NAddr(identifier: "d", pubkey: pubkey, kind: 1)
        let payload = try Bech32.decode(try Bech32Entity.naddr(address).encoded).data

        #expect(payload.suffix(6) == record(3, Data([0, 0, 0, 1])))
    }

    @Test("A value too long for a record is not encoded")
    func oversizedValues() throws {
        let address = try NAddr(identifier: String(repeating: "x", count: 256), pubkey: pubkey, kind: 30023)
        #expect(throws: NostrError.self) {
            try Bech32Entity.naddr(address).encoded
        }

        let longest = try NAddr(identifier: String(repeating: "x", count: 255), pubkey: pubkey, kind: 30023)
        guard case .naddr(let decoded) = try Bech32Entity(from: try Bech32Entity.naddr(longest).encoded) else {
            Issue.record("Expected an naddr")
            return
        }
        #expect(decoded.identifier.count == 255)
    }

    @Test("An unknown prefix is no entity")
    func unknownPrefix() throws {
        let string = try Bech32.encode(hrp: "nfuture", data: Data(repeating: 0, count: 32))
        #expect(throws: NostrError.self) {
            try Bech32Entity(from: string)
        }
    }
}
