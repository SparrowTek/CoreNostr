import Testing
@testable import CoreNostr
import Foundation
import CryptoKit

/// BIP-39 against its reference vectors, and the checks that keep a mistyped
/// recovery phrase from quietly becoming the keys of some other wallet.
///
/// The English vectors are from
/// <https://github.com/trezor/python-mnemonic/blob/master/vectors.json>, where
/// every seed is derived with the passphrase "TREZOR"; the Japanese one is
/// from <https://github.com/bip32JP/bip32JP.github.io/blob/master/test_JP_BIP39.json>.
@Suite("BIP-39: Mnemonics")
struct BIP39Tests {

    /// One entry of the reference vectors.
    struct Vector: Sendable, CustomTestStringConvertible {
        let entropy: String
        let mnemonic: String
        let seed: String

        var testDescription: String {
            "\(mnemonic.split(separator: " ").count) words from \(entropy.prefix(8))…"
        }
    }

    static let vectors = [
        Vector(
            entropy: "00000000000000000000000000000000",
            mnemonic: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about",
            seed: "c55257c360c07c72029aebc1b53c05ed0362ada38ead3e3e9efa3708e53495531f09a6987599d18264c1e1c92f2cf141630c7a3c4ab7c81b2f001698e7463b04"
        ),
        Vector(
            entropy: "7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f",
            mnemonic: "legal winner thank year wave sausage worth useful legal winner thank yellow",
            seed: "2e8905819b8723fe2c1d161860e5ee1830318dbf49a83bd451cfb8440c28bd6fa457fe1296106559a3c80937a1c1069be3a3a5bd381ee6260e8d9739fce1f607"
        ),
        Vector(
            entropy: "80808080808080808080808080808080",
            mnemonic: "letter advice cage absurd amount doctor acoustic avoid letter advice cage above",
            seed: "d71de856f81a8acc65e6fc851a38d4d7ec216fd0796d0a6827a3ad6ed5511a30fa280f12eb2e47ed2ac03b5c462a0358d18d69fe4f985ec81778c1b370b652a8"
        ),
        Vector(
            entropy: "ffffffffffffffffffffffffffffffff",
            mnemonic: "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong",
            seed: "ac27495480225222079d7be181583751e86f571027b0497b5b5d11218e0a8a13332572917f0f8e5a589620c6f15b11c61dee327651a14c34e18231052e48c069"
        ),
        Vector(
            entropy: "000000000000000000000000000000000000000000000000",
            mnemonic: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon agent",
            seed: "035895f2f481b1b0f01fcf8c289c794660b289981a78f8106447707fdd9666ca06da5a9a565181599b79f53b844d8a71dd9f439c52a3d7b3e8a79c906ac845fa"
        ),
        Vector(
            entropy: "0000000000000000000000000000000000000000000000000000000000000000",
            mnemonic: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon art",
            seed: "bda85446c68413707090a52022edd26a1c9462295029f2e60cd7c4f2bbd3097170af7a4d73245cafa9c3cca8d561a7c3de6f5d4a10be8ed2a5e608d68f92fcc8"
        )
    ]

    /// A valid phrase to spoil: the first NIP-06 vector.
    static let phrase = "leader monkey parrot ring guide accident before fence cannon height naive bean"

    // MARK: - The reference

    @Test("The word list is the reference English list")
    func testWordList() {
        // The SHA-256 of `english.txt` as BIP-39 publishes it: one word a
        // line, each line ended by a newline.
        let file = BIP39.wordlist.map { $0 + "\n" }.joined()
        let digest = Data(SHA256.hash(data: Data(file.utf8))).hex

        #expect(BIP39.wordlist.count == 2048)
        #expect(digest == "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda")
    }

    @Test("Entropy and mnemonic convert both ways", arguments: vectors)
    func testEntropyRoundTrip(_ vector: Vector) throws {
        let entropy = try #require(Data(hex: vector.entropy))

        #expect(try BIP39.entropyToMnemonic(entropy) == vector.mnemonic)
        #expect(try BIP39.mnemonicToEntropy(vector.mnemonic) == entropy)
        #expect(BIP39.isValidMnemonic(vector.mnemonic))
    }

    @Test("Seeds match the reference vectors", arguments: vectors)
    func testSeed(_ vector: Vector) throws {
        #expect(try BIP39.mnemonicToSeed(vector.mnemonic, passphrase: "TREZOR").hex == vector.seed)
    }

    @Test("A generated mnemonic is a valid one", arguments: [128, 160, 192, 224, 256])
    func testGeneratedMnemonic(strength: Int) throws {
        let mnemonic = try BIP39.generateMnemonic(strength: strength)

        #expect(mnemonic.split(separator: " ").count == strength / 32 * 3)
        #expect(try BIP39.mnemonicToEntropy(mnemonic).count == strength / 8)
    }

    // MARK: - Phrases that are not mnemonics

