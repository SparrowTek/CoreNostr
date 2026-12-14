import Testing
import Foundation
@testable import CoreNostr

@Suite("Security: Constant-Time Operations and Secret Handling")
struct SecurityTests {
    
    // MARK: - Constant-Time Comparison Tests
    
    @Test("Constant-time string comparison")
    func testConstantTimeStringComparison() {
        // Test equal strings
        #expect(Security.constantTimeCompare("hello", "hello") == true)
        
        // Test different strings
        #expect(Security.constantTimeCompare("hello", "world") == false)
        
        // Test empty strings
        #expect(Security.constantTimeCompare("", "") == true)
        
        // Test different lengths
        #expect(Security.constantTimeCompare("short", "much longer string") == false)
        
        // Test unicode
        #expect(Security.constantTimeCompare("Hello 👋", "Hello 👋") == true)
        #expect(Security.constantTimeCompare("Hello 👋", "Hello 🌍") == false)
    }
    
    @Test("Constant-time hex comparison (case-insensitive)")
    func testConstantTimeHexComparison() {
        let hex1 = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        let hex2 = "3BF0C63FCB93463407AF97A5E5EE64FA883D107EF9E558472C4EB9AAAEFA459D"
        let hex3 = "0000000000000000000000000000000000000000000000000000000000000000"
        
        // Same hex, different case
        #expect(Security.constantTimeHexCompare(hex1, hex2) == true)
        
        // Different hex values
        #expect(Security.constantTimeHexCompare(hex1, hex3) == false)
        
        // Same hex, same case
        #expect(Security.constantTimeHexCompare(hex1, hex1) == true)
    }
    
    @Test("Data constant-time equality")
    func testDataConstantTimeEquality() {
        let data1 = Data([1, 2, 3, 4, 5])
        let data2 = Data([1, 2, 3, 4, 5])
        let data3 = Data([1, 2, 3, 4, 6])
        let data4 = Data([1, 2, 3])
        
        // Equal data
        #expect(data1.constantTimeEquals(data2) == true)
        
        // Different data, same length
        #expect(data1.constantTimeEquals(data3) == false)
        
        // Different lengths
        #expect(data1.constantTimeEquals(data4) == false)
        
        // Empty data
        #expect(Data().constantTimeEquals(Data()) == true)
    }

    @Test("Data constant-time equality across lengths that differ by more than a byte can hold",
          arguments: [(64, 320), (0, 256), (300, 44), (1, 65_537)])
    func testDataConstantTimeEqualityAcrossLengths(shorter: Int, longer: Int) {
        // The two values agree on every byte they share, so only the length
        // tells them apart.
        let lhs = Data(repeating: 0x30, count: shorter)
        let rhs = Data(repeating: 0x30, count: longer)

        #expect(lhs.constantTimeEquals(rhs) == false)
        #expect(rhs.constantTimeEquals(lhs) == false)
    }

    @Test("Data constant-time equality compares slices by content")
    func testDataConstantTimeEqualityOnSlices() {
        // A slice keeps the indices of the buffer it came from: these start at 2.
        let slice = Data([9, 9, 1, 2, 3, 9])[2..<5]

        #expect(slice.constantTimeEquals(Data([1, 2, 3])) == true)
        #expect(Data([1, 2, 3]).constantTimeEquals(slice) == true)
        #expect(slice.constantTimeEquals(Data([1, 2, 4])) == false)
        #expect(slice.constantTimeEquals(Data([1, 2])) == false)
    }

    // MARK: - Event IDs From Untrusted Sources

