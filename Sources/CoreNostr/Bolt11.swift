//
//  Bolt11.swift
//  CoreNostr
//
//  Reading a Lightning invoice (BOLT 11), as far as a Nostr client needs to:
//  what it asks for, what it commits to, who it pays, and when it stops being payable.
//

import Foundation
import P256K

/// A Lightning invoice that has been read and checked as BOLT 11 asks of a reader.
///
/// An invoice that can be built has a valid checksum, a known network, exactly one payment
/// hash and one payment secret, either a description or the hash of one, and a signature
/// that verifies — against the payee key it names, or else against the key recovered from
/// the signature itself.
///
/// What is **not** judged here is whether the invoice can be paid *by a given wallet*: its
/// feature bits and routing hints are the paying wallet's to read. This type is for
/// looking at an invoice before handing it on — how much it asks for and until when — and
/// for holding a zap receipt's invoice to what NIP-57 requires of it.
///
/// ```swift
/// let invoice = try Bolt11Invoice("lnbc20u1p…")
/// invoice.amountMillisats   // 2_000_000
/// invoice.descriptionHash   // "3925b6f6…" or nil
/// ```
public struct Bolt11Invoice: Sendable, Hashable {
    /// The network an invoice is for.
    public enum Network: String, Sendable, Hashable, CaseIterable {
        /// Bitcoin mainnet: `lnbc…`
        case bitcoin = "bc"
        /// Bitcoin testnet: `lntb…`
        case testnet = "tb"
        /// Bitcoin signet: `lntbs…`
        case signet = "tbs"
        /// Bitcoin regtest: `lnbcrt…`
        case regtest = "bcrt"
    }

    /// The invoice in lower case, without a `lightning:` prefix.
    public let string: String

    /// The network the invoice is for. Only ``Network/bitcoin`` invoices move real money.
    public let network: Network

    /// The amount asked for in millisatoshis; nil when the invoice leaves the amount to the payer.
    public let amountMillisats: Int64?

    /// When the invoice was made.
    public let createdAt: Date

    /// The payment hash, in hex.
    public let paymentHash: String

    /// The short description, when the invoice carries the text itself.
    public let memo: String?

    /// The SHA-256 the invoice commits to in place of a description, in hex.
    public let descriptionHash: String?

    /// How long after ``createdAt`` the invoice can be paid. BOLT 11's default is an hour.
    public let expiry: TimeInterval

    /// The node the invoice pays, as its compressed public key in hex: the key the invoice
    /// names, or the one its signature was made with.
    public let payeePublicKey: String

    /// The moment the invoice stops being payable.
    public var expiresAt: Date {
        createdAt.addingTimeInterval(expiry)
    }

    /// The amount in whole satoshis, rounded down; nil for an invoice without an amount.
    public var amountSats: Int64? {
        amountMillisats.map { $0 / 1_000 }
    }

    /// Whether the invoice can no longer be paid at `date`.
    public func isExpired(at date: Date = Date()) -> Bool {
        date >= expiresAt
    }

    /// Whether the invoice commits to exactly `description`: its description hash is the
    /// SHA-256 of the text's UTF-8 bytes, or — for an invoice that carries its description
    /// instead of a hash — the description is that text. This is what binds a zap invoice to
    /// its zap request.
    public func commits(to description: String) -> Bool {
        if let descriptionHash {
            let digest: HashDigest = SHA256.hash(data: Data(description.utf8))
            return descriptionHash == Data(digest).hex
        }
        return memo == description
    }

    /// Reads an invoice.
    ///
    /// - Parameter invoice: A BOLT 11 string in either case, with or without `lightning:` in front.
    /// - Throws: ``Bolt11Error`` when the string is not a valid invoice.
    public init(_ invoice: String) throws(Bolt11Error) {
        var text = invoice.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = text.firstIndex(of: ":"), text[..<colon].lowercased() == "lightning" {
            text = String(text[text.index(after: colon)...])
        }

        guard let (hrp, words) = try? Bech32.decodeWords(text) else {
            throw .notAnInvoice
        }
        let prefix = try Self.parse(humanReadablePart: hrp)

        // Seven groups of time, then tagged fields, then 104 groups of signature.
        guard words.count >= Layout.timestampWords + Layout.signatureWords else {
            throw .truncated
        }
        let signed = words.dropLast(Layout.signatureWords)
        let fields = try Fields(signed.dropFirst(Layout.timestampWords))

        self.string = text.lowercased()
        self.network = prefix.network
        self.amountMillisats = prefix.amountMillisats
        self.createdAt = Date(timeIntervalSince1970: TimeInterval(Self.integer(from: signed.prefix(Layout.timestampWords))))
        self.paymentHash = fields.paymentHash.hex
        self.memo = fields.memo
        self.descriptionHash = fields.descriptionHash?.hex
        self.expiry = fields.expiry ?? Layout.defaultExpiry
        self.payeePublicKey = try Self.payee(
            named: fields.payee,
            signature: Self.bytes(from: words.suffix(Layout.signatureWords)),
            // What was signed: the human-readable part as bytes, then the data without the
            // signature, padded with zero bits to whole bytes.
            message: Data(hrp.utf8) + Self.bytes(from: signed, padded: true)
        ).hex
    }

