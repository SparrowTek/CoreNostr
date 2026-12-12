//
//  NostrOpenTimestamps.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// A NOSTR OpenTimestamps attestation implementing NIP-03 specification.
///
/// OpenTimestamps attestations are special events with kind 1040 that contain
/// a cryptographic proof from the OpenTimestamps protocol, proving that a specific
/// NOSTR event existed at a certain point in time by anchoring it to the Bitcoin blockchain.
///
/// ## Example
/// ```swift
/// let attestation = NostrOpenTimestamps(
///     eventId: "e71c6ea722987debdb60f81f9ea4f604b5ac0664120dd64fb9d23abc4ec7c323",
///     eventKind: 1,
///     relayURL: "wss://relay.example.com",
///     otsData: otsFileData
/// )
/// 
/// let event = attestation.createEvent(pubkey: userPubkey)
/// ```
///
/// What this type reads from a proof is what the proof *says*: which digest it is
/// about and which Bitcoin block it names (``proof``, ``isProofOfEvent``). Whether
/// that block really commits to the digest is for an OpenTimestamps verifier with
/// access to Bitcoin's block headers to establish.
public struct NostrOpenTimestamps: Codable, Hashable, Sendable {
    /// The event ID being attested to
    public let eventId: EventID
    
    /// The kind of the event being attested to, for the `k` tag, where it is known
    public let eventKind: Int?
    
    /// Optional relay URL where the attested event can be found
    public let relayURL: String?
    
    /// The raw OTS file data containing the Bitcoin attestation
    public let otsData: Data
    
    /// Creates a new OpenTimestamps attestation.
    ///
    /// - Parameters:
    ///   - eventId: The ID of the event being attested
    ///   - eventKind: The kind of that event, for the `k` tag NIP-03 has
    ///   - relayURL: Optional relay URL where the event can be found
    ///   - otsData: The raw OTS file data containing the Bitcoin attestation
    public init(eventId: EventID, eventKind: Int? = nil, relayURL: String? = nil, otsData: Data) {
        self.eventId = eventId
        self.eventKind = eventKind
        self.relayURL = relayURL
        self.otsData = otsData
    }
    
    /// Creates an OpenTimestamps attestation from a NostrEvent.
    ///
    /// - Parameter event: The event to parse (must be kind 1040)
    /// - Returns: An OpenTimestamps attestation if the event is valid, nil otherwise
    public static func from(event: NostrEvent) -> NostrOpenTimestamps? {
        guard event.kind == EventKind.openTimestamps.rawValue else {
            return nil
        }
        
        // Find the "e" tag containing the event ID
        guard let eventTag = event.tags.first(where: { $0.count >= 2 && $0[0] == "e" }),
              !eventTag[1].isEmpty else {
            return nil
        }
        
        let eventId = eventTag[1]
        let relayURL = eventTag.count > 2 && !eventTag[2].isEmpty ? eventTag[2] : nil
        let eventKind = event.tags.first { $0.count >= 2 && $0[0] == "k" }.flatMap { Int($0[1]) }
        
        // Decode the base64 content to get OTS data
        guard let otsData = Data(base64Encoded: event.content) else {
            return nil
        }
        
        return NostrOpenTimestamps(eventId: eventId, eventKind: eventKind, relayURL: relayURL, otsData: otsData)
    }
    
    /// Creates a NostrEvent from this OpenTimestamps attestation.
    ///
    /// - Parameters:
    ///   - pubkey: The public key of the event author
    ///   - createdAt: Creation timestamp (defaults to current time)
    /// - Returns: An unsigned NostrEvent ready for signing
    public func createEvent(pubkey: PublicKey, createdAt: Date = Date()) -> NostrEvent {
        var tags: [[String]] = []
        
        // Add the event reference tag
        if let relayURL = relayURL {
            tags.append(["e", eventId, relayURL])
        } else {
            tags.append(["e", eventId])
        }
        
        // NIP-03: the kind of the attested event
        if let eventKind {
            tags.append(["k", String(eventKind)])
        }
        
        // NIP-31: says what the event is to clients that do not know the kind
        tags.append(["alt", "opentimestamps attestation"])
        
        // Encode OTS data as base64 for the content
        let base64Content = otsData.base64EncodedString()
        
        return NostrEvent(
            pubkey: pubkey,
            createdAt: createdAt,
            kind: EventKind.openTimestamps.rawValue,
            tags: tags,
            content: base64Content
        )
    }
    
    /// Validates that the OTS data is a well-formed OTS file.
    ///
    /// The data has to begin as every `.ots` file does, name a digest, and read to
    /// its end as a timestamp. That makes it a proof of *something*; whether it is
    /// the proof NIP-03 asks for is what ``isProofOfEvent`` says.
    ///
    /// - Returns: True if the OTS data can be read, false otherwise
    public func isValidOTSData() -> Bool {
        proof != nil
    }
    
