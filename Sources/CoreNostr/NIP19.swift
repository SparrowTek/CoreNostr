import Foundation

/// NIP-19: bech32-encoded entities
/// https://github.com/nostr-protocol/nips/blob/master/19.md
///
/// Bech32 encoding provides a human-readable format for NOSTR identifiers
/// with built-in error detection. This makes sharing public keys, event IDs,
/// and other NOSTR data more user-friendly and less error-prone.
///
/// ## Supported Entity Types
/// - `npub`: Public keys (32 bytes)
/// - `nsec`: Private keys (32 bytes) - handle with care!
/// - `note`: Event IDs (32 bytes)
/// - `nprofile`: Public key with relay hints
/// - `nevent`: Event with metadata (relay hints, author, kind)
/// - `nrelay`: Relay URLs
/// - `naddr`: Replaceable event coordinates
///
/// ## Example Usage
/// ```swift
/// // Encode a public key
/// let npub = try Bech32Entity.npub(publicKey).encoded
/// // Result: "npub1..."
///
/// // Decode any bech32 string
/// let entity = try Bech32Entity(from: "npub1...")
/// ```
public enum Bech32Entity: Sendable {
    /// Public key encoded as npub
    case npub(String)
    
    /// Private key encoded as nsec - handle with extreme care!
    case nsec(String)
    
    /// Event ID encoded as note
    case note(String)
    
    /// Profile with public key and relay hints
    case nprofile(NProfile)
    
    /// Event with additional metadata
    case nevent(NEvent)
    
    /// Relay URL encoded for sharing
    case nrelay(String)
    
    /// Replaceable event coordinate
    case naddr(NAddr)
}

/// Profile information containing a public key and relay hints.
///
/// NProfile encodes a public key along with relay URLs where the user
/// can typically be found. This helps clients discover where to find
/// a user's events without having to query all known relays.
///
/// ## Example
/// ```swift
/// let profile = try NProfile(
///     pubkey: "abc123...",
///     relays: ["wss://relay.example.com", "wss://relay2.example.com"]
/// )
/// ```
public struct NProfile: Sendable {
    /// The user's public key in hexadecimal format (64 characters).
    public let pubkey: String
    
    /// Relay URLs where this user's events can be found.
    /// These are hints to help clients efficiently locate the user's content.
    public let relays: [String]
    
    /// Creates a new NProfile with validation.
    ///
    /// - Parameters:
    ///   - pubkey: The user's public key (64 hex characters)
    ///   - relays: Array of relay URLs (must use ws:// or wss://)
    /// - Throws: ``NostrError`` if pubkey or relay URLs are invalid
    public init(pubkey: String, relays: [String] = []) throws {
        try Validation.validatePublicKey(pubkey)
        for relay in relays {
            try Validation.validateRelayURL(relay)
        }
        self.pubkey = pubkey
        self.relays = relays
    }
}

/// Event reference with additional metadata.
///
/// NEvent encodes an event ID along with optional metadata that helps
/// clients efficiently locate and display the event. This includes relay
/// hints, the author's public key, and the event kind.
///
/// ## Example
/// ```swift
/// let event = try NEvent(
///     eventId: "abc123...",
///     relays: ["wss://relay.example.com"],
///     author: "def456...",
///     kind: 1
/// )
/// ```
public struct NEvent: Sendable {
    /// The event ID in hexadecimal format (64 characters).
    public let eventId: String
    
    /// Relay URLs where this event can be found.
    /// These are hints to help clients efficiently locate the event.
    public let relays: [String]?
    
    /// The author's public key (optional).
    /// Included to help clients display event previews without fetching.
    public let author: String?
    
    /// The event kind (optional).
    /// Helps clients determine how to render the event.
    public let kind: Int?
    
