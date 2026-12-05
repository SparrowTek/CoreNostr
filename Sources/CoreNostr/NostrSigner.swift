//
//  NostrSigner.swift
//  CoreNostr
//
//  One way to ask for a signature, whoever holds the key.
//

import Foundation

/// An event that has everything but an author and a signature.
///
/// It is the type NIP-46 sends to a remote signer, and a signer of any kind takes it — so
/// code that has nothing to do with NIP-46 can use this name for it.
public typealias UnsignedEvent = NIP46.UnsignedEvent

/// Something that can sign and encrypt as one Nostr identity: a key held here, or a signer
/// somewhere else.
///
/// Code that builds events should take `any NostrSigner` rather than a ``KeyPair``. It then
/// works the same for an app that holds the key (``KeyPairSigner``) and for one whose key
/// lives in another app or on another device (a NIP-46 remote signer).
///
/// Every requirement is `async` and may take a long time to return: a remote signer may be
/// waiting for its user to approve the request.
public protocol NostrSigner: Sendable {
    /// The identity's public key, in hex.
    func publicKey() async throws -> PublicKey

    /// Signs `template` as this identity.
    ///
    /// - Returns: The event with its id, author and signature. It carries the template's
    ///   kind, content and timestamp and every one of its tags, and its signature verifies.
    ///   Some signers add tags of their own (a `p` tag for a mention they found in the
    ///   content, say); they never take any away.
    func sign(_ template: UnsignedEvent) async throws -> NostrEvent

    /// Encrypts `plaintext` for `peer` with NIP-44.
    func nip44Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String

    /// Decrypts a NIP-44 payload that `peer` encrypted for this identity (or this identity for `peer`).
    func nip44Decrypt(_ payload: String, from peer: PublicKey) async throws -> String

    /// Encrypts `plaintext` for `peer` with NIP-04. Deprecated by NIP-44; only for talking to
    /// software that knows nothing newer.
    func nip04Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String

    /// Decrypts a NIP-04 ciphertext exchanged with `peer`.
    func nip04Decrypt(_ ciphertext: String, from peer: PublicKey) async throws -> String
}

/// What can be wrong with a signer's answer.
public enum SignerError: LocalizedError, Sendable, Equatable {
    /// The signer returned an event that is not the one it was asked to sign: another kind,
    /// other content, another timestamp, another author, or without some of its tags.
    case signedDifferentEvent
    /// The signer returned an event whose id or signature does not verify.
    case invalidSignature

    public var errorDescription: String? {
        switch self {
        case .signedDifferentEvent:
            return "The signer returned a different event from the one it was asked to sign"
        case .invalidSignature:
            return "The signer returned an event whose signature does not verify"
        }
    }
}

// MARK: - Checked signing

extension NostrSigner {
    /// Signs `template` and checks the answer before returning it.
    ///
    /// A signer in another process is another program: it can be out of date, mistaken or
    /// hostile. This makes sure that what comes back is the template that went out, signed
    /// by the expected author, with an id and a signature that verify — so that nothing
    /// built on top publishes an event the caller did not write.
    ///
    /// - Parameters:
    ///   - template: The event to sign.
    ///   - author: The public key the event must be signed by. Pass it when it is known;
    ///     with `nil` any author is accepted.
    /// - Throws: ``SignerError`` when the answer does not hold up, or whatever the signer throws.
    public func signChecked(_ template: UnsignedEvent, as author: PublicKey? = nil) async throws -> NostrEvent {
        let event = try await sign(template)
        try template.check(signed: event, by: author)
        return event
    }
}

// MARK: - A signer that holds the key

/// A signer that holds the private key itself.
public struct KeyPairSigner: NostrSigner {
    private let keyPair: KeyPair

    /// Creates a signer for `keyPair`.
    public init(_ keyPair: KeyPair) {
        self.keyPair = keyPair
    }

    public func publicKey() async throws -> PublicKey {
        keyPair.publicKey
    }

    public func sign(_ template: UnsignedEvent) async throws -> NostrEvent {
        try keyPair.signEvent(template.unsigned(by: keyPair.publicKey))
    }

    public func nip44Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String {
        try keyPair.encryptNIP44(message: plaintext, to: peer)
    }

    public func nip44Decrypt(_ payload: String, from peer: PublicKey) async throws -> String {
        try keyPair.decryptNIP44(payload: payload, from: peer)
    }

    public func nip04Encrypt(_ plaintext: String, to peer: PublicKey) async throws -> String {
        try keyPair.encrypt(message: plaintext, to: peer)
    }

    public func nip04Decrypt(_ ciphertext: String, from peer: PublicKey) async throws -> String {
        try keyPair.decrypt(message: ciphertext, from: peer)
    }
}

// MARK: - Templates

extension NIP46.UnsignedEvent {
    /// When the event says it was created.
    public var createdAt: Date {
        Date(timeIntervalSince1970: TimeInterval(created_at))
    }

    /// This template as an event by `author` that has no id and no signature yet.
    public func unsigned(by author: PublicKey) -> NostrEvent {
        NostrEvent(pubkey: author, createdAt: createdAt, kind: kind, tags: tags, content: content)
    }

    /// Whether `event` is this template with an author, an id and a signature added.
    ///
    /// Kind, content and timestamp have to be the template's. Every tag of the template has
    /// to be there, in the template's order; tags a signer added besides are accepted,
    /// because signers built on some libraries add the tags they derive from the content.
    /// It says nothing about whether the signature is valid.
    public func isTemplate(of event: NostrEvent) -> Bool {
        guard event.kind == kind, event.content == content, event.createdAt == created_at else {
            return false
        }
        var remaining = tags[...]
        for tag in event.tags where tag == remaining.first {
            remaining = remaining.dropFirst()
        }
        return remaining.isEmpty
    }

    /// Checks that `event` is this template, signed.
    ///
    /// - Parameters:
    ///   - event: What a signer returned.
    ///   - author: The public key that must have signed it, when known.
    /// - Throws: ``SignerError/signedDifferentEvent`` or ``SignerError/invalidSignature``.
    public func check(signed event: NostrEvent, by author: PublicKey? = nil) throws {
        guard isTemplate(of: event) else { throw SignerError.signedDifferentEvent }
        if let author, event.pubkey != author { throw SignerError.signedDifferentEvent }
        guard (try? KeyPair.verifyEvent(event)) == true else { throw SignerError.invalidSignature }
    }
}