    @Test("A word from outside the list is refused, without being repeated in the error")
    func testUnknownWord() throws {
        let mistyped = Self.phrase.replacingOccurrences(of: "parrot", with: "parot")

        let error = try #require(throws: NostrError.self) {
            try BIP39.mnemonicToEntropy(mistyped)
        }
        guard case .validationError(let field, let reason) = error else {
            Issue.record("Expected a validation error, got \(error)")
            return
        }
        #expect(field == "mnemonic")
        // It says where to look, and nothing about what is there: errors get
        // logged, and a recovery phrase must not be.
        #expect(reason.contains("Word 3"))
        #expect(!"\(error)".contains("parot"))
        #expect(!error.localizedDescription.contains("parot"))
        #expect(!"\(error)".contains("leader"))
        #expect(!BIP39.isValidMnemonic(mistyped))
    }

    @Test(
        "A phrase of listed words whose checksum does not match is refused",
        arguments: [
            // A typo that lands on another word of the list.
            phrase.replacingOccurrences(of: " bean", with: " beach"),
            // Two words the wrong way round.
            "monkey leader parrot ring guide accident before fence cannon height naive bean",
            Array(repeating: "abandon", count: 12).joined(separator: " "),
            Array(repeating: "abandon", count: 24).joined(separator: " ")
        ]
    )
    func testWrongChecksum(_ mnemonic: String) {
        #expect(throws: NostrError.self) { try BIP39.mnemonicToEntropy(mnemonic) }
        #expect(throws: NostrError.self) { try BIP39.validateMnemonic(mnemonic) }
        #expect(!BIP39.isValidMnemonic(mnemonic))

        // And no seed, and so no keys, come out of it.
        #expect(throws: NostrError.self) { try BIP39.mnemonicToSeed(mnemonic) }
        #expect(throws: NostrError.self) { try NIP06.deriveKeyPair(from: mnemonic) }
    }

    @Test(
        "Only 12, 15, 18, 21 or 24 words make a mnemonic",
        arguments: [0, 1, 11, 13, 14, 23, 25, 33, 48]
    )
    func testWordCount(_ count: Int) {
        let mnemonic = Array(repeating: "abandon", count: count).joined(separator: " ")

        #expect(throws: NostrError.self) { try BIP39.mnemonicToEntropy(mnemonic) }
        #expect(throws: NostrError.self) { try BIP39.mnemonicToSeed(mnemonic) }
    }

    @Test("A phrase missing its last word is refused")
    func testTruncatedPhrase() {
        let truncated = Self.phrase.split(separator: " ").dropLast().joined(separator: " ")
        #expect(throws: NostrError.self) { try NIP06.deriveKeyPair(from: truncated) }
    }

    // MARK: - Phrases as people type them

    @Test(
        "Case and spacing do not change what a phrase means",
        arguments: [
            phrase.uppercased(),
            phrase.capitalized,
            "  \(phrase)\n",
            phrase.replacingOccurrences(of: " ", with: "  "),
            phrase.replacingOccurrences(of: " ", with: "\n"),
            phrase.replacingOccurrences(of: " ", with: "\t"),
            // An ideographic space, as a Japanese keyboard types it.
            phrase.replacingOccurrences(of: " ", with: "\u{3000}")
        ]
    )
    func testSloppyInput(_ typed: String) throws {
        #expect(try BIP39.mnemonicToEntropy(typed) == BIP39.mnemonicToEntropy(Self.phrase))
        #expect(try BIP39.mnemonicToSeed(typed) == BIP39.mnemonicToSeed(Self.phrase))

        // The keys are those of the NIP-06 vector, however it was typed.
        #expect(
            try NIP06.deriveKeyPair(from: typed).privateKey
                == "7f7ff03d123792d6ac594bfa67bf6d0c0ab55b6b1fdb6249303fe861f1ccba9a"
        )
    }

    // MARK: - Normalisation

    @Test("Mnemonic and passphrase are normalised (NFKD) before the seed is derived")
    func testJapaneseVector() throws {
        // A phrase from a word list that is not built in, so it goes in
        // unchecked. Its words are separated by ideographic spaces, and its
        // passphrase is made of characters that NFKD takes apart; the seed
        // only comes out right if both are normalised.
        let mnemonic = "あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あいこくしん　あおぞら"
        let passphrase = "㍍ガバヴァぱばぐゞちぢ十人十色"

        let seed = try BIP39.mnemonicToSeed(mnemonic, passphrase: passphrase, validate: false)

        #expect(seed.hex == "a262d6fb6122ecf45be09c50492b31f92e9beb7d9a845987a02cefda57a15f9c467a17872029a9e92299b5cbdf306e3a0ee620245cbd508959b6cb7ca637bd55")
        // With the check on, a phrase in a language this library has no list
        // for is not a mnemonic.
        #expect(throws: NostrError.self) { try BIP39.mnemonicToSeed(mnemonic, passphrase: passphrase) }
    }

    @Test("The same passphrase gives the same seed however its characters are composed")
    func testPassphraseComposition() throws {
        let precomposed = "caf\u{E9}"          // é as one scalar
        let decomposed = "cafe\u{301}"        // e followed by a combining acute
        #expect(Data(precomposed.utf8) != Data(decomposed.utf8))

        #expect(
            try BIP39.mnemonicToSeed(Self.phrase, passphrase: precomposed)
                == BIP39.mnemonicToSeed(Self.phrase, passphrase: decomposed)
        )
    }
}