    /// Creates a new NEvent with validation.
    ///
    /// - Parameters:
    ///   - eventId: The event ID (64 hex characters)
    ///   - relays: Optional array of relay URLs where the event can be found
    ///   - author: Optional author public key (64 hex characters)
    ///   - kind: Optional event kind number
    /// - Throws: ``NostrError`` if eventId, author, or relay URLs are invalid
    public init(eventId: String, relays: [String]? = nil, author: String? = nil, kind: Int? = nil) throws {
        try Validation.validateEventId(eventId)
        if let author = author {
            try Validation.validatePublicKey(author)
        }
        if let relays = relays {
            for relay in relays {
                try Validation.validateRelayURL(relay)
            }
        }
        self.eventId = eventId
        self.relays = relays
        self.author = author
        self.kind = kind
    }
}

/// Replaceable event coordinate.
///
/// NAddr uniquely identifies a replaceable or parameterized replaceable event
/// using a combination of the author's public key, event kind, and an identifier.
/// This allows referencing events that may be updated over time while maintaining
/// a stable reference.
///
/// ## Example
/// ```swift
/// let addr = try NAddr(
///     identifier: "my-article",
///     pubkey: "abc123...",
///     kind: 30023,  // Long-form content
///     relays: ["wss://relay.example.com"]
/// )
/// ```
public struct NAddr: Sendable {
    /// The event's d-tag identifier.
    /// For parameterized replaceable events, this uniquely identifies the event
    /// within the author's events of the same kind.
    public let identifier: String
    
    /// The author's public key in hexadecimal format (64 characters).
    public let pubkey: String
    
    /// The event kind.
    /// Must be a replaceable or parameterized replaceable event kind.
    public let kind: Int
    
    /// Relay URLs where this event can be found.
    /// These are hints to help clients efficiently locate the event.
    public let relays: [String]?
    
    /// Creates a new NAddr with validation.
    ///
    /// - Parameters:
    ///   - identifier: The event's d-tag identifier
    ///   - pubkey: The author's public key (64 hex characters)
    ///   - kind: The event kind (typically 30000+)
    ///   - relays: Optional array of relay URLs where the event can be found
    /// - Throws: ``NostrError`` if pubkey or relay URLs are invalid
    public init(identifier: String, pubkey: String, kind: Int, relays: [String]? = nil) throws {
        try Validation.validatePublicKey(pubkey)
        if let relays = relays {
            for relay in relays {
                try Validation.validateRelayURL(relay)
            }
        }
        self.identifier = identifier
        self.pubkey = pubkey
        self.kind = kind
        self.relays = relays
    }
}

/// Bech32 encoding/decoding utilities for NOSTR entities.
///
/// This struct provides low-level bech32 encoding and decoding functionality
/// following the bech32 specification with NOSTR-specific adaptations.
/// Most users should use the higher-level `Bech32Entity` API instead.
///
/// ## Implementation Details
/// - Uses the standard bech32 character set
/// - Implements checksum calculation and verification
/// - Supports TLV (Type-Length-Value) encoding for complex entities
public struct Bech32: Sendable {
    private static let charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
    private static let generator: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
    
    /// Human-readable part (HRP) for each NOSTR entity type.
    ///
    /// The HRP identifies the type of data encoded in the bech32 string,
    /// allowing decoders to handle each type appropriately.
    public enum HRP: String, Sendable {
        /// Public key (32 bytes)
        case npub = "npub"
        
        /// Secret/private key (32 bytes) - handle with care!
        case nsec = "nsec"
        
        /// Event ID (32 bytes)
        case note = "note"
        
        /// Profile with TLV-encoded metadata
        case nprofile = "nprofile"
        
        /// Event with TLV-encoded metadata
        case nevent = "nevent"
        
        /// Relay URL
        case nrelay = "nrelay"
        
        /// Address for replaceable events
        case naddr = "naddr"
    }
    
