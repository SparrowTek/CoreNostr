//
//  PBKDF2Tests.swift
//  CoreNostrTests
//
//  PBKDF2-HMAC-SHA512 against values from another implementation (Python's
//  `hashlib.pbkdf2_hmac`, which is OpenSSL's). The first four are the vectors that
//  circulate for SHA-512 in the manner of RFC 6070.
//

import Testing
import Foundation
@testable import CoreNostr

@Suite("PBKDF2-HMAC-SHA512")
struct PBKDF2Tests {
    struct Vector: Sendable, CustomTestStringConvertible {
        let password: String
        let salt: String
        let iterations: Int
        let keyLength: Int
        let key: String

        var testDescription: String { "\(iterations) iteration(s), \(keyLength) bytes" }
    }

    static let vectors = [
        Vector(password: "password", salt: "salt", iterations: 1, keyLength: 64,
               key: "867f70cf1ade02cff3752599a3a53dc4af34c7a669815ae5d513554e1c8cf252c02d470a285a0501bad999bfe943c08f050235d7d68b1da55e63f73b60a57fce"),
        Vector(password: "password", salt: "salt", iterations: 2, keyLength: 64,
               key: "e1d9c16aa681708a45f5c7c4e215ceb66e011a2e9f0040713f18aefdb866d53cf76cab2868a39b9f7840edce4fef5a82be67335c77a6068e04112754f27ccf4e"),
        Vector(password: "password", salt: "salt", iterations: 4096, keyLength: 64,
               key: "d197b1b33db0143e018b12f3d1d1479e6cdebdcc97c5c0f87f6902e072f457b5143f30602641b3d55cd335988cb36b84376060ecd532e039b742a239434af2d5"),
        Vector(password: "passwordPASSWORDpassword", salt: "saltSALTsaltSALTsaltSALTsaltSALTsalt", iterations: 4096, keyLength: 64,
               key: "8c0511f4c6e597c6ac6315d8f0362e225f3c501495ba23b868c005174dc4ee71115b59f9e60cd9532fa33e0f75aefe30225c583a186cd82bd4daea9724a3d3b8"),
        // Less than one block, and more than two
        Vector(password: "password", salt: "salt", iterations: 1, keyLength: 20,
               key: "867f70cf1ade02cff3752599a3a53dc4af34c7a6"),
        Vector(password: "password", salt: "salt", iterations: 3, keyLength: 130,
               key: "b6b07cb2cebf4ad84468391a543824fccffe0e0769dbe6bddf10a65673c4b648e612d44918f9ce9a19a1294cf5140628084ba994c3b21a4ef4741220b811c633cfc0641fccbcc4164f1bbfcb1f33f595ae9aa4a33ddcce570157775980362c0ee28aa340c842a3ae84710167aea2f9ba34833cbf66a8922e5f165d886868fd3fd426"),
        // Nothing at all, and bytes that end a C string
        Vector(password: "", salt: "", iterations: 1, keyLength: 64,
               key: "6d2ecbbbfb2e6dcd7056faf9af6aa06eae594391db983279a6bf27e0eb2286143ab0c996f33ca4b667e945829ea693340f2831797324e5f31df18ed171d18c97"),
        Vector(password: "pass\0word", salt: "sa\0lt", iterations: 4096, keyLength: 16,
               key: "9d9e9c4cd21fe4be24d5b8244c759665")
    ]

    @Test("The derived key is the one another implementation derives", arguments: vectors)
    func derivation(vector: Vector) throws {
        let key = try PBKDF2.pbkdf2SHA512(
            password: Data(vector.password.utf8),
            salt: Data(vector.salt.utf8),
            iterations: vector.iterations,
            keyLength: vector.keyLength
        )

        #expect(key.hex == vector.key)
        #expect(key.count == vector.keyLength)
    }

    @Test("A single iteration is a number of iterations like any other")
    func oneIteration() throws {
        // `2...iterations` used to be the loop's range: with one iteration it was no range.
        let key = try PBKDF2.pbkdf2SHA512(password: Data("password".utf8), salt: Data("salt".utf8), iterations: 1, keyLength: 32)

        #expect(key.hex == "867f70cf1ade02cff3752599a3a53dc4af34c7a669815ae5d513554e1c8cf252")
    }

    @Test("No iterations and no key are refused", arguments: [(0, 64), (-1, 64), (1, 0), (1, -64)])
    func invalidParameters(iterations: Int, keyLength: Int) {
        #expect(throws: NostrError.self) {
            try PBKDF2.pbkdf2SHA512(password: Data("password".utf8), salt: Data("salt".utf8), iterations: iterations, keyLength: keyLength)
        }
    }

    @Test("BIP-39's seed is this function with the phrase, \"mnemonic\" and 2048 rounds")
    func bip39Seed() throws {
        let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

        let seed = try PBKDF2.pbkdf2SHA512(password: Data(phrase.utf8), salt: Data("mnemonicTREZOR".utf8))

        #expect(seed.hex == "c55257c360c07c72029aebc1b53c05ed0362ada38ead3e3e9efa3708e53495531f09a6987599d18264c1e1c92f2cf141630c7a3c4ab7c81b2f001698e7463b04")
    }
}