    /// The proof as read from ``otsData``: nil when the data is not a well-formed
    /// `.ots` file.
    public var proof: Proof? {
        try? Proof(reading: otsData)
    }
    
    /// Whether the proof is the one NIP-03 asks for: a proof of this event's id as
    /// its SHA-256 digest, naming at least one Bitcoin block.
    ///
    /// A proof of any other digest says nothing about the event, whoever published
    /// it. This does not establish that the block named commits to the digest — see
    /// the note on this type.
    public var isProofOfEvent: Bool {
        guard let proof, proof.digestAlgorithm == .sha256, let id = Data(hex: eventId) else {
            return false
        }
        return proof.digest == id && !proof.bitcoinBlockHeights.isEmpty
    }
    
    /// Gets the size of the OTS file data in bytes.
    ///
    /// - Returns: The size of the OTS data
    public var otsDataSize: Int {
        return otsData.count
    }
    
    /// Gets the base64-encoded representation of the OTS data.
    ///
    /// This is the same format used in the event content.
    ///
    /// - Returns: Base64-encoded OTS data
    public var base64EncodedOTSData: String {
        return otsData.base64EncodedString()
    }
}

// MARK: - Convenience Extensions

extension NostrOpenTimestamps {
    /// Creates an OpenTimestamps attestation from base64-encoded OTS data.
    ///
    /// - Parameters:
    ///   - eventId: The ID of the event being attested
    ///   - eventKind: The kind of that event, where it is known
    ///   - relayURL: Optional relay URL where the event can be found
    ///   - base64OTSData: The base64-encoded OTS file data
    /// - Returns: An OpenTimestamps attestation if the base64 data is valid, nil otherwise
    public static func fromBase64(
        eventId: EventID,
        eventKind: Int? = nil,
        relayURL: String? = nil,
        base64OTSData: String
    ) -> NostrOpenTimestamps? {
        guard let otsData = Data(base64Encoded: base64OTSData) else {
            return nil
        }
        return NostrOpenTimestamps(eventId: eventId, eventKind: eventKind, relayURL: relayURL, otsData: otsData)
    }
    
    /// Creates an OpenTimestamps attestation from an OTS file URL.
    ///
    /// This is a convenience method for loading OTS data from a file.
    ///
    /// - Parameters:
    ///   - eventId: The ID of the event being attested
    ///   - eventKind: The kind of that event, where it is known
    ///   - relayURL: Optional relay URL where the event can be found
    ///   - otsFileURL: The URL to the OTS file
    /// - Returns: An OpenTimestamps attestation if the file can be read, nil otherwise
    /// - Throws: File reading errors
    public static func fromFile(
        eventId: EventID,
        eventKind: Int? = nil,
        relayURL: String? = nil,
        otsFileURL: URL
    ) throws -> NostrOpenTimestamps? {
        let otsData = try Data(contentsOf: otsFileURL)
        return NostrOpenTimestamps(eventId: eventId, eventKind: eventKind, relayURL: relayURL, otsData: otsData)
    }
    
    /// Saves the OTS data to a file.
    ///
    /// - Parameter url: The URL where to save the OTS file
    /// - Throws: File writing errors
    public func saveOTSFile(to url: URL) throws {
        try otsData.write(to: url)
    }
}

// MARK: - Reading a proof

extension NostrOpenTimestamps {
    /// The hash an OpenTimestamps proof says its digest was made with.
    public enum DigestAlgorithm: UInt8, Sendable, Hashable {
        case sha1 = 0x02
        case ripemd160 = 0x03
        case sha256 = 0x08
        case keccak256 = 0x67
        
        /// The length of such a digest in bytes
        public var digestLength: Int {
            switch self {
            case .sha1, .ripemd160: 20
            case .sha256, .keccak256: 32
            }
        }
    }
    
    /// What a proof names as vouching for its digest.
    public enum Attestation: Sendable, Hashable {
        /// The Bitcoin block whose header commits to the digest
        case bitcoin(blockHeight: Int)
        
        /// A calendar server that has promised an attestation and may not have one yet
        case pending(calendar: String)
        
        /// Any other attestation: another chain, or a kind this library does not know
        case other
    }
    
    /// An `.ots` file, read: the digest it is a proof of and what it names as attesting it.
    public struct Proof: Sendable, Hashable {
        /// The hash the digest was made with
        public let digestAlgorithm: DigestAlgorithm
        
        /// The digest the proof is about
        public let digest: Data
        
        /// Everything the proof names as attesting the digest, in the order of the file
        public let attestations: [Attestation]
        
        /// The Bitcoin blocks the proof names
        public var bitcoinBlockHeights: [Int] {
            attestations.compactMap { attestation in
                if case .bitcoin(let blockHeight) = attestation { blockHeight } else { nil }
            }
        }
        
