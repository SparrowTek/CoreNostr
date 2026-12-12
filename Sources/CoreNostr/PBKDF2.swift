import Foundation
import CryptoKit

/// PBKDF2 implementation using swift-crypto
enum PBKDF2 {
    /// Derives a key from a password using PBKDF2 with HMAC-SHA512
    /// - Parameters:
    ///   - password: The password bytes
    ///   - salt: The salt bytes
    ///   - iterations: Number of iterations (default: 2048 for BIP39)
    ///   - keyLength: Desired output key length in bytes
    /// - Returns: Derived key data
    /// - Throws: NostrError if derivation fails
    static func pbkdf2SHA512(
        password: Data,
        salt: Data,
        iterations: Int = 2048,
        keyLength: Int = 64
    ) throws -> Data {
        guard iterations > 0 else {
            throw NostrError.cryptographyError(operation: .keyDerivation, reason: "Iterations must be positive")
        }
        
        let hashLen = 64 // SHA512 output length
        
        // RFC 8018: the block counter is four bytes, so that is all the key there can be.
        guard keyLength > 0, keyLength <= Int(UInt32.max) * hashLen else {
            throw NostrError.cryptographyError(operation: .keyDerivation, reason: "Key length must be positive and at most (2^32 - 1) × 64 bytes")
        }
        
        let blocks = (keyLength + hashLen - 1) / hashLen
        let key = SymmetricKey(data: password)
        var derivedKey = Data()
        
        for blockIndex in 1...blocks {
            // First iteration: HMAC(password, salt || Int32BE(i))
            var saltWithIndex = salt
            withUnsafeBytes(of: UInt32(blockIndex).bigEndian) { bytes in
                saltWithIndex.append(contentsOf: bytes)
            }
            
            var u = Data(HMAC<SHA512>.authenticationCode(for: saltWithIndex, using: key))
            var block = u
            
            // Remaining iterations: none when there is to be only one
            for _ in 1..<iterations {
                u = Data(HMAC<SHA512>.authenticationCode(for: u, using: key))
                
                // XOR with previous result
                for i in 0..<block.count {
                    block[i] ^= u[i]
                }
            }
            
            derivedKey.append(block)
        }
        
        return Data(derivedKey.prefix(keyLength))
    }
}