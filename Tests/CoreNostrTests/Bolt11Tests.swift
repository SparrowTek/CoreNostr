//
//  Bolt11Tests.swift
//  CoreNostrTests
//
//  The invoice reader against the specification's own examples, valid and invalid.
//

import Testing
import Foundation
@_spi(Testing) @testable import CoreNostr

@Suite("BOLT 11: reading Lightning invoices")
struct Bolt11Tests {
    /// The node every example of the specification pays.
    private let specPayee = "03e7156ae33b0a208d0744199163177e909e80176e55d97a2f221ede0f934dd9ad"
    private let specPaymentHash = "0001020304050607080900010203040506070809000102030405060708090102"
    private let specCreatedAt = Date(timeIntervalSince1970: 1_496_314_658)
    private let specListHash = "3925b6f67e2c340036ed12093dd44e0368df1b6ea26c53dbe4811f58fd5db8c1"
    private let specList = "One piece of chocolate cake, one icecream cone, one pickle, one slice of swiss cheese, one slice of salami, one lollypop, one piece of cherry pie, one sausage, one cupcake, and one slice of watermelon"

    // MARK: - The specification's valid examples

    @Test("A donation invoice names no amount")
    func donation() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.donation)

        #expect(invoice.network == .bitcoin)
        #expect(invoice.amountMillisats == nil)
        #expect(invoice.amountSats == nil)
        #expect(invoice.createdAt == specCreatedAt)
        #expect(invoice.paymentHash == specPaymentHash)
        #expect(invoice.memo == "Please consider supporting this project")
        #expect(invoice.descriptionHash == nil)
        #expect(invoice.expiry == 3_600)
        #expect(invoice.payeePublicKey == specPayee)
        #expect(invoice.string == Bolt11Vectors.donation)
    }

    @Test("An amount in micro-bitcoin and an expiry of a minute")
    func coffee() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.coffee)

        #expect(invoice.amountMillisats == 250_000_000)
        #expect(invoice.amountSats == 250_000)
        #expect(invoice.memo == "1 cup coffee")
        #expect(invoice.expiry == 60)
        #expect(invoice.expiresAt == specCreatedAt.addingTimeInterval(60))
        #expect(invoice.payeePublicKey == specPayee)
    }

    @Test("A description that is not ASCII")
    func nonsense() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.nonsense)

        #expect(invoice.amountMillisats == 250_000_000)
        #expect(invoice.memo == "ナンセンス 1杯")
        #expect(invoice.expiry == 60)
    }

    @Test("A hashed description is the SHA-256 of the text it stands for")
    func hashedDescription() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.hashedList)

        #expect(invoice.amountMillisats == 2_000_000_000)
        #expect(invoice.memo == nil)
        #expect(invoice.descriptionHash == specListHash)
        #expect(invoice.commits(to: specList))
        #expect(!invoice.commits(to: specList + " "))
        #expect(invoice.payeePublicKey == specPayee)
    }

    @Test("An invoice that carries its description commits to that text only")
    func memoCommitment() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.coffee)

        #expect(invoice.commits(to: "1 cup coffee"))
        #expect(!invoice.commits(to: "2 cups coffee"))
    }

    @Test("A testnet invoice says so")
    func testnet() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.testnet)

        #expect(invoice.network == .testnet)
        #expect(invoice.amountMillisats == 2_000_000_000)
        #expect(invoice.descriptionHash == specListHash)
        #expect(invoice.payeePublicKey == specPayee)
    }

    @Test("Fields this reader has no use for are passed over", arguments: [
        Bolt11Vectors.routingHints,
        Bolt11Vectors.fallbackP2SH,
        Bolt11Vectors.fallbackP2WPKH,
        Bolt11Vectors.fallbackP2WSH,
        Bolt11Vectors.fallbackP2TR
    ])
    func fallbacksAndRoutes(vector: String) throws {
        let invoice = try Bolt11Invoice(vector)

        #expect(invoice.network == .bitcoin)
        #expect(invoice.amountMillisats == 2_000_000_000)
        #expect(invoice.paymentHash == specPaymentHash)
        #expect(invoice.descriptionHash == specListHash)
        #expect(invoice.payeePublicKey == specPayee)
    }

    @Test("An amount in pico-bitcoin is read to the millisatoshi")
    func picoBitcoin() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.picoBitcoin)

        #expect(invoice.amountMillisats == 967_878_534)
        #expect(invoice.amountSats == 967_878)
        #expect(invoice.createdAt == Date(timeIntervalSince1970: 1_572_468_703))
        #expect(invoice.paymentHash == "462264ede7e14047e9b249da94fefc47f41f7d02ee9b091815a5506bc8abf75f")
        #expect(invoice.memo == "Blockstream Store: 88.85 USD for Blockstream Ledger Nano S x 1, \"Back In My Day\" Sticker x 2, \"I Got Lightning Working\" Sticker x 2 and 1 more items")
        #expect(invoice.expiry == 604_800)
    }

    @Test("Upper case, lower case and unknown fields read the same")
    func caseAndUnknownFields() throws {
        let lower = try Bolt11Invoice(Bolt11Vectors.coffeeBeans)
        let upper = try Bolt11Invoice(Bolt11Vectors.upperCase)
        let withUnknownFields = try Bolt11Invoice(Bolt11Vectors.ignoredFields)

        #expect(lower.amountMillisats == 2_500_000_000)
        #expect(lower.memo == "coffee beans")
        #expect(upper == lower)
        #expect(upper.string == Bolt11Vectors.coffeeBeans)

        #expect(withUnknownFields.amountMillisats == lower.amountMillisats)
        #expect(withUnknownFields.memo == lower.memo)
        #expect(withUnknownFields.paymentHash == lower.paymentHash)
        #expect(withUnknownFields.payeePublicKey == specPayee)
    }

    @Test("Payment metadata does not get in the way")
    func paymentMetadata() throws {
        let invoice = try Bolt11Invoice(Bolt11Vectors.paymentMetadata)

        #expect(invoice.amountMillisats == 1_000_000_000)
        #expect(invoice.memo == "payment metadata inside")
        #expect(invoice.payeePublicKey == specPayee)
    }

    @Test("A high-S signature is accepted when the payee's key is recovered from it")
    func highSRecovery() throws {
        // The donation example with the S of its signature negated. It still recovers a
        // key — another one, since the recovery flag was left as it was.
        let invoice = try Bolt11Invoice(Bolt11Vectors.highSRecovery)

        #expect(invoice.memo == "Please consider supporting this project")
        #expect(invoice.paymentHash == specPaymentHash)
        #expect(invoice.payeePublicKey.count == 66)
    }

    @Test("Feature bits are the paying wallet's to judge")
    func unknownFeature() throws {
        // The specification counts this invoice as invalid *for payment*: it requires a
        // feature nobody knows. Nothing is paid here, and what it asks for reads fine.
        let invoice = try Bolt11Invoice(InvalidBolt11Vectors.unknownEvenFeature)

        #expect(invoice.amountMillisats == 2_500_000_000)
        #expect(invoice.memo == "coffee beans")
        #expect(invoice.payeePublicKey == specPayee)
    }

    // MARK: - The specification's invalid examples

    @Test("An invoice that breaks a rule of the specification is refused", arguments: [
        (InvalidBolt11Vectors.payeeFieldOfWrongLength, Bolt11Error.malformed(.fieldLength)),
        (InvalidBolt11Vectors.missingPaymentHash, .malformed(.paymentHash)),
        (InvalidBolt11Vectors.twoDistinctPaymentHashes, .malformed(.paymentHash)),
        (InvalidBolt11Vectors.samePaymentHashTwice, .malformed(.paymentHash)),
        (InvalidBolt11Vectors.twoPaymentSecrets, .malformed(.paymentSecret)),
        (InvalidBolt11Vectors.missingPaymentSecret, .malformed(.paymentSecret)),
        (InvalidBolt11Vectors.badChecksum, .notAnInvoice),
        (InvalidBolt11Vectors.noSeparator, .notAnInvoice),
        (InvalidBolt11Vectors.mixedCase, .notAnInvoice),
        (InvalidBolt11Vectors.unrecoverableSignature, .invalidSignature),
        // This one breaks two rules: its signature is in high-S form although it names its
        // payee, and it carries its payment secret twice. The fields are read first.
        (InvalidBolt11Vectors.highSWithNamedPayee, .malformed(.paymentSecret)),
        (InvalidBolt11Vectors.tooShort, .truncated),
        (InvalidBolt11Vectors.invalidMultiplier, .invalidAmount),
        (InvalidBolt11Vectors.subMillisatoshi, .invalidAmount)
    ])
    func invalidExamples(vector: String, expected: Bolt11Error) {
        #expect(throws: expected) {
            try Bolt11Invoice(vector)
        }
    }

    // MARK: - A payee named in the invoice

    private let nodeKey = Data(repeating: 0x42, count: 32)

    /// The order of the secp256k1 group, big-endian.
    private let groupOrder: [UInt8] = [
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
        0xBA, 0xAE, 0xDC, 0xE6, 0xAF, 0x48, 0xA0, 0x3B, 0xBF, 0xD2, 0x5E, 0x8C, 0xD0, 0x36, 0x41, 0x41
    ]

    /// `invoice` with the S of its signature replaced by the group order minus S: the same
    /// signature in its other, "high-S" form.
    private func negatingS(of invoice: String) throws -> String {
        let (hrp, words) = try Bech32.decodeWords(invoice)
        var signature = try Bech32.convertBits(from: Array(words.suffix(104)), fromBits: 5, toBits: 8, pad: false)
        try #require(signature.count == 65)

        var borrow = 0
        for index in (32..<64).reversed() {
            let difference = Int(groupOrder[index - 32]) - Int(signature[index]) - borrow
            signature[index] = UInt8(truncatingIfNeeded: difference & 0xFF)
            borrow = difference < 0 ? 1 : 0
        }

        let rewritten = try Bech32.convertBits(from: signature, fromBits: 8, toBits: 5, pad: true)
        return try Bech32.encode(hrp: hrp, words: Array(words.dropLast(104)) + rewritten)
    }

    @Test("An invoice that names its payee is checked against that key")
    func namedPayee() throws {
        let key = try Bolt11Invoice.nodeKey(for: nodeKey)
        let named = try Bolt11Invoice(Bolt11Invoice.write(
            amountMillisats: 21_000, purpose: .memo("x"), payee: key, signingKey: nodeKey
        ))
        let recovered = try Bolt11Invoice(Bolt11Invoice.write(
            amountMillisats: 21_000, purpose: .memo("x"), signingKey: nodeKey
        ))

        #expect(named.payeePublicKey == key.hex)
        #expect(recovered.payeePublicKey == key.hex)
    }

    @Test("An invoice that names a payee who did not sign it is refused")
    func wrongNamedPayee() throws {
        let someoneElse = try Bolt11Invoice.nodeKey(for: Data(repeating: 0x43, count: 32))
        let text = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .memo("x"), payee: someoneElse, signingKey: nodeKey)

        #expect(throws: Bolt11Error.invalidSignature) {
            try Bolt11Invoice(text)
        }
    }

    @Test("A named payee that is no point on the curve is refused")
    func namedPayeeOffCurve() throws {
        let text = try Bolt11Invoice.write(
            amountMillisats: 21_000, purpose: .memo("x"), payee: Data(repeating: 0xFF, count: 33), signingKey: nodeKey
        )

        #expect(throws: Bolt11Error.invalidSignature) {
            try Bolt11Invoice(text)
        }
    }

    @Test("A high-S signature is refused when the invoice names its payee, and accepted when it does not")
    func highSSignatures() throws {
        let key = try Bolt11Invoice.nodeKey(for: nodeKey)
        let named = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .memo("x"), payee: key, signingKey: nodeKey)
        let unnamed = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .memo("x"), signingKey: nodeKey)

        #expect(throws: Bolt11Error.invalidSignature) {
            try Bolt11Invoice(try negatingS(of: named))
        }
        #expect(try Bolt11Invoice(try negatingS(of: unnamed)).amountMillisats == 21_000)
        // Negating twice is the signature it was.
        #expect(try negatingS(of: try negatingS(of: named)) == named)
    }

    // MARK: - Invoices from the wild

    @Test("An invoice issued by a wallet in 2024")
    func walletInvoice() throws {
        let invoice = try Bolt11Invoice("lnbc20u1pn2hnhmpp5hf964hhc77lf4vjpltdnuma0fdl2pp2afagzueg8h2gv8x2ju5tqdpzw3jhxarfdenjqnzyfvsxjm3qgfhk7um50gcqzzsxqyz5vqsp5a8ayrhgzyhgce6y49m9z5ypvngslkkajjfz8dx3qeg94gtl6dg9q9qxpqysgq53s3ddmvy0x2lq3jm06lh9eul0w8mtmgpct09g68uuketgw2xvsyfwmm6qjj9t7hrtu8ul859c93ggaz69quj9ltpszt4022cca6znsq9v2lmp")

        #expect(invoice.network == .bitcoin)
        #expect(invoice.amountMillisats == 2_000_000)
        #expect(invoice.amountSats == 2_000)
        #expect(invoice.paymentHash == "ba4baadef8f7be9ab241fadb3e6faf4b7ea0855d4f502e6507ba90c39952e516")
        #expect(invoice.payeePublicKey.hasPrefix("030a58b8"))
        #expect(invoice.payeePublicKey.hasSuffix("722677a3"))
        #expect(invoice.expiry == 86_400)
        #expect(invoice.isExpired(at: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(!invoice.isExpired(at: invoice.createdAt.addingTimeInterval(86_399)))
        #expect(invoice.isExpired(at: invoice.createdAt.addingTimeInterval(86_400)))
    }

    @Test("A lightning: prefix and surrounding white space are not part of the invoice")
    func uriPrefix() throws {
        let plain = try Bolt11Invoice(Bolt11Vectors.coffee)

        #expect(try Bolt11Invoice("lightning:" + Bolt11Vectors.coffee) == plain)
        #expect(try Bolt11Invoice("LIGHTNING:" + Bolt11Vectors.coffee.uppercased()) == plain)
        #expect(try Bolt11Invoice("  \(Bolt11Vectors.coffee)\n") == plain)
    }

    // MARK: - What is not an invoice

    @Test("Other bech32 strings are not invoices", arguments: [
        "",
        "lightning:",
        "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6",
        "lnurl1dp68gurn8ghj7um5v93kketj9ehx2amn9uh8wetvdskkkmn0wahz7mrww4excup0dajx2mrv92x9xp",
        "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4",
        "alice@example.com"
    ])
    func notAnInvoice(text: String) {
        #expect(throws: Bolt11Error.notAnInvoice) {
            try Bolt11Invoice(text)
        }
    }

    @Test("An invoice for a network nobody has heard of is refused")
    func unknownNetwork() throws {
        // A well-formed string whose prefix is `lnxx`.
        let words = try Bech32.decodeWords(Bolt11Vectors.donation).words
        let foreign = try Bech32.encode(hrp: "lnxx", words: words)

        #expect(throws: Bolt11Error.unknownNetwork) {
            try Bolt11Invoice(foreign)
        }
    }

    @Test("A change to any signed part of an invoice breaks it")
    func tampering() throws {
        // The same data under a prefix that asks for ten times as much.
        let words = try Bech32.decodeWords(Bolt11Vectors.coffee).words
        let inflated = try Bech32.encode(hrp: "lnbc25000u", words: words)

        // The key recovered for the altered text is some other key: the invoice no longer
        // pays the node that issued it.
        let payee = try? Bolt11Invoice(inflated).payeePublicKey
        #expect(payee != specPayee)
    }

    // MARK: - Amounts

    @Test("Every multiplier", arguments: [
        ("1", Int64(100_000_000_000)),
        ("1m", 100_000_000),
        ("1u", 100_000),
        ("1n", 100),
        ("10p", 1),
        ("2500u", 250_000_000),
        ("21000000", 2_100_000_000_000_000_000)
    ])
    func multipliers(amount: String, millisats: Int64) throws {
        let invoice = try Bolt11Invoice(resigned(prefix: "lnbc" + amount))
        #expect(invoice.amountMillisats == millisats)
    }

    @Test("An amount that is no amount is refused", arguments: [
        "0", "0u", "1x", "1mm", "15p", "1p", "92233720369", "99999999999999999999"
    ])
    func invalidAmounts(amount: String) throws {
        let text = try resigned(prefix: "lnbc" + amount)
        #expect(throws: Bolt11Error.invalidAmount) {
            try Bolt11Invoice(text)
        }
    }

    /// The donation example's data under another prefix. Its signature then belongs to some
    /// other key, which is all the same to tests that look at the amount.
    private func resigned(prefix: String) throws -> String {
        try Bech32.encode(hrp: prefix, words: try Bech32.decodeWords(Bolt11Vectors.donation).words)
    }

    // MARK: - Writing (test support)

    @Test("An invoice written for a test reads back as written")
    func writtenInvoice() throws {
        let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        let paymentHash = Data(repeating: 0x07, count: 32)
        let text = try Bolt11Invoice.write(
            amountMillisats: 21_000,
            purpose: .hash(of: "what it is for"),
            createdAt: createdAt,
            expiry: 600,
            paymentHash: paymentHash
        )
        let invoice = try Bolt11Invoice(text)

        #expect(text.hasPrefix("lnbc210n1"))
        #expect(invoice.amountMillisats == 21_000)
        #expect(invoice.createdAt == createdAt)
        #expect(invoice.expiry == 600)
        #expect(invoice.paymentHash == paymentHash.hex)
        #expect(invoice.commits(to: "what it is for"))
        #expect(invoice.memo == nil)
        #expect(invoice.payeePublicKey.count == 66)
    }

    @Test("Written amounts use the largest unit that fits", arguments: [
        (Int64(1), "lnbc10p1"),
        (100, "lnbc1n1"),
        (1_000, "lnbc10n1"),
        (100_000, "lnbc1u1"),
        (2_000_000, "lnbc20u1"),
        (100_000_000, "lnbc1m1"),
        (100_000_000_000, "lnbc11"),
        (123_456_789, "lnbc1234567890p1")
    ])
    func writtenAmounts(millisats: Int64, prefix: String) throws {
        let text = try Bolt11Invoice.write(amountMillisats: millisats, purpose: .memo("x"))

        #expect(text.hasPrefix(prefix))
        #expect(try Bolt11Invoice(text).amountMillisats == millisats)
    }

    @Test("Two keys sign two different payees")
    func writtenPayee() throws {
        let first = try Bolt11Invoice(Bolt11Invoice.write(
            amountMillisats: nil, purpose: .memo("a"), signingKey: Data(repeating: 1, count: 32)
        ))
        let second = try Bolt11Invoice(Bolt11Invoice.write(
            amountMillisats: nil, purpose: .memo("a"), signingKey: Data(repeating: 2, count: 32)
        ))

        #expect(first.amountMillisats == nil)
        #expect(first.memo == "a")
        #expect(first.payeePublicKey != second.payeePublicKey)
    }
}
