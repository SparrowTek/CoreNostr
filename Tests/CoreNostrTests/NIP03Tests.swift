//
//  NIP03Tests.swift
//  CoreNostrTests
//
//  NIP-03: OpenTimestamps attestations — what an `.ots` file is, what it says it
//  proves, and the tags of the event that carries it.
//

import Testing
import Foundation
@testable import CoreNostr

/// `.ots` files built byte by byte, after the layout of the OpenTimestamps reference
/// implementation (`DetachedTimestampFile`, `Timestamp`, `TimeAttestation`).
enum OTSFixture {
    static let eventID = "e71c6ea722987debdb60f81f9ea4f604b5ac0664120dd64fb9d23abc4ec7c323"

    /// `\0OpenTimestamps\0\0Proof\0` and eight fixed bytes.
    static let header: [UInt8] = [0x00] + Array("OpenTimestamps".utf8) + [0x00, 0x00] + Array("Proof".utf8)
        + [0x00, 0xbf, 0x89, 0xe2, 0xe8, 0x84, 0xe8, 0x92, 0x94]

    static let bitcoinTag: [UInt8] = [0x05, 0x88, 0x96, 0x0d, 0x73, 0xd7, 0x19, 0x01]
    static let pendingTag: [UInt8] = [0x83, 0xdf, 0xe3, 0x0d, 0x2e, 0xf9, 0x0c, 0x8e]
    static let litecoinTag: [UInt8] = [0x06, 0x86, 0x9a, 0x0d, 0x73, 0xd7, 0x1b, 0x45]

    /// A number, seven bits to a byte, the lowest first.
    static func number(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        repeat {
            let low = UInt8(value & 0x7f)
            value >>= 7
            bytes.append(value == 0 ? low : low | 0x80)
        } while value != 0
        return bytes
    }

    static func counted(_ bytes: [UInt8]) -> [UInt8] {
        number(UInt64(bytes.count)) + bytes
    }

    static func bitcoin(block height: UInt64) -> [UInt8] {
        [0x00] + bitcoinTag + counted(number(height))
    }

    static func pending(calendar: String) -> [UInt8] {
        [0x00] + pendingTag + counted(counted(Array(calendar.utf8)))
    }

    /// A file about a SHA-256 digest, followed by `timestamp`.
    static func file(digest: String = eventID, version: UInt8 = 1, timestamp: [UInt8]) throws -> Data {
        let digest = try #require(Data(hex: digest))
        return Data(header + [version, 0x08] + digest + timestamp)
    }

    /// The smallest proof there is: the digest itself is in a Bitcoin block header.
    static func minimal(digest: String = eventID, block: UInt64 = 810_391) throws -> Data {
        try file(digest: digest, timestamp: bitcoin(block: block))
    }

    /// A proof shaped like real ones: operations on the way to the block, and a
    /// calendar's promise beside it.
    static func realistic(digest: String = eventID) throws -> Data {
        try file(digest: digest, timestamp:
            [0xf0] + counted([0xde, 0xad, 0xbe, 0xef])      // append
            + [0x08]                                        // sha256
            + [0xff] + pending(calendar: "https://alice.btc.calendar.opentimestamps.org")
            + [0xf1] + counted([0x01, 0x02])                // prepend
            + [0x08]                                        // sha256
            + [0x08]
            + bitcoin(block: 810_391)
        )
    }
}

@Suite("NIP-03: OpenTimestamps")
struct NIP03Tests {
    private func attestation(_ data: Data, eventID: String = OTSFixture.eventID) -> NostrOpenTimestamps {
        NostrOpenTimestamps(eventId: eventID, otsData: data)
    }

    // MARK: - The file

    @Test("An .ots file begins with the OpenTimestamps header, not with \"OTS\"")
    func header() throws {
        #expect(OTSFixture.header.count == 31)
        #expect(attestation(try OTSFixture.minimal()).isValidOTSData())

        // What this library took for the magic bytes until now.
        let fake = Data([0x00, 0x4F, 0x54, 0x53, 0x01, 0x02, 0x03, 0x04])
        #expect(!attestation(fake).isValidOTSData())
        #expect(attestation(fake).proof == nil)
    }

    @Test("The smallest proof: a digest and the block that holds it")
    func minimalProof() throws {
        let proof = try #require(attestation(try OTSFixture.minimal()).proof)

        #expect(proof.digestAlgorithm == .sha256)
        #expect(proof.digest.hex == OTSFixture.eventID)
        #expect(proof.attestations == [.bitcoin(blockHeight: 810_391)])
        #expect(proof.bitcoinBlockHeights == [810_391])
    }