    // MARK: - Layout

    private enum Layout {
        static let timestampWords = 7
        static let signatureWords = 104
        static let hashWords = 52
        static let payeeWords = 53
        static let defaultExpiry: TimeInterval = 3_600
    }

    /// One whole bitcoin in millisatoshis.
    private static let millisatsPerBitcoin: Int64 = 100_000_000_000

    // MARK: - Human-readable part

    /// Splits `ln` + network + amount + multiplier.
    private static func parse(
        humanReadablePart hrp: String
    ) throws(Bolt11Error) -> (network: Network, amountMillisats: Int64?) {
        // An LNURL starts with the same two letters and is no invoice for any network.
        guard hrp.hasPrefix("ln"), hrp != LNURL.prefix else { throw .notAnInvoice }
        let rest = hrp.dropFirst(2)

        let prefix = rest.prefix { $0.isASCII && $0.isLetter }
        guard let network = Network(rawValue: String(prefix)) else { throw .unknownNetwork }

        let amount = rest.dropFirst(prefix.count)
        guard !amount.isEmpty else { return (network, nil) }

        // Digits, then at most one multiplier letter and nothing else.
        let digits = amount.prefix { $0.isASCII && $0.isNumber }
        let multiplier = amount.dropFirst(digits.count)
        guard multiplier.count <= 1, let value = Int64(digits) else { throw .invalidAmount }

        let millisats: Int64? = switch multiplier.first {
        case nil: scaled(value, by: millisatsPerBitcoin)
        case "m": scaled(value, by: millisatsPerBitcoin / 1_000)
        case "u": scaled(value, by: millisatsPerBitcoin / 1_000_000)
        case "n": scaled(value, by: millisatsPerBitcoin / 1_000_000_000)
        // A tenth of a millisatoshi cannot be paid: the last digit has to be 0.
        case "p": value.isMultiple(of: 10) ? value / 10 : nil
        default: nil
        }

        guard let millisats, millisats > 0 else { throw .invalidAmount }
        return (network, millisats)
    }

    private static func scaled(_ value: Int64, by factor: Int64) -> Int64? {
        let (product, overflowed) = value.multipliedReportingOverflow(by: factor)
        return overflowed ? nil : product
    }

    // MARK: - Tagged fields

    /// The tagged fields this reader cares about, checked as they are read.
    private struct Fields {
        let paymentHash: Data
        let memo: String?
        let descriptionHash: Data?
        let expiry: TimeInterval?
        let payee: Data?

        /// Field types, as the value of their bech32 letter.
        private enum Tag {
            static let paymentHash: UInt8 = 1        // p
            static let expiry: UInt8 = 6             // x
            static let description: UInt8 = 13       // d
            static let paymentSecret: UInt8 = 16     // s
            static let payee: UInt8 = 19             // n
            static let descriptionHash: UInt8 = 23   // h
        }

        init(_ words: ArraySlice<UInt8>) throws(Bolt11Error) {
            var remaining = words
            var paymentHashes: [Data] = []
            var paymentSecrets = 0
            var memos: [String] = []
            var descriptionHashes: [Data] = []
            var expiry: TimeInterval?
            var payee: Data?

            while let tag = remaining.first {
                // One group of type, two of length, then that many groups of data.
                let header = remaining.dropFirst().prefix(2)
                let length = Int(Bolt11Invoice.integer(from: header))
                let body = remaining.dropFirst(3).prefix(length)
                guard header.count == 2, body.count == length else { throw .truncated }
                remaining = remaining.dropFirst(3 + length)

                switch tag {
                case Tag.paymentHash:
                    guard length == Layout.hashWords else { throw .malformed(.fieldLength) }
                    paymentHashes.append(Bolt11Invoice.bytes(from: body))
                case Tag.paymentSecret:
                    guard length == Layout.hashWords else { throw .malformed(.fieldLength) }
                    paymentSecrets += 1
                case Tag.descriptionHash:
                    guard length == Layout.hashWords else { throw .malformed(.fieldLength) }
                    descriptionHashes.append(Bolt11Invoice.bytes(from: body))
                case Tag.payee:
                    guard length == Layout.payeeWords else { throw .malformed(.fieldLength) }
                    payee = payee ?? Bolt11Invoice.bytes(from: body)
                case Tag.description:
                    guard let text = String(data: Bolt11Invoice.bytes(from: body), encoding: .utf8) else {
                        throw .malformed(.description)
                    }
                    memos.append(text)
                case Tag.expiry:
                    // A writer puts the field it prefers first. A time too long to count is
                    // read as the longest one that can be.
                    let seconds = length <= 12 ? Bolt11Invoice.integer(from: body) : .max
                    expiry = expiry ?? TimeInterval(seconds)
                default:
                    // Routes, fallback addresses, feature bits, and whatever comes later.
                    continue
                }
            }

            guard paymentHashes.count == 1, let paymentHash = paymentHashes.first else {
                throw .malformed(.paymentHash)
            }
            guard paymentSecrets == 1 else {
                throw .malformed(.paymentSecret)
            }
            // A description or the hash of one, not both and not neither.
            guard memos.isEmpty != descriptionHashes.isEmpty else {
                throw .malformed(.description)
            }

            self.paymentHash = paymentHash
            self.memo = memos.first
            self.descriptionHash = descriptionHashes.first
            self.expiry = expiry
            self.payee = payee
        }
    }