    /// Encodes data with a human-readable part (HRP) into bech32 format.
    ///
    /// - Parameters:
    ///   - hrp: The human-readable part (e.g., "npub", "nsec")
    ///   - data: The data to encode
    /// - Returns: Bech32-encoded string
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if encoding fails
    public static func encode(hrp: String, data: Data) throws -> String {
        let words = try convertBits(from: Array(data), fromBits: 8, toBits: 5, pad: true)
        return try encode(hrp: hrp, words: words)
    }

    /// Encodes five-bit groups as they are, for formats whose payload is not a whole number of
    /// bytes (a Lightning invoice is one).
    ///
    /// - Parameters:
    ///   - hrp: The human-readable part.
    ///   - words: The payload, every value below 32.
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` for a value of 32 or more, or an unusable HRP.
    public static func encode(hrp: String, words: [UInt8]) throws -> String {
        let hrp = hrp.lowercased()
        try validate(hrp: hrp)
        guard words.allSatisfy({ $0 < 32 }) else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "A value does not fit in five bits")
        }
        let combined = words + createChecksum(hrp: hrp, values: words)
        return hrp + "1" + String(decoding: combined.map { alphabet[Int($0)] }, as: UTF8.self)
    }

    /// Decodes a bech32 string into its components.
    ///
    /// A string that mixes upper and lower case is refused, as BIP-173 requires: the checksum
    /// only protects a string that is all one or all the other.
    ///
    /// - Parameter string: The bech32-encoded string to decode
    /// - Returns: A tuple containing the HRP and decoded data
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if decoding fails or checksum is invalid
    public static func decode(_ string: String) throws -> (hrp: String, data: Data) {
        let (hrp, words) = try decodeWords(string)
        let bytes = try convertBits(from: words, fromBits: 5, toBits: 8, pad: false)
        return (hrp, Data(bytes))
    }

    /// Decodes a bech32 string into its HRP and its five-bit groups, checksum verified and removed.
    ///
    /// Unlike ``decode(_:)`` this does not regroup the payload into bytes, so it also reads
    /// formats whose payload is not a whole number of bytes. There is no limit on the length.
    ///
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if decoding fails or the checksum is invalid
    public static func decodeWords(_ string: String) throws -> (hrp: String, words: [UInt8]) {
        let bytes = Array(string.utf8)
        let hasLowercase = bytes.contains { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
        let hasUppercase = bytes.contains { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) }
        guard !(hasLowercase && hasUppercase) else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Mixed upper and lower case")
        }

        let lowercased = string.lowercased()
        guard let separatorIndex = lowercased.lastIndex(of: "1") else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "No separator character '1' found")
        }

        let hrp = String(lowercased[..<separatorIndex])
        try validate(hrp: hrp)

        let values = try lowercased[lowercased.index(after: separatorIndex)...].utf8.map { byte -> UInt8 in
            guard let value = alphabetValues[byte] else {
                throw NostrError.invalidBech32(entity: "bech32", reason: "Invalid character found in data part")
            }
            return value
        }

        let checksumLength = 6
        guard values.count >= checksumLength else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Data part too short for valid checksum")
        }

        let words = Array(values.dropLast(checksumLength))
        guard Array(values.suffix(checksumLength)) == createChecksum(hrp: hrp, values: words) else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Checksum verification failed")
        }

        return (hrp, words)
    }

    /// The alphabet as bytes, and the value of each of its characters.
    private static let alphabet = Array(charset.utf8)
    private static let alphabetValues: [UInt8: UInt8] = Dictionary(
        uniqueKeysWithValues: zip(alphabet, UInt8(0)...)
    )

    /// A human-readable part is one or more printable ASCII characters.
    private static func validate(hrp: String) throws {
        guard !hrp.isEmpty, hrp.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Invalid human-readable part")
        }
    }

    /// Polymod calculation for checksum
    private static func polymod(_ values: [UInt8]) -> UInt32 {
        var chk: UInt32 = 1
        for value in values {
            let b = chk >> 25
            chk = (chk & 0x1ffffff) << 5 ^ UInt32(value)
            for i in 0..<5 {
                chk ^= ((b >> i) & 1) != 0 ? generator[i] : 0
            }
        }
        return chk
    }
    
    /// Create checksum for HRP and data
    private static func createChecksum(hrp: String, values: [UInt8]) -> [UInt8] {
        var enc = hrpExpand(hrp)
        enc.append(contentsOf: values)
        enc.append(contentsOf: [0, 0, 0, 0, 0, 0])
        let mod = polymod(enc) ^ 1
        var ret: [UInt8] = []
        for i in 0..<6 {
            ret.append(UInt8((mod >> (5 * (5 - i))) & 31))
        }
        return ret
    }
    
    /// Expand HRP for checksum calculation
    private static func hrpExpand(_ hrp: String) -> [UInt8] {
        let bytes = Array(hrp.utf8)
        return bytes.map { $0 >> 5 } + [0] + bytes.map { $0 & 31 }
    }
    
    /// Convert between bit groups
    static func convertBits(from: [UInt8], fromBits: Int, toBits: Int, pad: Bool) throws -> [UInt8] {
        var acc = 0
        var bits = 0
        var ret: [UInt8] = []
        let maxv = (1 << toBits) - 1
        let maxAcc = (1 << (fromBits + toBits - 1)) - 1
        
        for value in from {
            if (value >> fromBits) != 0 {
                throw NostrError.invalidBech32(entity: "bech32", reason: "Invalid data for 5-bit to 8-bit conversion")
            }
            acc = ((acc << fromBits) | Int(value)) & maxAcc
            bits += fromBits
            while bits >= toBits {
                bits -= toBits
                ret.append(UInt8((acc >> bits) & maxv))
            }
        }
        
        if pad {
            if bits > 0 {
                ret.append(UInt8((acc << (toBits - bits)) & maxv))
            }
        } else if bits >= fromBits {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Invalid padding bits in last byte")
        } else if ((acc << (toBits - bits)) & maxv) != 0 {
            throw NostrError.invalidBech32(entity: "bech32", reason: "Invalid padding bits in last byte")
        }
        
        return ret
    }
}

// MARK: - Bech32Entity Encoding/Decoding

public extension Bech32Entity {
    /// Encodes this entity to its bech32 string representation.
    ///
    /// The encoding format depends on the entity type:
    /// - Simple entities (npub, nsec, note) are the 32 bytes themselves
    /// - Complex entities (nprofile, nevent, naddr, nrelay) use TLV encoding
    ///
    /// ## Example
    /// ```swift
    /// let pubkey = "abc123..."
    /// let npub = try Bech32Entity.npub(pubkey).encoded
    /// // Result: "npub1..."
    /// ```
    ///
    /// - Returns: The bech32-encoded string
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if encoding fails: a key or an
    ///   id that is not 32 bytes of hex, a relay that is not a relay URL, a value too long
    ///   for a TLV record
    var encoded: String {
        get throws {
            switch self {
            case .npub(let pubkey):
                return try Bech32.encode(
                    hrp: Bech32.HRP.npub.rawValue,
                    data: Self.thirtyTwoBytes(hex: pubkey, entity: "npub", field: "A public key")
                )

            case .nsec(let privkey):
                return try Bech32.encode(
                    hrp: Bech32.HRP.nsec.rawValue,
                    data: Self.thirtyTwoBytes(hex: privkey, entity: "nsec", field: "A private key")
                )

            case .note(let eventId):
                return try Bech32.encode(
                    hrp: Bech32.HRP.note.rawValue,
                    data: Self.thirtyTwoBytes(hex: eventId, entity: "note", field: "An event id")
                )

            case .nprofile(let profile):
                var tlv = Data()
                try Self.append(.special, Self.thirtyTwoBytes(hex: profile.pubkey, entity: "nprofile", field: "A public key"), entity: "nprofile", to: &tlv)
                for relay in profile.relays {
                    try Self.append(.relay, Data(relay.utf8), entity: "nprofile", to: &tlv)
                }
                return try Bech32.encode(hrp: Bech32.HRP.nprofile.rawValue, data: tlv)

            case .nevent(let event):
                var tlv = Data()
                try Self.append(.special, Self.thirtyTwoBytes(hex: event.eventId, entity: "nevent", field: "An event id"), entity: "nevent", to: &tlv)
                for relay in event.relays ?? [] {
                    try Self.append(.relay, Data(relay.utf8), entity: "nevent", to: &tlv)
                }
                if let author = event.author {
                    try Self.append(.author, Self.thirtyTwoBytes(hex: author, entity: "nevent", field: "An author's public key"), entity: "nevent", to: &tlv)
                }
                if let kind = event.kind {
                    try Self.append(.kind, Self.kindBytes(kind, entity: "nevent"), entity: "nevent", to: &tlv)
                }
                return try Bech32.encode(hrp: Bech32.HRP.nevent.rawValue, data: tlv)

            case .nrelay(let url):
                guard Validation.isValidRelayURL(url) else {
                    throw NostrError.invalidBech32(entity: "nrelay", reason: "Not a relay URL")
                }
                var tlv = Data()
                try Self.append(.special, Data(url.utf8), entity: "nrelay", to: &tlv)
                return try Bech32.encode(hrp: Bech32.HRP.nrelay.rawValue, data: tlv)

            case .naddr(let addr):
                var tlv = Data()
                try Self.append(.special, Data(addr.identifier.utf8), entity: "naddr", to: &tlv)
                for relay in addr.relays ?? [] {
                    try Self.append(.relay, Data(relay.utf8), entity: "naddr", to: &tlv)
                }
                try Self.append(.author, Self.thirtyTwoBytes(hex: addr.pubkey, entity: "naddr", field: "A public key"), entity: "naddr", to: &tlv)
                try Self.append(.kind, Self.kindBytes(addr.kind, entity: "naddr"), entity: "naddr", to: &tlv)
                return try Bech32.encode(hrp: Bech32.HRP.naddr.rawValue, data: tlv)
            }
        }
    }

