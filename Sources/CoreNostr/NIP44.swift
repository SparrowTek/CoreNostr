//
//  NIP44.swift
//  CoreNostr
//
//  NIP-44: Encrypted Payloads
//  https://github.com/nostr-protocol/nips/blob/master/44.md
//
//

import Foundation
import CryptoKit
import P256K

/// NIP-44 Encrypted Payloads
public enum NIP44 {
    /// Errors that can occur during encryption/decryption
    public enum NIP44Error: LocalizedError {
        case invalidPublicKey
        case invalidPrivateKey
        case invalidPayload
        case invalidVersion
        case invalidPadding
        case decryptionFailed
        case encryptionFailed
        case hmacVerificationFailed
        
        public var errorDescription: String? {
            switch self {
            case .invalidPublicKey:
                return "Invalid public key"
            case .invalidPrivateKey:
                return "Invalid private key"
            case .invalidPayload:
                return "Invalid payload format"
            case .invalidVersion:
                return "Unsupported encryption version"
            case .invalidPadding:
                return "Invalid padding"
            case .decryptionFailed:
                return "Decryption failed"
            case .encryptionFailed:
                return "Encryption failed"
            case .hmacVerificationFailed:
                return "HMAC verification failed"
            }
        }
    }
    
    /// Current version of the encryption scheme
    private static let version: UInt8 = 2

    /// Minimum plaintext size
    private static let minPlaintextSize = 1

    /// Maximum plaintext size: 1 MiB.
    ///
    /// The format goes up to 4 GiB and leaves the limit to the implementation. Relays
    /// take messages of around a megabyte, so nothing larger would get through anyway.
    private static let maxPlaintextSize = 1_048_576

    /// The size from which on a plaintext's length is written in the extended form.
    private static let extendedPrefixThreshold = 65_536

    /// The number of Base64 characters the largest plaintext ends up as:
    /// version (1), nonce (32), length (6), padded plaintext and MAC (32).
    private static let maxPayloadLength = (1 + 32 + 6 + calcPaddedLen(maxPlaintextSize) + 32 + 2) / 3 * 4

    /// HKDF salt for NIP-44 v2 conversation-key derivation.
    private static let conversationKeySalt = Data("nip44-v2".utf8)
    
    /// Encrypt a message using NIP-44 specification
    ///
    /// A message takes 1 byte to 1 MiB. From 65,536 bytes on its length is written in the
    /// extended form, which the specification has had since June 2026: software from
    /// before that cannot read such a message.
    /// - Parameters:
    ///   - plaintext: The message to encrypt
    ///   - senderPrivateKey: Sender's private key
    ///   - recipientPublicKey: Recipient's public key
    ///   - overrideNonce: The 32 bytes to use as the nonce in place of random
    ///     ones. Only for reproducing the specification's test vectors: a
    ///     nonce used twice with the same pair of keys gives the messages away.
    /// - Returns: Base64-encoded encrypted payload
    public static func encrypt(
        plaintext: String,
        senderPrivateKey: String,
        recipientPublicKey: String,
        nonce overrideNonce: Data? = nil
    ) throws -> String {
        // Validate keys
        try Validation.validatePrivateKey(senderPrivateKey)
        try Validation.validatePublicKey(recipientPublicKey)
        
        // Validate inputs
        guard let plaintextData = plaintext.data(using: .utf8) else {
            throw NIP44Error.invalidPayload
        }
        
        guard plaintextData.count >= minPlaintextSize && plaintextData.count <= maxPlaintextSize else {
            throw NIP44Error.invalidPayload
        }
        
        // Get shared secret
        let sharedSecret: Data
        do {
            sharedSecret = try computeSharedSecret(
                privateKey: senderPrivateKey,
                publicKey: recipientPublicKey
            )
        } catch {
            throw error
        }
        
        // Generate nonce (allow deterministic override for testing)
        if let overrideNonce, overrideNonce.count != 32 {
            throw NIP44Error.invalidPayload
        }
        let nonce = try overrideNonce ?? generateNonce()
        
        // Derive keys (ChaCha key, ChaCha nonce, HMAC key)
        let chachaKey: Data
        let chachaNonce: Data
        let hmacKey: Data
        do {
            (chachaKey, chachaNonce, hmacKey) = try deriveKeys(
                sharedSecret: sharedSecret,
                nonce: nonce
            )
        } catch {
            throw error
        }
        
        // Pad plaintext
        let paddedPlaintext = pad(plaintextData)
        
        // Encrypt using derived ChaCha key and nonce
        let ciphertext: Data
        do {
            ciphertext = try encryptChaCha20(
                plaintext: paddedPlaintext,
                key: chachaKey,
                nonce: chachaNonce
            )
        } catch {
            throw error
        }
        
        // Compute HMAC over nonce + ciphertext (AAD = nonce per NIP-44 spec)
        var hmacInput = Data()
        hmacInput.append(nonce)
        hmacInput.append(ciphertext)
        let hmac = computeHMAC(payload: hmacInput, key: hmacKey)
        
        // Create final payload: version + nonce + ciphertext + hmac
        var payload = Data()
        payload.append(version)
        payload.append(nonce)
        payload.append(ciphertext)
        payload.append(hmac)
        
        // Encode to base64
        return payload.base64EncodedString()
    }
    