    // MARK: - Signature

    /// Checks the invoice's signature and returns the payee's key.
    ///
    /// With a payee named in the invoice, the signature has to verify against that key and be
    /// in low-S form. Without one, the key is recovered from the signature — in either form.
    private static func payee(
        named payee: Data?,
        signature: Data,
        message: Data
    ) throws(Bolt11Error) -> Data {
        let digest: HashDigest = SHA256.hash(data: message)
        let compact = signature.prefix(64)
        guard signature.count == 65, let recoveryID = signature.last else { throw .invalidSignature }

        if let payee {
            guard let key = try? P256K.Signing.PublicKey(dataRepresentation: payee, format: .compressed),
                  let ecdsa = try? P256K.Signing.ECDSASignature(compactRepresentation: compact),
                  key.isValidSignature(ecdsa, for: digest) else {
                throw .invalidSignature
            }
            return payee
        }

        guard let recoverable = try? P256K.Recovery.ECDSASignature(
                  compactRepresentation: compact,
                  recoveryId: Int32(recoveryID)
              ),
              let key = try? P256K.Recovery.PublicKey(digest, signature: recoverable, format: .compressed) else {
            throw .invalidSignature
        }
        return key.dataRepresentation
    }

    // MARK: - Five-bit groups

    /// Up to twelve groups as one big-endian number.
    private static func integer(from words: some Collection<UInt8>) -> UInt64 {
        words.reduce(0) { ($0 << 5) | UInt64($1) }
    }

    /// The bytes of a run of five-bit groups.
    ///
    /// - Parameter padded: Whether bits left over at the end are filled up with zeros to one
    ///   more byte (what a signature is made over) or dropped (what a field's value is).
    private static func bytes(from words: some Collection<UInt8>, padded: Bool = false) -> Data {
        var accumulator: UInt16 = 0
        var bits = 0
        var bytes = Data(capacity: (words.count * 5 + 7) / 8)
        for word in words {
            accumulator = (accumulator << 5 | UInt16(word)) & 0x0FFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(truncatingIfNeeded: accumulator >> bits))
            }
        }
        if padded, bits > 0 {
            bytes.append(UInt8(truncatingIfNeeded: accumulator << (8 - bits)))
        }
        return bytes
    }
}

/// Why a string could not be read as a Lightning invoice.
public enum Bolt11Error: Error, Sendable, Equatable, LocalizedError {
    /// What an invoice has to carry and did not, or carried wrongly.
    public enum Requirement: Sendable, Equatable {
        /// Exactly one payment hash.
        case paymentHash
        /// Exactly one payment secret.
        case paymentSecret
        /// A description in UTF-8 or the hash of one, not both.
        case description
        /// A field of a fixed size has that size.
        case fieldLength
    }

    /// Not bech32, a failed checksum, or not an `ln…` string.
    case notAnInvoice
    /// An invoice for a network this reader does not know.
    case unknownNetwork
    /// The amount in the invoice's prefix is not one BOLT 11 allows.
    case invalidAmount
    /// The data ends before the fields and the signature it should hold.
    case truncated
    /// The invoice breaks a rule BOLT 11 has a reader enforce.
    case malformed(Requirement)
    /// The signature does not verify, or no key can be recovered from it.
    case invalidSignature

    public var errorDescription: String? {
        switch self {
        case .notAnInvoice: "This is not a Lightning invoice."
        case .unknownNetwork: "The invoice is for an unknown network."
        case .invalidAmount: "The invoice's amount cannot be read."
        case .truncated: "The invoice is incomplete."
        case .malformed: "The invoice is malformed."
        case .invalidSignature: "The invoice's signature is not valid."
        }
    }
}