    /// Creates a Bech32Entity by decoding a bech32 string.
    ///
    /// Automatically detects the entity type from the HRP and decodes accordingly.
    /// For complex entities (nprofile, nevent, naddr), TLV data is parsed to
    /// extract all embedded information.
    ///
    /// Where a TLV payload repeats a field that can only be there once — the profile's
    /// key, the event's id, an author, a kind — the **first** one counts, as it does in
    /// other implementations: one string then means the same thing everywhere.
    ///
    /// ## Example
    /// ```swift
    /// let entity = try Bech32Entity(from: "npub1...")
    /// switch entity {
    /// case .npub(let pubkey):
    ///     print("Public key: \(pubkey)")
    /// default:
    ///     break
    /// }
    /// ```
    ///
    /// - Parameter string: The bech32-encoded string to decode
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if decoding fails or format is invalid
    init(from string: String) throws {
        let (hrp, data) = try Bech32.decode(string)

        switch Bech32.HRP(rawValue: hrp) {
        case .npub:
            guard data.count == 32 else {
                throw NostrError.invalidBech32(entity: "npub", reason: "Public key must be 32 bytes, got \(data.count)")
            }
            self = .npub(data.hex)

        case .nsec:
            guard data.count == 32 else {
                throw NostrError.invalidBech32(entity: "nsec", reason: "Private key must be 32 bytes, got \(data.count)")
            }
            self = .nsec(data.hex)

        case .note:
            guard data.count == 32 else {
                throw NostrError.invalidBech32(entity: "note", reason: "Event ID must be 32 bytes, got \(data.count)")
            }
            self = .note(data.hex)

        case .nprofile:
            let records = try Self.records(in: data)
            guard let pubkey = Self.first(.special, in: records), pubkey.count == 32 else {
                throw NostrError.invalidBech32(entity: "nprofile", reason: "Missing required public key field")
            }
            self = .nprofile(try NProfile(pubkey: pubkey.hex, relays: Self.relays(in: records)))

        case .nevent:
            let records = try Self.records(in: data)
            guard let eventId = Self.first(.special, in: records), eventId.count == 32 else {
                throw NostrError.invalidBech32(entity: "nevent", reason: "Missing required event ID field")
            }
            let relays = Self.relays(in: records)
            let author = Self.first(.author, in: records).flatMap { $0.count == 32 ? $0.hex : nil }
            self = .nevent(try NEvent(
                eventId: eventId.hex,
                relays: relays.isEmpty ? nil : relays,
                // An author that is no public key is a hint that does not help, not a broken entity.
                author: author.flatMap { Validation.isValidPublicKey($0) ? $0 : nil },
                kind: Self.first(.kind, in: records).flatMap(Self.kind)
            ))

        case .nrelay:
            // The relay sits in a TLV record. Strings made by earlier versions of this
            // library hold the bare address instead; those are still read.
            let records = (try? Self.records(in: data)) ?? []
            let address = Self.first(.special, in: records) ?? data
            guard let url = String(data: address, encoding: .utf8), Validation.isValidRelayURL(url) else {
                throw NostrError.invalidBech32(entity: "nrelay", reason: "Invalid relay URL format")
            }
            self = .nrelay(url)

        case .naddr:
            let records = try Self.records(in: data)
            guard let identifier = Self.first(.special, in: records).flatMap({ String(data: $0, encoding: .utf8) }),
                  let pubkey = Self.first(.author, in: records), pubkey.count == 32,
                  let kind = Self.first(.kind, in: records).flatMap(Self.kind) else {
                throw NostrError.invalidBech32(entity: "naddr", reason: "Missing required fields: identifier, pubkey, or kind")
            }
            let relays = Self.relays(in: records)
            self = .naddr(try NAddr(identifier: identifier, pubkey: pubkey.hex, kind: kind, relays: relays.isEmpty ? nil : relays))

        case nil:
            throw NostrError.invalidBech32(entity: "bech32", reason: "Unknown HRP prefix: '\(hrp)'. Expected npub, nsec, note, nprofile, nevent, nrelay, or naddr")
        }
    }