    @Test("Verifying an event with a malformed id fails instead of crashing", arguments: [
        String(repeating: "0", count: 320),
        // 64 characters, 320 bytes: each is a digit carrying two combining marks.
        String(repeating: "0\u{0301}\u{0301}", count: 64),
        String(repeating: "f", count: 100_000),
        "not an id",
        ""
    ])
    func testVerifyEventWithMalformedId(id: String) throws {
        let event = try Self.signedEvent(replacingIdWith: id)

        #expect(throws: NostrError.self) {
            try KeyPair.verifyEvent(event)
        }
        #expect(throws: NostrError.self) {
            try CoreNostr.verifyEvent(event)
        }
    }

    @Test("An event verifies under its lowercase id only")
    func testVerifyEventRequiresCanonicalId() throws {
        let keyPair = try KeyPair.generate()
        let signed = try keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, kind: 1, content: "hello"))
        #expect(try KeyPair.verifyEvent(signed))

        // The same hash, spelled differently. If this verified too, a relay
        // could replay one signed event under as many ids as it liked.
        let respelled = try Self.signedEvent(signed, replacingIdWith: signed.id.uppercased())
        #expect(respelled.id != signed.id)
        #expect(throws: NostrError.self) {
            try KeyPair.verifyEvent(respelled)
        }
    }

    /// A properly signed event whose `id` has been replaced, decoded from JSON
    /// the way one arrives from a relay. Decoding does not validate fields, so
    /// this is exactly what verification is handed.
    private static func signedEvent(
        _ event: NostrEvent? = nil,
        replacingIdWith id: String
    ) throws -> NostrEvent {
        let keyPair = try KeyPair.generate()
        let signed = try event ?? keyPair.signEvent(NostrEvent(pubkey: keyPair.publicKey, kind: 1, content: "hello"))

        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(signed)) as? [String: Any]
        )
        object["id"] = id
        return try JSONDecoder().decode(NostrEvent.self, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: - Secret Detection Tests
    
    @Test("Validate no secrets in strings")
    func testValidateNoSecrets() {
        // Safe strings
        #expect(Security.validateNoSecrets("Hello, World!") == true)
        #expect(Security.validateNoSecrets("This is a normal message") == true)
        #expect(Security.validateNoSecrets("npub1234567890") == true)  // Public keys are OK
        
        // Strings that look like private keys (64 hex chars)
        let privateKeyHex = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        #expect(Security.validateNoSecrets(privateKeyHex) == false)
        
        // Strings that look like signatures (128 hex chars)
        let signatureHex = privateKeyHex + privateKeyHex
        #expect(Security.validateNoSecrets(signatureHex) == false)
        
        // Strings containing secret indicators
        #expect(Security.validateNoSecrets("My privatekey is...") == false)
        #expect(Security.validateNoSecrets("nsec1abc123...") == false)
        #expect(Security.validateNoSecrets("seed phrase here") == false)
        #expect(Security.validateNoSecrets("password: 12345") == false)
    }
    
    @Test("Redact sensitive information from errors")
    func testRedactedErrorDescription() {
        // Test redacting hex keys
        let errorWithKey = NSError(
            domain: "Test",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Invalid key: 3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"]
        )
        let redacted1 = Security.redactedErrorDescription(errorWithKey)
        #expect(redacted1.contains("[REDACTED]"))
        #expect(!redacted1.contains("3bf0c63fcb93463407af97a5e5ee64fa"))
        
        // Test redacting nsec bech32
        let errorWithNsec = NSError(
            domain: "Test",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Invalid nsec1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"]
        )
        let redacted2 = Security.redactedErrorDescription(errorWithNsec)
        #expect(redacted2.contains("[REDACTED_PRIVATE_KEY]"))
        #expect(!redacted2.contains("nsec1"))
        
        // Test that normal errors are not modified
        let normalError = NSError(
            domain: "Test",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Connection failed"]
        )
        let redacted3 = Security.redactedErrorDescription(normalError)
        #expect(redacted3 == "Connection failed")
    }
    
    // MARK: - Secure Clear Tests
    
    @Test("Secure clear data")
    func testSecureClearData() {
        var sensitiveData = Data("sensitive information".utf8)
        let originalCount = sensitiveData.count
        
        Security.secureClear(&sensitiveData)
        
        // Data should be zeroed
        #expect(sensitiveData.allSatisfy { $0 == 0 })
        #expect(sensitiveData.count == originalCount)
    }
    
    @Test("A string can be emptied, which is all that can be done to one")
    @available(*, deprecated)
    func testSecureClearString() {
        var sensitiveString = "sensitive private key"
        
        Security.secureClear(&sensitiveString)
        
        #expect(sensitiveString.isEmpty)
    }
    
    // MARK: - Redaction
    
    @Test("Nothing of a secret survives redaction — not its first characters, not its last")
    func redactionKeepsNothing() {
        let key = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        
        let redacted = Security.redactSecrets(in: "signing with \(key) now")
        
        #expect(redacted == "signing with [REDACTED] now")
        #expect(!redacted.contains(key.prefix(6)))
        #expect(!redacted.contains(key.suffix(4)))
    }
    
    @Test("Key material is found in every form it travels in", arguments: [
        ("nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5", "[REDACTED_PRIVATE_KEY]"),
        ("NSEC1VL029MGPSPEDVA04G90VLTKH6FVH240ZQTV9K0T9AF8935KE9LAQSNLFE5", "[REDACTED_PRIVATE_KEY]"),
        ("ncryptsec1qgg9947rlpvqu76pj5ecreduf9jxhselq2nae2kghhvd5g7dgjtcxfqtd67p9m0w57lspw8gsq6yphnm8623nsl8xn9j4jdzz84zm3frztj3z7s35vpzmqf6ksu8r89qk5z2zxfmu5gv8th8wclt0h4p", "[REDACTED_PRIVATE_KEY]"),
        ("bunker://79dff8f82963424e0bb02708a22e44b4980893e3a4be0fa3cb60a43b946764e3?relay=wss://relay.example.com&secret=abcdef123", "bunker://[REDACTED]?relay=wss://relay.example.com&secret=[REDACTED]"),
        ("nostr+walletconnect://b889ff5b1513b641e2a139f661a661364979c5beee91842f8f0ef42ab558e9d4?relay=wss%3A%2F%2Frelay.damus.io&secret=71a8c14c1407c113601079c4302dab36460f0ccd0ad506f1f2dc73b5100e4f3c", "nostr+walletconnect://[REDACTED]?relay=wss%3A%2F%2Frelay.damus.io&secret=[REDACTED]"),
        ("nostrconnect://client?SECRET=hunter2&name=App", "nostrconnect://client?secret=[REDACTED]&name=App"),
        // 128 hex digits (a signature), and a run no pattern with an upper limit would take
        (String(repeating: "ab", count: 64), "[REDACTED]"),
        (String(repeating: "ab", count: 65), "[REDACTED]"),
        (String(repeating: "AB", count: 32), "[REDACTED]")
    ])
    func redactionKnowsTheForms(text: String, redacted: String) {
        #expect(Security.redactSecrets(in: text) == redacted)
        #expect(Security.redactSecrets(in: "before \(text) after") == "before \(redacted) after")
        #expect(!Security.validateNoSecrets("before \(text) after"))
    }
    
    @Test("What is no secret is left as it is", arguments: [
        "Connection failed",
        "relay wss://relay.example.com answered CLOSED: rate-limited",
        "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6",
        "event 3bf0c63f… of kind 1",
        String(repeating: "ab", count: 31),
        "the secret garden",
        ""
    ])
    func redactionLeavesTheRest(text: String) {
        #expect(Security.redactSecrets(in: text) == text)
    }
    
    @Test("A secret inside a sentence is still a secret")
    func secretsInsideText() {
        let key = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        
        #expect(!Security.validateNoSecrets("the key is \(key), keep it safe"))
        #expect(!Security.validateNoSecrets("ncryptsec1qgg9947rlpvqu76pj5ecreduf9jxhsel"))
        #expect(Security.validateNoSecrets("the key is under the mat"))
    }
    
    // MARK: - SecureString Tests
    
    @Test("SecureString doesn't expose value in description")
    func testSecureStringDescription() {
        let privateKey = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d"
        let secureString = SecureString(privateKey)
        
        // Description should not contain the actual value
        #expect(secureString.description == "[SECURE_STRING]")
        #expect(secureString.debugDescription == "[SECURE_STRING: 64 characters]")
        
        // But we can still access the value when needed
        #expect(secureString.unsafeValue() == privateKey)
    }
    
    // MARK: - KeyPair Security Tests
    
    @Test("KeyPair redacted description")
    func testKeyPairRedactedDescription() throws {
        let keyPair = try KeyPair(privateKey: "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d")
        
        let redacted = keyPair.redactedDescription()
        
        // Should contain public key but not private key
        #expect(redacted.contains(keyPair.publicKey))
        #expect(redacted.contains("[REDACTED]"))
        #expect(!redacted.contains(keyPair.privateKey))
    }
    
    // MARK: - Error Message Security Tests
    
    @Test("NostrError doesn't leak sensitive data")
    func testNostrErrorNoLeak() throws {
        // Test that validation errors don't expose the actual invalid values
        let invalidPrivateKey = "not_a_valid_key"
        
        #expect(throws: NostrError.self) {
            _ = try KeyPair(privateKey: invalidPrivateKey)
        }
        
        // The error message should not contain the actual invalid key
        do {
            _ = try KeyPair(privateKey: invalidPrivateKey)
        } catch {
            let errorDescription = error.localizedDescription
            #expect(!errorDescription.contains(invalidPrivateKey))
        }
    }
    
    @Test("Event verification error doesn't leak IDs")
    func testEventVerificationErrorNoLeak() throws {
        // Create an event with mismatched ID
        let event = try NostrEvent(
            id: "0000000000000000000000000000000000000000000000000000000000000000",
            pubkey: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            createdAt: 1000000,
            kind: 1,
            tags: [],
            content: "Test",
            sig: "0000000000000000000000000000000000000000000000000000000000000000" +
                 "0000000000000000000000000000000000000000000000000000000000000000"
        )
        
        do {
            _ = try KeyPair.verifyEvent(event)
        } catch let error as NostrError {
            if case .invalidEventId(let expected, let actual) = error {
                // The error should have redacted values
                #expect(expected == "[REDACTED]")
                #expect(actual == "[REDACTED]")
            }
        }
    }
    
    // MARK: - Timing Attack Resistance Tests
    
    @Test("Constant-time comparison is actually constant-time")
    func testConstantTimeComparisonTiming() {
        // This is a basic test - in production, you'd want more sophisticated timing analysis
        let testString1 = String(repeating: "a", count: 1000)
        let testString2 = String(repeating: "a", count: 999) + "b"  // Differs at the end
        let testString3 = "b" + String(repeating: "a", count: 999)  // Differs at the start
        
        // Both comparisons should take similar time regardless of where the difference is
        // (This is just a sanity check, not a rigorous timing analysis)
        
        let start1 = Date()
        for _ in 0..<1000 {
            _ = Security.constantTimeCompare(testString1, testString2)
        }
        let time1 = Date().timeIntervalSince(start1)
        
        let start2 = Date()
        for _ in 0..<1000 {
            _ = Security.constantTimeCompare(testString1, testString3)
        }
        let time2 = Date().timeIntervalSince(start2)
        
        // Times should be roughly similar — under parallel test execution CPU contention
        // makes timing unreliable, so use a generous bound
        let ratio = max(time1, time2) / min(time1, time2)
        #expect(ratio < 3.0)
    }
    
    // MARK: - Integration Tests
    
    @Test("Encryption doesn't leak keys in errors")
    func testEncryptionErrorsNoLeak() throws {
        let keyPair = try KeyPair.generate()
        let invalidPublicKey = "invalid_public_key"
        
        do {
            _ = try keyPair.encrypt(message: "Test", to: invalidPublicKey)
        } catch {
            let errorMessage = error.localizedDescription
            // Error should not contain the private key
            #expect(!errorMessage.contains(keyPair.privateKey))
            // Error should not contain the invalid public key either
            #expect(!errorMessage.contains(invalidPublicKey))
        }
    }
    
    @Test("NIP-44 doesn't leak keys in errors")
    func testNIP44ErrorsNoLeak() throws {
        let invalidPayload = "not_valid_base64!"
        let keyPair = try KeyPair.generate()
        
        do {
            _ = try NIP44.decrypt(
                payload: invalidPayload,
                recipientPrivateKey: keyPair.privateKey,
                senderPublicKey: keyPair.publicKey
            )
        } catch {
            let errorMessage = error.localizedDescription
            // Error should not contain any keys
            #expect(!errorMessage.contains(keyPair.privateKey))
            #expect(!errorMessage.contains(keyPair.publicKey))
        }
    }

    @Test("A SecureString's value does not come out however it is printed")
    func testSecureStringNeverPrintsItsValue() {
        struct Login {
            let user: String
            let secret: SecureString
        }
        let nsec = "nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5"
        let secret = SecureString(nsec)
        
        var dumped = ""
        dump(secret, to: &dumped)
        dump(Login(user: "alice", secret: secret), to: &dumped)
        
        let printed = [
            "\(secret)",
            String(describing: secret),
            String(reflecting: secret),
            "\(Login(user: "alice", secret: secret))",
            String(reflecting: Login(user: "alice", secret: secret)),
            "\([secret])",
            "\(Optional(secret) as Any)",
            "\(["key": secret])",
            dumped
        ]
        
        for text in printed {
            #expect(!text.contains(nsec), "\(text)")
            #expect(!text.contains("nsec1"), "\(text)")
        }
        #expect("\(secret)" == "[SECURE_STRING]")
        #expect(Mirror(reflecting: secret).children.isEmpty)
        // It is still there for whoever asks.
        #expect(secret.unsafeValue() == nsec)
    }
}