    /// Decrypt a message using NIP-44 specification
    /// - Parameters:
    ///   - payload: Base64-encoded encrypted payload
    ///   - recipientPrivateKey: Recipient's private key
    ///   - senderPublicKey: Sender's public key
    /// - Returns: Decrypted plaintext message
    public static func decrypt(
        payload: String,
        recipientPrivateKey: String,
        senderPublicKey: String
    ) throws -> String {
        // Validate keys
        try Validation.validatePrivateKey(recipientPrivateKey)
        try Validation.validatePublicKey(senderPublicKey)
        // Refuse what no accepted message can make before decoding it
        guard payload.utf8.count <= maxPayloadLength else {
            throw NIP44Error.invalidPayload
        }
        // Decode from base64
        guard let payloadData = Data(base64Encoded: payload) else {
            throw NIP44Error.invalidPayload
        }
        // Minimum size: version(1) + nonce(32) + ciphertext(>=17) + hmac(32) = 82
        guard payloadData.count >= 82 else {
            throw NIP44Error.invalidPayload
        }
        
        // Parse payload
        let version = payloadData[0]
        guard version == Self.version else {
            throw NIP44Error.invalidVersion
        }
        
        let nonce = payloadData[1..<33]
        let hmacStart = payloadData.count - 32
        let ciphertext = payloadData[33..<hmacStart]
        let receivedHMAC = payloadData[hmacStart...]
        // Get shared secret
        let sharedSecret = try computeSharedSecret(
            privateKey: recipientPrivateKey,
            publicKey: senderPublicKey
        )
        // Derive keys (ChaCha key, ChaCha nonce, HMAC key)
        let (chachaKey, chachaNonce, hmacKey) = try deriveKeys(
            sharedSecret: sharedSecret,
            nonce: Data(nonce)
        )
        // Verify HMAC over nonce + ciphertext (per NIP-44 spec, AAD = nonce)
        var hmacInput = Data()
        hmacInput.append(nonce)
        hmacInput.append(ciphertext)
        let computedHMAC = computeHMAC(payload: hmacInput, key: hmacKey)
        
        // Use constant-time comparison to prevent timing side-channels
        guard Data(computedHMAC).constantTimeEquals(Data(receivedHMAC)) else {
            throw NIP44Error.hmacVerificationFailed
        }
        
        // Decrypt using derived ChaCha key and nonce
        let paddedPlaintext = try decryptChaCha20(
            ciphertext: Data(ciphertext),  // Convert SubSequence to Data
            key: chachaKey,
            nonce: chachaNonce
        )
        // Unpad
        let plaintext = try unpad(paddedPlaintext)
        guard let result = String(data: plaintext, encoding: .utf8) else {
            throw NIP44Error.decryptionFailed
        }
        
        return result
    }
    