    @Test("A proof with operations and a second branch is read to its end")
    func realisticProof() throws {
        let proof = try #require(attestation(try OTSFixture.realistic()).proof)

        #expect(proof.digest.hex == OTSFixture.eventID)
        #expect(proof.attestations == [
            .pending(calendar: "https://alice.btc.calendar.opentimestamps.org"),
            .bitcoin(blockHeight: 810_391)
        ])
        #expect(proof.bitcoinBlockHeights == [810_391])
    }

    @Test("An attestation of a kind this library does not know is still an attestation")
    func unknownAttestation() throws {
        let litecoin = [0x00] + OTSFixture.litecoinTag + OTSFixture.counted(OTSFixture.number(2_500_000))
        let data = try OTSFixture.file(timestamp: [0xff] + litecoin + OTSFixture.bitcoin(block: 1))

        #expect(attestation(data).proof?.attestations == [.other, .bitcoin(blockHeight: 1)])
    }

    @Test("Other hashes are told apart by the length of their digest", arguments: [
        (UInt8(0x02), 20, NostrOpenTimestamps.DigestAlgorithm.sha1),
        (0x03, 20, .ripemd160),
        (0x08, 32, .sha256),
        (0x67, 32, .keccak256)
    ])
    func digestAlgorithms(tag: UInt8, length: Int, algorithm: NostrOpenTimestamps.DigestAlgorithm) {
        let data = Data(OTSFixture.header + [0x01, tag] + [UInt8](repeating: 0xab, count: length) + OTSFixture.bitcoin(block: 7))

        let proof = attestation(data).proof
        #expect(proof?.digestAlgorithm == algorithm)
        #expect(proof?.digest.count == length)
        #expect(algorithm.digestLength == length)
    }

    @Test("What is not a whole, well-formed file is no proof", arguments: [
        "empty", "header only", "no timestamp", "truncated digest", "another version", "unknown hash",
        "unknown operation", "truncated attestation", "bytes after the end", "height with bytes after it",
        "height beyond any block", "endless number", "append without an argument", "calendar with odd characters",
        "operation without a timestamp"
    ])
    func malformed(what: String) throws {
        let digest = [UInt8](repeating: 0xab, count: 32)
        let start = OTSFixture.header + [0x01, 0x08] + digest
        let bytes: [UInt8]
        switch what {
        case "empty": bytes = []
        case "header only": bytes = OTSFixture.header
        case "no timestamp": bytes = start
        case "truncated digest": bytes = OTSFixture.header + [0x01, 0x08] + digest.dropLast() 
        case "another version": bytes = OTSFixture.header + [0x02, 0x08] + digest + OTSFixture.bitcoin(block: 1)
        case "unknown hash": bytes = OTSFixture.header + [0x01, 0x09] + digest + OTSFixture.bitcoin(block: 1)
        case "unknown operation": bytes = start + [0x55] + OTSFixture.bitcoin(block: 1)
        case "truncated attestation": bytes = start + OTSFixture.bitcoin(block: 810_391).dropLast()
        case "bytes after the end": bytes = start + OTSFixture.bitcoin(block: 1) + [0x00]
        case "height with bytes after it": bytes = start + [0x00] + OTSFixture.bitcoinTag + OTSFixture.counted(OTSFixture.number(1) + [0x00])
        case "height beyond any block": bytes = start + OTSFixture.bitcoin(block: UInt64(UInt32.max) + 1)
        case "endless number": bytes = start + [0x00] + OTSFixture.bitcoinTag + OTSFixture.counted([UInt8](repeating: 0x80, count: 10))
        case "append without an argument": bytes = start + [0xf0, 0x00] + OTSFixture.bitcoin(block: 1)
        case "calendar with odd characters": bytes = start + OTSFixture.pending(calendar: "https://example.com/?q=1")
        case "operation without a timestamp": bytes = start + [0x08]
        default:
            Issue.record("No such case: \(what)")
            return
        }

        #expect(attestation(Data(bytes)).proof == nil)
        #expect(!attestation(Data(bytes)).isValidOTSData())
        #expect(!attestation(Data(bytes)).isProofOfEvent)
    }

    @Test("A file nested deeper than any real proof is refused, not followed")
    func depthLimit() throws {
        let deep = try OTSFixture.file(timestamp: [UInt8](repeating: 0x08, count: 10_000) + OTSFixture.bitcoin(block: 1))
        let shallow = try OTSFixture.file(timestamp: [UInt8](repeating: 0x08, count: 200) + OTSFixture.bitcoin(block: 1))

        #expect(attestation(deep).proof == nil)
        #expect(attestation(shallow).proof?.bitcoinBlockHeights == [1])
    }

    // MARK: - What NIP-03 asks of the proof

    @Test("The proof has to be of the event's id")
    func proofOfEvent() throws {
        let other = String(repeating: "ab", count: 32)

        #expect(attestation(try OTSFixture.minimal()).isProofOfEvent)
        #expect(attestation(try OTSFixture.realistic()).isProofOfEvent)
        #expect(attestation(try OTSFixture.minimal(), eventID: OTSFixture.eventID.uppercased()).isProofOfEvent)

        // A real proof — of something else.
        #expect(attestation(try OTSFixture.minimal(digest: other)).isValidOTSData())
        #expect(!attestation(try OTSFixture.minimal(digest: other)).isProofOfEvent)
        #expect(!attestation(try OTSFixture.minimal(), eventID: "not an id").isProofOfEvent)
    }

    @Test("A promise from a calendar is not an attestation by Bitcoin")
    func pendingOnly() throws {
        let data = try OTSFixture.file(timestamp: OTSFixture.pending(calendar: "https://bob.btc.calendar.opentimestamps.org"))

        #expect(attestation(data).isValidOTSData())
        #expect(attestation(data).proof?.bitcoinBlockHeights.isEmpty == true)
        #expect(!attestation(data).isProofOfEvent)
    }

    @Test("A digest of another hash than the id's is not the id")
    func otherHashSameLength() throws {
        let id = try #require(Data(hex: OTSFixture.eventID))
        let keccak = Data(OTSFixture.header + [0x01, 0x67] + id + OTSFixture.bitcoin(block: 1))

        #expect(attestation(keccak).isValidOTSData())
        #expect(!attestation(keccak).isProofOfEvent)
    }

    // MARK: - The event

    @Test("The event names the attested event's kind, as NIP-03 has it")
    func kindTag() throws {
        let data = try OTSFixture.minimal()
        let attestation = NostrOpenTimestamps(eventId: OTSFixture.eventID, eventKind: 1, relayURL: "wss://relay.example.com", otsData: data)

        let event = attestation.createEvent(pubkey: String(repeating: "ab", count: 32))

        #expect(event.kind == 1040)
        #expect(event.tags == [
            ["e", OTSFixture.eventID, "wss://relay.example.com"],
            ["k", "1"],
            ["alt", "opentimestamps attestation"]
        ])
        #expect(event.content == data.base64EncodedString())
        #expect(NostrOpenTimestamps.from(event: event) == attestation)
    }

    @Test("Without a kind there is no k tag, and an unreadable one is no kind")
    func kindTagOptional() throws {
        let data = try OTSFixture.minimal()
        let withoutKind = NostrOpenTimestamps(eventId: OTSFixture.eventID, otsData: data).createEvent(pubkey: String(repeating: "ab", count: 32))
        #expect(withoutKind.tags == [["e", OTSFixture.eventID], ["alt", "opentimestamps attestation"]])
        #expect(NostrOpenTimestamps.from(event: withoutKind)?.eventKind == nil)

        let oddKind = NostrEvent(pubkey: String(repeating: "ab", count: 32), kind: 1040, tags: [["e", OTSFixture.eventID], ["k", "note"]], content: data.base64EncodedString())
        #expect(NostrOpenTimestamps.from(event: oddKind)?.eventKind == nil)
        #expect(NostrOpenTimestamps.from(event: oddKind)?.isProofOfEvent == true)
    }

    @Test("The signed event carries the kind too")
    func signedEvent() throws {
        let keyPair = try KeyPair(privateKey: "0000000000000000000000000000000000000000000000000000000000000001")

        let event = try CoreNostr.createOpenTimestampsEvent(keyPair: keyPair, eventId: OTSFixture.eventID, eventKind: 30023, otsData: try OTSFixture.realistic())

        #expect(event.tags.contains(["k", "30023"]))
        #expect(try CoreNostr.verifyEvent(event))
        #expect(NostrOpenTimestamps.from(event: event)?.isProofOfEvent == true)
    }
}
