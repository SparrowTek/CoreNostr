import Foundation
import CryptoKit

/// Security utilities for constant-time operations and secure data handling
public struct Security: Sendable {
    
    /// Constant-time string comparison to prevent timing attacks
    /// - Parameters:
    ///   - lhs: First string to compare
    ///   - rhs: Second string to compare
    /// - Returns: True if strings are equal, false otherwise
    public static func constantTimeCompare(_ lhs: String, _ rhs: String) -> Bool {
        // Convert to data for constant-time comparison
        let lhsData = Data(lhs.utf8)
        let rhsData = Data(rhs.utf8)
        return lhsData.constantTimeEquals(rhsData)
    }
    
    /// Constant-time comparison for hexadecimal strings (case-insensitive)
    /// - Parameters:
    ///   - lhs: First hex string
    ///   - rhs: Second hex string
    /// - Returns: True if hex strings represent the same value
    public static func constantTimeHexCompare(_ lhs: String, _ rhs: String) -> Bool {
        // Normalize to lowercase for case-insensitive comparison
        let normalizedLhs = lhs.lowercased()
        let normalizedRhs = rhs.lowercased()
        
        // Convert to data for constant-time comparison
        let lhsData = Data(normalizedLhs.utf8)
        let rhsData = Data(normalizedRhs.utf8)
        return lhsData.constantTimeEquals(rhsData)
    }
    
    /// Securely clears sensitive data from memory
    /// - Parameter data: The data to clear
    public static func secureClear(_ data: inout Data) {
        _ = data.withUnsafeMutableBytes { bytes in
            // Use volatile write to prevent compiler optimization
            memset_s(bytes.baseAddress, bytes.count, 0, bytes.count)
        }
    }
    
    /// Empties a string. This does **not** wipe a secret from memory.
    ///
    /// A Swift `String` gives no access to its storage: its bytes may be shared with
    /// copies, kept inline in the value, or already copied elsewhere, and none of
    /// that can be overwritten from here. Keep secrets in `Data` and clear that with
    /// the `Data` form of this function.
    /// - Parameter string: The string to empty
    @available(*, deprecated, message: "A String cannot be wiped from memory; this only empties it. Keep secrets in Data and clear that.")
    public static func secureClear(_ string: inout String) {
        string = ""
    }
    
    /// Validates that a string doesn't contain sensitive patterns
    ///
    /// A heuristic for text about to be shown or logged: it knows what key material
    /// looks like (see ``redactSecrets(in:)``) and a few words that tend to stand
    /// next to secrets. A mnemonic, for one, looks like any twelve words.
    /// - Parameter string: The string to validate
    /// - Returns: True if the string appears safe, false if it may contain secrets
    public static func validateNoSecrets(_ string: String) -> Bool {
        guard redactSecrets(in: string) == string else {
            return false
        }
        
        // Check for common secret indicators
        let lowerString = string.lowercased()
        let secretPatterns = [
            "privatekey", "private_key", "privkey",
            "secretkey", "secret_key",
            "nsec1", "ncryptsec1", // Nostr private keys in bech32, plain and encrypted
            "seed", "mnemonic",
            "password", "passphrase"
        ]
        
        return !secretPatterns.contains { lowerString.contains($0) }
    }
    
    /// Redacts sensitive information from error messages
    /// - Parameter error: The error to redact
    /// - Returns: A safe error description
    public static func redactedErrorDescription(_ error: Error) -> String {
        redactSecrets(in: error.localizedDescription)
    }
    
    /// Blanks out what looks like key material in text meant for a log or a message.
    ///
    /// Nothing of a match is kept — not its first characters, not its last:
    /// - a private key in bech32, plain (`nsec1…`) or encrypted (`ncryptsec1…`), in
    ///   either case, becomes `[REDACTED_PRIVATE_KEY]`;
    /// - the value of a `secret=` parameter, as bunker, nostrconnect and wallet
    ///   connect links carry one, becomes `[REDACTED]`;
    /// - any run of 64 or more hex digits becomes `[REDACTED]`. That is private
    ///   keys, shared secrets and signatures — and event ids and public keys, which
    ///   look the same as a private key and so cannot be let through.
    ///
    /// - Parameter text: The text
    /// - Returns: The text without what was found
    public static func redactSecrets(in text: String) -> String {
        text
            .replacing(/(?i)(?:nsec|ncryptsec)1[02-9ac-hj-np-z]{6,}/, with: "[REDACTED_PRIVATE_KEY]")
            .replacing(/(?i)\bsecret=[^&\s"'<>]+/, with: "secret=[REDACTED]")
            .replacing(/[0-9a-fA-F]{64,}/, with: "[REDACTED]")
    }
}

/// Extension to make Data support constant-time operations (if not already present)
extension Data {
    /// Constant-time equality check to mitigate timing attacks
    ///
    /// How long the comparison takes depends on the lengths of the two values
    /// and never on where they differ. Values of different lengths are never
    /// equal.
    ///
    /// - Parameter other: Other data to compare
    /// - Returns: True if equal, false otherwise
    public func constantTimeEquals(_ other: Data) -> Bool {
        // The length difference shares an accumulator with the byte
        // differences, and that accumulator is an `Int`. Either side can be
        // as long as whoever sent it cared to make it, so the difference does
        // not fit in a byte, and narrowing it to one traps.
        var difference = count ^ other.count

        // Offsets rather than indices: a slice of `Data` keeps the indices of
        // the buffer it was cut from.
        for offset in 0..<Swift.max(count, other.count) {
            let lhs = offset < count ? self[startIndex + offset] : 0
            let rhs = offset < other.count ? other[other.startIndex + offset] : 0
            difference |= Int(lhs ^ rhs)
        }

        return difference == 0
    }
}

/// Secure wrapper for sensitive strings that prevents accidental logging
///
/// However it is printed — interpolated into a string, passed to `print` or
/// `dump`, shown by a debugger, or as part of a value that contains it — what
/// comes out is a placeholder. The value is only to be had by asking for it,
/// with ``unsafeValue()``.
public struct SecureString: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let value: String
    
    public init(_ value: String) {
        self.value = value
    }
    
    /// Access the underlying value (use with caution)
    public func unsafeValue() -> String {
        return value
    }
    
    /// Custom string representation that doesn't expose the value
    public var description: String {
        return "[SECURE_STRING]"
    }
    
    /// Debug description that doesn't expose the value
    public var debugDescription: String {
        return "[SECURE_STRING: \(value.count) characters]"
    }
    
    /// A mirror with nothing in it. Reflection is how `dump`, debuggers and
    /// the default description of an enclosing value get at stored
    /// properties, and would otherwise hand out the value.
    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

/// Protocol for types that handle sensitive data
public protocol SecureDataHandling {
    /// Clears any sensitive data from memory
    mutating func secureClear()
    
    /// Returns a redacted version safe for logging
    func redactedDescription() -> String
}

/// Extension to make KeyPair conform to SecureDataHandling
extension KeyPair: SecureDataHandling {
    /// Does nothing. A `KeyPair` holds its keys as immutable strings, which cannot
    /// be wiped (no Swift `String` can); the key leaves memory
    /// when the last copy of the value does. Do not rely on this call.
    public mutating func secureClear() {}
    
    public func redactedDescription() -> String {
        return "KeyPair(publicKey: \(publicKey), privateKey: [REDACTED])"
    }
}