    // MARK: - Private Methods

    /// Compute shared secret using ECDH. Both `encrypt` and `decrypt` run
    /// `Validation.validate{Private,Public}Key` before reaching here, so the
    /// helper's input-validation paths are not expected to fire in practice;
    /// any failure is remapped to `NIP44Error.encryptionFailed` to preserve
    /// the existing error surface for callers.
    private static func computeSharedSecret(
        privateKey: String,
        publicKey: String
    ) throws -> Data {
        do {
            return try NostrCrypto.ecdhSharedSecret(
                privateKeyHex: privateKey,
                publicKeyHex: publicKey
            )
        } catch {
            throw NIP44Error.encryptionFailed
        }
    }
    
    /// Generate a random 32-byte nonce using the system CSPRNG.
    ///
    /// - Throws: `NIP44Error.encryptionFailed` if secure random generation fails.
    ///
    /// - Important: This function throws on failure rather than falling back to
    ///   predictable values. Using a zero or predictable nonce would be catastrophic
    ///   for encryption security.
    private static func generateNonce() throws -> Data {
        var nonce = Data(count: 32)
        let result = nonce.withUnsafeMutableBytes { bytes -> Int32 in
            guard let baseAddress = bytes.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, 32, baseAddress)
        }
        guard result == errSecSuccess else {
            // Never fall back to predictable nonces - this would be a security catastrophe
            throw NIP44Error.encryptionFailed
        }
        return nonce
    }
    
    /// Derive message keys from shared secret and nonce.
    ///
    /// Per NIP-44 spec:
    /// 1. Derive conversation key: `HKDF-extract(IKM=shared_x, salt="nip44-v2")`
    /// 2. Derive message keys: `HKDF-expand(PRK=conversation_key, info=nonce, L=76)`
    /// 3. Split: `chacha_key[0:32], chacha_nonce[32:44], hmac_key[44:76]`
    private static func deriveKeys(
        sharedSecret: Data,
        nonce: Data
    ) throws -> (chachaKey: Data, chachaNonce: Data, hmacKey: Data) {
        // Step 1: Derive conversation key using HKDF-extract
        // salt = "nip44-v2", IKM = shared_x (32 bytes)
        let conversationKey = HKDF<CryptoKit.SHA256>.extract(
            inputKeyMaterial: SymmetricKey(data: sharedSecret),
            salt: Self.conversationKeySalt
        )
        
        // Step 2: Derive per-message keys using HKDF-expand
        // PRK = conversation_key, info = nonce (32 bytes), L = 76 bytes
        let expandedKey = HKDF<CryptoKit.SHA256>.expand(
            pseudoRandomKey: conversationKey,
            info: nonce,
            outputByteCount: 76
        )
        
        // Convert SymmetricKey to Data
        let keyData = expandedKey.withUnsafeBytes { Data($0) }
        
        // Slice the output according to spec:
        // chacha_key: bytes 0..32
        // chacha_nonce: bytes 32..44
        // hmac_key: bytes 44..76
        let chachaKey = Data(keyData[0..<32])
        let chachaNonce = Data(keyData[32..<44])
        let hmacKey = Data(keyData[44..<76])
        
        return (chachaKey, chachaNonce, hmacKey)
    }
    
    /// Encrypt using ChaCha20.
    ///
    /// - Parameters:
    ///   - plaintext: The padded plaintext to encrypt
    ///   - key: 32-byte ChaCha20 key (derived from HKDF)
    ///   - nonce: 12-byte ChaCha20 nonce (derived from HKDF, bytes 32..44)
    private static func encryptChaCha20(
        plaintext: Data,
        key: Data,
        nonce: Data
    ) throws -> Data {
        guard nonce.count == 12 else {
            throw NIP44Error.encryptionFailed
        }
        
        do {
            let chacha = try ChaCha20(key: key, nonce: nonce)
            return chacha.process(plaintext)
        } catch {
            throw NIP44Error.encryptionFailed
        }
    }
    
    /// Decrypt using ChaCha20.
    ///
    /// - Parameters:
    ///   - ciphertext: The ciphertext to decrypt
    ///   - key: 32-byte ChaCha20 key (derived from HKDF)
    ///   - nonce: 12-byte ChaCha20 nonce (derived from HKDF, bytes 32..44)
    private static func decryptChaCha20(
        ciphertext: Data,
        key: Data,
        nonce: Data
    ) throws -> Data {
        guard nonce.count == 12 else {
            throw NIP44Error.decryptionFailed
        }
        
        do {
            let chacha = try ChaCha20(key: key, nonce: nonce)
            return chacha.process(ciphertext)
        } catch {
            throw NIP44Error.decryptionFailed
        }
    }
    
    /// Compute HMAC-SHA256
    private static func computeHMAC(payload: Data, key: Data) -> Data {
        let mac = HMAC<CryptoKit.SHA256>.authenticationCode(
            for: payload,
            using: SymmetricKey(data: key)
        )
        return Data(mac)
    }
    
    /// Calculate the padded length for a given unpadded length per NIP-44 spec.
    ///
    /// The algorithm ensures padding grows in powers of two, with a minimum of 32 bytes.
    /// This provides consistent padding that partially obscures message length.
    ///
    /// From NIP-44 spec:
    /// ```
    /// def calc_padded_len(unpadded_len):
    ///   next_power = 1 << (floor(log2(unpadded_len - 1))) + 1
    ///   if next_power <= 256:
    ///     chunk = 32
    ///   else:
    ///     chunk = next_power / 8
    ///   if unpadded_len <= 32:
    ///     return 32
    ///   else:
    ///     return chunk * (floor((unpadded_len - 1) / chunk) + 1)
    /// ```
    private static func calcPaddedLen(_ unpaddedLen: Int) -> Int {
        // Messages up to 32 bytes always pad to 32
        if unpaddedLen <= 32 {
            return 32
        }
        
        // Calculate next power of 2 greater than (unpaddedLen - 1)
        // floor(log2(unpaddedLen - 1)) + 1 gives us the exponent for next power
        let nextPower = 1 << (Int(floor(log2(Double(unpaddedLen - 1)))) + 1)
        
        // Chunk size is 32 for small messages, otherwise nextPower / 8
        let chunk: Int
        if nextPower <= 256 {
            chunk = 32
        } else {
            chunk = nextPower / 8
        }
        
        // Round up to next chunk boundary
        return chunk * (((unpaddedLen - 1) / chunk) + 1)
    }
    
    /// Pad plaintext according to NIP-44 specification.
    ///
    /// Padding format: `[plaintext_length: u16 BE][plaintext][zero_bytes]`, or, from
    /// 65,536 bytes on, `[0x00, 0x00][plaintext_length: u32 BE][plaintext][zero_bytes]`.
    ///
    /// The big-endian length prefix allows precise extraction during unpadding,
    /// even if the plaintext contains trailing zero bytes.
    private static func pad(_ plaintext: Data) -> Data {
        let unpaddedLen = plaintext.count
        let paddedLen = calcPaddedLen(unpaddedLen)
        
        // Build padded message: [length][plaintext][zeros]
        var result = Data(capacity: 6 + paddedLen)
        
        // Write plaintext length as big-endian
        if unpaddedLen < extendedPrefixThreshold {
            withUnsafeBytes(of: UInt16(unpaddedLen).bigEndian) { result.append(contentsOf: $0) }
        } else {
            result.append(contentsOf: [0, 0])
            withUnsafeBytes(of: UInt32(unpaddedLen).bigEndian) { result.append(contentsOf: $0) }
        }
        
        // Append plaintext
        result.append(plaintext)
        
        // Append zero padding to reach paddedLen total (after the prefix)
        let zeroCount = paddedLen - unpaddedLen
        if zeroCount > 0 {
            result.append(Data(repeating: 0, count: zeroCount))
        }
        
        return result
    }
    
    /// Unpad plaintext according to NIP-44 specification.
    ///
    /// Reads the length prefix and extracts exactly that many bytes.
    /// Validates that the padding is correct per the spec.
    private static func unpad(_ paddedData: Data) throws -> Data {
        let (unpaddedLen, prefixLen) = try readLengthPrefix(of: paddedData)
        
        // Validate length is within allowed range
        guard unpaddedLen >= minPlaintextSize && unpaddedLen <= maxPlaintextSize else {
            throw NIP44Error.invalidPadding
        }
        
        // Validate we have enough data
        guard paddedData.count >= prefixLen + unpaddedLen else {
            throw NIP44Error.invalidPadding
        }
        
        // Verify padding length matches expected calculation
        let expectedPaddedLen = calcPaddedLen(unpaddedLen)
        guard paddedData.count == prefixLen + expectedPaddedLen else {
            throw NIP44Error.invalidPadding
        }
        
        // Verify all padding bytes are zero (constant-time would be better but this is post-MAC)
        guard paddedData.dropFirst(prefixLen + unpaddedLen).allSatisfy({ $0 == 0 }) else {
            throw NIP44Error.invalidPadding
        }
        
        // Extract plaintext (bytes after the prefix)
        return Data(paddedData.dropFirst(prefixLen).prefix(unpaddedLen))
    }

    /// Reads the length a padded plaintext starts with.
    ///
    /// - Returns: The length of the plaintext, and the number of bytes the prefix takes up.
    private static func readLengthPrefix(of paddedData: Data) throws -> (unpaddedLen: Int, prefixLen: Int) {
        guard paddedData.count >= 2 else {
            throw NIP44Error.invalidPadding
        }
        let shortLen = paddedData.prefix(2).reduce(0) { $0 << 8 | Int($1) }
        guard shortLen == 0 else {
            return (shortLen, 2)
        }

        // No plaintext is empty, so two zero bytes announce the extended form. A length
        // that fits into two bytes must not be written this way.
        guard paddedData.count >= 6 else {
            throw NIP44Error.invalidPadding
        }
        let extendedLen = paddedData.dropFirst(2).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard extendedLen >= extendedPrefixThreshold else {
            throw NIP44Error.invalidPadding
        }
        return (extendedLen, 6)
    }

    // MARK: - Test Helpers
    //
    // Gated behind `#if DEBUG` so they never ship in release builds. Tests run
    // in debug mode; downstream consumers that use release builds of CoreNostr
    // won't see these symbols in their module interface.

    #if DEBUG
    /// Internal helper for tests: derive shared secret for deterministic vector verification
    internal static func testSharedSecret(
        privateKey: String,
        publicKey: String
    ) throws -> Data {
        try computeSharedSecret(privateKey: privateKey, publicKey: publicKey)
    }

    /// Internal helper for tests: derive message keys from shared secret and nonce
    /// Returns: (chachaKey, chachaNonce, hmacKey)
    internal static func testDerivedKeys(
        sharedSecret: Data,
        nonce: Data
    ) throws -> (chachaKey: Data, chachaNonce: Data, hmacKey: Data) {
        try deriveKeys(sharedSecret: sharedSecret, nonce: nonce)
    }

    /// Internal helper for tests: compute HMAC over payload
    internal static func testComputeHMAC(payload: Data, key: Data) -> Data {
        computeHMAC(payload: payload, key: key)
    }

    /// Internal helper for tests: calculate padded length for a given unpadded length
    internal static func testCalcPaddedLen(_ unpaddedLen: Int) -> Int {
        calcPaddedLen(unpaddedLen)
    }

    /// Internal helper for tests: take the plaintext out of its padding
    internal static func testUnpad(_ paddedData: Data) throws -> Data {
        try unpad(paddedData)
    }
    #endif
}
