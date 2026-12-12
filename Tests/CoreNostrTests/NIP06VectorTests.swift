import Testing
@testable import CoreNostr
import Foundation

/// Official NIP-06 vectors from
/// <https://github.com/nostr-protocol/nips/blob/master/06.md> (also mirrored
/// at `claude/nips/06.md`). The derivation path is `m/44'/1237'/0'/0/0` —
/// the trailing `change` and `address_index` levels are *not* hardened,
/// which the previous implementation got wrong.
@Suite("NIP-06 Test Vectors")
struct NIP06VectorTests {
    /// One vector of the NIP, with every form it gives of the keys.
    struct Vector: Sendable, CustomTestStringConvertible {
        let mnemonic: String
        let privateKey: String
        let nsec: String
        let publicKey: String
        let npub: String

        var testDescription: String { "\(mnemonic.split(separator: " ").count)-word mnemonic" }
    }

    static let vectors = [
        Vector(
            mnemonic: "leader monkey parrot ring guide accident before fence cannon height naive bean",
            privateKey: "7f7ff03d123792d6ac594bfa67bf6d0c0ab55b6b1fdb6249303fe861f1ccba9a",
            nsec: "nsec10allq0gjx7fddtzef0ax00mdps9t2kmtrldkyjfs8l5xruwvh2dq0lhhkp",
            publicKey: "17162c921dc4d2518f9a101db33695df1afb56ab82f5ff3e5da6eec3ca5cd917",
            npub: "npub1zutzeysacnf9rru6zqwmxd54mud0k44tst6l70ja5mhv8jjumytsd2x7nu"
        ),
        Vector(
            mnemonic: "what bleak badge arrange retreat wolf trade produce cricket blur garlic valid proud rude strong choose busy staff weather area salt hollow arm fade",
            privateKey: "c15d739894c81a2fcfd3a2df85a0d2c0dbc47a280d092799f144d73d7ae78add",
            nsec: "nsec1c9wh8xy5eqdzln7n5t0ctgxjcrdug73gp5yj0x03gntn67h83twssdfhel",
            publicKey: "d41b22899549e1f3d335a31002cfd382174006e166d3e658e3a5eecdb6463573",
            npub: "npub16sdj9zv4f8sl85e45vgq9n7nsgt5qphpvmf7vk8r5hhvmdjxx4es8rq74h"
        )
    ]

    @Test("The mnemonic gives the keys of the NIP, in hex and in bech32", arguments: vectors)
    func derivation(vector: Vector) throws {
        let keyPair = try NIP06.deriveKeyPair(from: vector.mnemonic)

        #expect(keyPair.privateKey == vector.privateKey)
        #expect(keyPair.publicKey == vector.publicKey)
        #expect(try Bech32Entity.nsec(keyPair.privateKey).encoded == vector.nsec)
        #expect(try Bech32Entity.npub(keyPair.publicKey).encoded == vector.npub)
    }

    @Test("The bech32 forms of the NIP read back as its keys", arguments: vectors)
    func bech32Forms(vector: Vector) throws {
        guard case .nsec(let privateKey) = try Bech32Entity(from: vector.nsec),
              case .npub(let publicKey) = try Bech32Entity(from: vector.npub) else {
            Issue.record("The strings are an nsec and an npub")
            return
        }

        #expect(privateKey == vector.privateKey)
        #expect(publicKey == vector.publicKey)
        #expect(try KeyPair(privateKey: privateKey).publicKey == vector.publicKey)
    }

    @Test("The path is m/44'/1237'/account'/0/0: the last two levels are not hardened", arguments: vectors)
    func path(vector: Vector) throws {
        let seed = try BIP39.mnemonicToSeed(vector.mnemonic)
        let master = try BIP32.createMasterKey(from: seed)

        let key = try [BIP32.hardened(44), BIP32.hardened(1237), BIP32.hardened(0), 0, 0].reduce(master) { parent, index in
            try BIP32.deriveChild(parent, index: index)
        }
        #expect(key.key.hex == vector.privateKey)

        // Hardened to the end, as this library once derived: another key.
        let allHardened = try [44, 1237, 0, 0, 0].map(BIP32.hardened).reduce(master) { parent, index in
            try BIP32.deriveChild(parent, index: index)
        }
        #expect(allHardened.key.hex != vector.privateKey)
    }

    @Test("Account index varies the derived key")
    func accountIndexVaries() throws {
        let mnemonic = Self.vectors[0].mnemonic

        let acct0 = try NIP06.deriveKeyPair(from: mnemonic, account: 0)
        let acct1 = try NIP06.deriveKeyPair(from: mnemonic, account: 1)

        // Same mnemonic but different `account` must yield distinct keys.
        #expect(acct0.privateKey != acct1.privateKey)
        #expect(acct0.publicKey != acct1.publicKey)
        // Account 0 must still match vector 1 — the `account` parameter
        // changes only the third path level.
        #expect(acct0.privateKey == Self.vectors[0].privateKey)
    }

    @Test("Deriving is deterministic, and a passphrase gives another key")
    func deterministic() throws {
        let mnemonic = Self.vectors[0].mnemonic

        #expect(try NIP06.deriveKeyPair(from: mnemonic).privateKey == NIP06.deriveKeyPair(from: mnemonic).privateKey)
        #expect(try NIP06.deriveKeyPair(from: mnemonic, passphrase: "TREZOR").privateKey != Self.vectors[0].privateKey)
    }

    @Test("A generated key pair is the one its mnemonic derives")
    func generated() async throws {
        let (mnemonic, keyPair) = try NIP06.generateKeyPair()

        #expect(BIP39.isValidMnemonic(mnemonic))
        #expect(mnemonic.split(separator: " ").count == 24)
        #expect(try NIP06.deriveKeyPair(from: mnemonic).privateKey == keyPair.privateKey)
        #expect(try await NIP06.deriveKeyPairAsync(from: mnemonic).publicKey == keyPair.publicKey)
    }

    @Test("Random bytes come in the number asked for, and a negative number is refused")
    func randomBytes() throws {
        #expect(try NIP06.randomBytes(count: 32).count == 32)
        #expect(try NIP06.randomBytes(count: 0).isEmpty)
        #expect(try NIP06.randomBytes(count: 32) != NIP06.randomBytes(count: 32))
        #expect(throws: NostrError.self) {
            try NIP06.randomBytes(count: -1)
        }
    }
}