    // MARK: TLV

    /// TLV type definitions
    private enum TLVType: UInt8 {
        case special = 0
        case relay = 1
        case author = 2
        case kind = 3
    }

    /// The bytes of a key or an id: exactly 32 of them, from exactly 64 hex characters.
    private static func thirtyTwoBytes(hex: String, entity: String, field: String) throws -> Data {
        guard hex.utf8.count == 64, let data = Data(hex: hex), data.count == 32 else {
            throw NostrError.invalidBech32(entity: entity, reason: "\(field) is 32 bytes: 64 hexadecimal characters")
        }
        return data
    }

    /// A kind as the 4-byte big-endian value NIP-19 specifies.
    private static func kindBytes(_ kind: Int, entity: String) throws -> Data {
        guard let kindValue = UInt32(exactly: kind) else {
            throw NostrError.invalidBech32(entity: entity, reason: "Kind must fit in an unsigned 32-bit integer")
        }
        return withUnsafeBytes(of: kindValue.bigEndian) { Data($0) }
    }

    /// Appends one TLV record. A value has to fit the one-byte length field.
    private static func append(_ type: TLVType, _ value: Data, entity: String, to payload: inout Data) throws {
        guard let length = UInt8(exactly: value.count) else {
            throw NostrError.invalidBech32(entity: entity, reason: "A value exceeds the 255-byte TLV limit")
        }
        payload.append(type.rawValue)
        payload.append(length)
        payload.append(value)
    }