        /// How every `.ots` file begins.
        private static let header = Data([0x00] + Array("OpenTimestamps".utf8) + [0x00, 0x00] + Array("Proof".utf8) + [0x00, 0xbf, 0x89, 0xe2, 0xe8, 0x84, 0xe8, 0x92, 0x94])
        private static let majorVersion: UInt8 = 1
        
        fileprivate init(reading data: Data) throws(Malformed) {
            var reader = Reader(data)
            
            guard try reader.bytes(Self.header.count) == Self.header,
                  try reader.byte() == Self.majorVersion,
                  let algorithm = DigestAlgorithm(rawValue: try reader.byte()) else {
                throw Malformed()
            }
            
            self.digestAlgorithm = algorithm
            self.digest = try reader.bytes(algorithm.digestLength)
            self.attestations = try reader.timestamp()
            
            guard reader.isAtEnd else { throw Malformed() }
        }
    }
    
    /// The data is not an `.ots` file.
    fileprivate struct Malformed: Error {}
    
    /// Reads the bytes of an `.ots` file front to back.
    ///
    /// A timestamp is a tree: each node either names an attestation or applies an
    /// operation to the message so far and continues with a timestamp of the result.
    /// `0xff` before an entry says another entry of the same node follows it. Only
    /// the structure is read here — the operations are not carried out.
    private struct Reader {
        private var remaining: Data
        
        private static let bitcoinTag = Data([0x05, 0x88, 0x96, 0x0d, 0x73, 0xd7, 0x19, 0x01])
        private static let pendingTag = Data([0x83, 0xdf, 0xe3, 0x0d, 0x2e, 0xf9, 0x0c, 0x8e])
        private static let calendarCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._/:".utf8)
        
        private static let attestationTagLength = 8
        private static let maximumPayloadLength = 8192
        private static let maximumArgumentLength = 4096
        private static let maximumCalendarLength = 1000
        private static let maximumBlockHeight = UInt64(UInt32.max)
        private static let maximumDepth = 256
        
        init(_ data: Data) {
            remaining = data
        }
        
        var isAtEnd: Bool { remaining.isEmpty }
        
        mutating func byte() throws(Malformed) -> UInt8 {
            guard let byte = remaining.popFirst() else { throw Malformed() }
            return byte
        }
        
        mutating func bytes(_ count: Int) throws(Malformed) -> Data {
            guard remaining.count >= count else { throw Malformed() }
            defer { remaining = remaining.dropFirst(count) }
            return Data(remaining.prefix(count))
        }
        
        /// An unsigned number, seven bits to a byte, the lowest first.
        mutating func number() throws(Malformed) -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 63, by: 7) {
                let byte = try byte()
                value |= UInt64(byte & 0x7f) << UInt64(shift)
                if byte & 0x80 == 0 {
                    return value
                }
            }
            throw Malformed()
        }
        
        /// Bytes preceded by their count.
        mutating func counted(_ lengths: ClosedRange<Int>) throws(Malformed) -> Data {
            guard let count = Int(exactly: try number()), lengths.contains(count) else { throw Malformed() }
            return try bytes(count)
        }
        
        /// The attestations of the timestamp that begins here.
        mutating func timestamp(depth: Int = 0) throws(Malformed) -> [Attestation] {
            guard depth < Self.maximumDepth else { throw Malformed() }
            
            var attestations: [Attestation] = []
            var tag = try byte()
            while tag == 0xff {
                attestations += try entry(tagged: try byte(), depth: depth)
                tag = try byte()
            }
            return attestations + (try entry(tagged: tag, depth: depth))
        }
        
        private mutating func entry(tagged tag: UInt8, depth: Int) throws(Malformed) -> [Attestation] {
            switch tag {
            case 0x00:
                return [try attestation()]
            case 0xf0, 0xf1:
                // append, prepend: one argument
                _ = try counted(1...Self.maximumArgumentLength)
            case 0x02, 0x03, 0x08, 0x67, 0xf2, 0xf3:
                // sha1, ripemd160, sha256, keccak256, reverse, hexlify: none
                break
            default:
                throw Malformed()
            }
            return try timestamp(depth: depth + 1)
        }
        
        private mutating func attestation() throws(Malformed) -> Attestation {
            let tag = try bytes(Self.attestationTagLength)
            var payload = Reader(try counted(0...Self.maximumPayloadLength))
            
            switch tag {
            case Self.bitcoinTag:
                let height = try payload.number()
                guard payload.isAtEnd, height <= Self.maximumBlockHeight, let blockHeight = Int(exactly: height) else {
                    throw Malformed()
                }
                return .bitcoin(blockHeight: blockHeight)
            case Self.pendingTag:
                let calendar = try payload.counted(0...Self.maximumCalendarLength)
                guard payload.isAtEnd, calendar.allSatisfy(Self.calendarCharacters.contains) else {
                    throw Malformed()
                }
                return .pending(calendar: String(decoding: calendar, as: UTF8.self))
            default:
                return .other
            }
        }
    }
}
