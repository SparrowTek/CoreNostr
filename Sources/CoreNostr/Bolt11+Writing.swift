//
//  Bolt11+Writing.swift
//  CoreNostr
//
//  Writing a Lightning invoice. Not part of the package's API: a Nostr client never
//  issues invoices. It exists so that tests — here and in the packages and apps built on
//  this one — can hold real, signed invoices in their hands instead of strings that only
//  look like them.
//
//      @_spi(Testing) import CoreNostr
//

import Foundation
import P256K

@_spi(Testing)
extension Bolt11Invoice {
    /// What an invoice says it is for.
    public enum Purpose: Sendable {
        /// The text itself, in a `d` field.
        case memo(String)
        /// The SHA-256 of a longer text, in an `h` field — how a zap invoice commits to its zap request.
        case hash(of: String)
    }

    /// Builds and signs an invoice.
    ///
    /// The result reads and verifies like any invoice, but no Lightning node stands behind
    /// it: it cannot be paid.
    ///
    /// - Parameters:
    ///   - network: The network the invoice claims to be for.
    ///   - amountMillisats: The amount, or nil for an invoice that names none.
    ///   - purpose: The description, or what its hash is made of.
    ///   - createdAt: The invoice's timestamp.
    ///   - expiry: Seconds the invoice is payable for; nil leaves the field out (an hour applies).
    ///   - paymentHash: Thirty-two bytes.
    ///   - payee: A compressed public key to name as the payee in an `n` field; nil leaves the
    ///     payee to be recovered from the signature.
    ///   - signingKey: The thirty-two bytes of the private key of the node the invoice claims to pay.
    /// - Returns: The invoice string, in lower case.
    public static func write(
        network: Network = .bitcoin,
        amountMillisats: Int64?,
        purpose: Purpose,
        createdAt: Date = Date(),
        expiry: Int? = nil,
        paymentHash: Data = Data(repeating: 0xAB, count: 32),
        payee: Data? = nil,
        signingKey: Data = Data(repeating: 0x42, count: 32)
    ) throws -> String {
        guard paymentHash.count == 32 else {
            throw NostrError.validationError(field: "paymentHash", reason: "A payment hash is 32 bytes")
        }
        guard payee.map({ $0.count == 33 }) ?? true else {
            throw NostrError.validationError(field: "payee", reason: "A compressed public key is 33 bytes")
        }

        var hrp = "ln" + network.rawValue
        if let amountMillisats {
            guard amountMillisats > 0 else {
                throw NostrError.validationError(field: "amount", reason: "An invoice's amount is above zero")
            }
            hrp += amount(amountMillisats)
        }

        var words = groups(of: UInt64(max(0, createdAt.unixSeconds)), count: 7)
        words += field(Tag.paymentHash, try fiveBit(paymentHash))
        words += field(Tag.paymentSecret, try fiveBit(Data(repeating: 0x11, count: 32)))
        switch purpose {
        case .memo(let text):
            words += field(Tag.description, try fiveBit(Data(text.utf8)))
        case .hash(let text):
            let digest: HashDigest = SHA256.hash(data: Data(text.utf8))
            words += field(Tag.descriptionHash, try fiveBit(Data(digest)))
        }
        if let expiry {
            words += field(Tag.expiry, minimalGroups(of: UInt64(max(0, expiry))))
        }
        if let payee {
            words += field(Tag.payee, try fiveBit(payee))
        }

        // The signature covers the human-readable part and the data, padded to whole bytes.
        let message = Data(hrp.utf8) + Data(try Bech32.convertBits(from: words, fromBits: 5, toBits: 8, pad: true))
        let digest: HashDigest = SHA256.hash(data: message)
        let signature = try P256K.Recovery.PrivateKey(dataRepresentation: signingKey)
            .signature(for: digest)
            .compactRepresentation
        words += try fiveBit(signature.signature + [UInt8(truncatingIfNeeded: signature.recoveryId)])

        return try Bech32.encode(hrp: hrp, words: words)
    }

    /// The amount with the largest multiplier that expresses it exactly.
    private static func amount(_ millisats: Int64) -> String {
        let units: [(millisats: Int64, suffix: String)] = [
            (100_000_000_000, ""), (100_000_000, "m"), (100_000, "u"), (100, "n")
        ]
        for unit in units where millisats.isMultiple(of: unit.millisats) {
            return "\(millisats / unit.millisats)\(unit.suffix)"
        }
        return "\(millisats)0p"
    }

    /// Field types, as the value of their bech32 letter.
    private enum Tag {
        static let paymentHash: UInt8 = 1        // p
        static let expiry: UInt8 = 6             // x
        static let description: UInt8 = 13       // d
        static let paymentSecret: UInt8 = 16     // s
        static let payee: UInt8 = 19             // n
        static let descriptionHash: UInt8 = 23   // h
    }

    /// The compressed public key of a node's private key: what an invoice it signs pays.
    public static func nodeKey(for signingKey: Data) throws -> Data {
        try P256K.Recovery.PrivateKey(dataRepresentation: signingKey).publicKey.dataRepresentation
    }

    /// A tagged field: its type, the length of its data in two groups, and the data.
    private static func field(_ tag: UInt8, _ data: [UInt8]) -> [UInt8] {
        [tag] + groups(of: UInt64(data.count), count: 2) + data
    }

    private static func fiveBit(_ data: Data) throws -> [UInt8] {
        try Bech32.convertBits(from: Array(data), fromBits: 8, toBits: 5, pad: true)
    }

    /// A number as exactly `count` five-bit groups, most significant first.
    private static func groups(of value: UInt64, count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt64($0) * 5)) & 31 }
    }

    /// A number in as few five-bit groups as hold it.
    private static func minimalGroups(of value: UInt64) -> [UInt8] {
        let significant = groups(of: value, count: 13).drop { $0 == 0 }
        return significant.isEmpty ? [0] : Array(significant)
    }
}