    /// The records of a TLV payload in the order they stand, without those of a type this
    /// library has no name for (NIP-19 has readers ignore them).
    private static func records(in payload: Data) throws -> [(type: TLVType, value: Data)] {
        var records: [(type: TLVType, value: Data)] = []
        var rest = payload[...]
        while let type = rest.first {
            guard let length = rest.dropFirst().first.map(Int.init), rest.count >= 2 + length else {
                throw NostrError.invalidBech32(entity: "TLV", reason: "Invalid TLV format: insufficient data for length")
            }
            if let type = TLVType(rawValue: type) {
                records.append((type, Data(rest.dropFirst(2).prefix(length))))
            }
            rest = rest.dropFirst(2 + length)
        }
        return records
    }

    /// The value of the first record of a type.
    private static func first(_ type: TLVType, in records: [(type: TLVType, value: Data)]) -> Data? {
        records.first { $0.type == type }?.value
    }

    /// Every relay hint that is a relay URL. A hint is only a hint: one that is not a relay
    /// URL is left out rather than allowed to spoil the entity.
    private static func relays(in records: [(type: TLVType, value: Data)]) -> [String] {
        records.compactMap { record in
            guard record.type == .relay, let relay = String(data: record.value, encoding: .utf8),
                  Validation.isValidRelayURL(relay) else {
                return nil
            }
            return relay
        }
    }

    /// A kind from its big-endian bytes. NIP-19 writes four; shorter values are read too.
    /// `nil` as well where the value does not fit an `Int` (a 32-bit platform).
    private static func kind(from value: Data) -> Int? {
        guard (1...4).contains(value.count) else { return nil }
        return Int(exactly: value.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }
}

// MARK: - Convenience Extensions

public extension String {
    /// Attempts to decode this string as a bech32-encoded NOSTR entity.
    ///
    /// This is a convenience property that tries to decode the string without
    /// throwing errors. Useful for checking if a string is a valid bech32 entity.
    ///
    /// ## Example
    /// ```swift
    /// if let entity = "npub1...".bech32Entity {
    ///     switch entity {
    ///     case .npub(let pubkey):
    ///         print("Valid public key: \(pubkey)")
    ///     default:
    ///         break
    ///     }
    /// }
    /// ```
    ///
    /// - Returns: The decoded entity, or nil if decoding fails
    var bech32Entity: Bech32Entity? {
        try? Bech32Entity(from: self)
    }
}

public extension PublicKey {
    /// Encodes this public key as an npub bech32 string.
    ///
    /// ## Example
    /// ```swift
    /// let pubkey = "abc123..."
    /// let npub = try pubkey.npub
    /// // Result: "npub1..."
    /// ```
    ///
    /// - Returns: The npub-encoded string
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if encoding fails
    var npub: String {
        get throws {
            try Bech32Entity.npub(self).encoded
        }
    }
}

public extension PrivateKey {
    /// Encodes this private key as an nsec bech32 string.
    ///
    /// **⚠️ SECURITY WARNING**: Never share nsec strings! They contain
    /// your private key and grant full access to your NOSTR identity.
    ///
    /// ## Example
    /// ```swift
    /// let privkey = "def456..."
    /// let nsec = try privkey.nsec
    /// // Result: "nsec1..."
    /// ```
    ///
    /// - Returns: The nsec-encoded string
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if encoding fails
    var nsec: String {
        get throws {
            try Bech32Entity.nsec(self).encoded
        }
    }
}

public extension EventID {
    /// Encodes this event ID as a note bech32 string.
    ///
    /// ## Example
    /// ```swift
    /// let eventId = "789abc..."
    /// let note = try eventId.note
    /// // Result: "note1..."
    /// ```
    ///
    /// - Returns: The note-encoded string
    /// - Throws: ``NostrError/invalidBech32(entity:reason:)`` if encoding fails
    var note: String {
        get throws {
            try Bech32Entity.note(self).encoded
        }
    }
}