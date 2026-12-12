//
//  ReplaceableEventEditor.swift
//  CoreNostr
//
//  Changing a replaceable event without losing what is already in it.
//

import Foundation

/// Builds the next version of a replaceable event from the current one.
///
/// A follow list, a mute list or a profile is one event that replaces its predecessor
/// entirely. Whoever writes the next version is responsible for everything in it — also
/// for what another client put there and this one does not understand. Each function here
/// therefore takes the **newest version known** and changes only what it was asked to:
/// every other tag, the content, and unknown JSON fields survive.
///
/// Pass `nil` as the current version only when the account is known to have none. An
/// event built on `nil` because the current one could not be fetched erases it.
public enum ReplaceableEventEditor {
    
    // MARK: - Follow list (kind 3)
    
    /// The next version of a follow list.
    ///
    /// - Parameters:
    ///   - current: The newest kind 3 event of the account, or nil if it has none
    ///   - following: Public keys to add. Keys already followed are left as they are, with
    ///     their relay hint and petname.
    ///   - unfollowing: Public keys to remove
    ///   - createdAt: When the change was made
    /// - Returns: The unsigned kind 3 event
    public static func followList(
        from current: NostrEvent?,
        following: [PublicKey] = [],
        unfollowing: [PublicKey] = [],
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        tagList(
            kind: EventKind.followList.rawValue,
            from: current,
            adding: following.map { ["p", $0] },
            removing: unfollowing.map { ["p", $0] },
            createdAt: createdAt
        )
    }
    
    // MARK: - Lists whose items are tags (NIP-51, NIP-65, NIP-17, Blossom)
    
    /// The next version of an event whose public items are tags: a mute list, bookmarks,
    /// pinned notes, interests, a follow set, a relay list.
    ///
    /// Two tags name the same item when their first two entries are equal: adding an item
    /// that is already listed changes nothing (the listed tag keeps its extra entries), and
    /// removing takes out every tag that names the item.
    ///
    /// - Parameters:
    ///   - kind: The list's kind. It must be `current`'s kind when there is a current version.
    ///   - current: The newest version, or nil if the account has none
    ///   - adding: Tags to add, appended in order — for a new addressable list include its `d` tag
    ///   - removing: Tags to remove; only their first two entries are compared
    ///   - content: The new content, or nil to keep the current one (for lists this is the
    ///     encrypted private part)
    ///   - createdAt: When the change was made
    /// - Returns: The unsigned event
    public static func tagList(
        kind: Int,
        from current: NostrEvent?,
        adding: [[String]] = [],
        removing: [[String]] = [],
        content: String? = nil,
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        func item(_ tag: [String]) -> [String]? {
            tag.count >= 2 ? [tag[0], tag[1]] : nil
        }
        
        let removed = Set(removing.compactMap(item))
        var tags = (current?.tags ?? []).filter { tag in
            item(tag).map { !removed.contains($0) } ?? true
        }
        
        var listed = Set(tags.compactMap(item))
        for tag in adding {
            guard let named = item(tag) else {
                tags.append(tag)
                continue
            }
            if listed.insert(named).inserted {
                tags.append(tag)
            }
        }
        
        return UnsignedEvent(
            kind: kind,
            content: content ?? current?.content ?? "",
            tags: tags,
            createdAt: createdAt
        )
    }
    
    /// The next version of an event whose tags are replaced as a whole — a relay list
    /// (kind 10002), DM relays (kind 10050), a media server list — keeping every tag whose
    /// name is not one of `names`.
    ///
    /// - Parameters:
    ///   - kind: The event's kind
    ///   - current: The newest version, or nil if the account has none
    ///   - names: The tag names this change owns, for example `["r"]`
    ///   - tags: The tags that take the place of all current tags with those names
    ///   - createdAt: When the change was made
    /// - Returns: The unsigned event
    public static func replacingTags(
        kind: Int,
        from current: NostrEvent?,
        named names: Set<String>,
        with tags: [[String]],
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        let kept = (current?.tags ?? []).filter { tag in
            tag.first.map { !names.contains($0) } ?? true
        }
        return UnsignedEvent(
            kind: kind,
            content: current?.content ?? "",
            tags: tags + kept,
            createdAt: createdAt
        )
    }
    
    // MARK: - Profile (kind 0)
    
    /// The next version of a profile.
    ///
    /// The content of a kind 0 event is a JSON object that any client may have added fields
    /// to. Only the fields named in `changes` are touched.
    ///
    /// - Parameters:
    ///   - current: The newest kind 0 event of the account, or nil if it has none
    ///   - changes: Field name → new value; a nil value removes the field
    ///   - createdAt: When the change was made
    /// - Returns: The unsigned kind 0 event
    /// - Throws: ``NostrError/serializationError(type:reason:)`` if the result cannot be written as JSON
    public static func profile(
        from current: NostrEvent?,
        changes: [String: String?],
        createdAt: Date = Date()
    ) throws -> UnsignedEvent {
        var fields: [String: Any] = [:]
        if let current,
           let object = try? JSONSerialization.jsonObject(with: Data(current.content.utf8)) as? [String: Any] {
            fields = object
        }
        
        for (name, value) in changes {
            if let value {
                fields[name] = value
            } else {
                fields.removeValue(forKey: name)
            }
        }
        
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            throw NostrError.serializationError(type: "profile", reason: "The profile's fields cannot be written as JSON")
        }
        
        return UnsignedEvent(
            kind: EventKind.setMetadata.rawValue,
            content: String(decoding: data, as: UTF8.self),
            tags: current?.tags ?? [],
            createdAt: createdAt
        )
    }
}

// MARK: - Private list items (NIP-51)

/// NIP-51: the private half of a list — items that only the list's owner can read.
///
/// Private items are tags like the public ones, written as a JSON array, encrypted by the
/// owner **to the owner's own key** and stored in the event's content.
public enum NIP51 {
    
    /// Encrypts private items for the content of a list event, with NIP-44.
    ///
    /// - Parameters:
    ///   - tags: The private items, as tags (`["p", <pubkey>]`, `["word", "…"]`, …)
    ///   - signer: The list's owner
    /// - Returns: The content of the list event; the empty string when there are no items
    public static func encryptPrivateItems(_ tags: [[String]], signer: any NostrSigner) async throws -> String {
        guard !tags.isEmpty else { return "" }
        let json = String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
        return try await signer.nip44Encrypt(json, to: try await signer.publicKey())
    }
    
    /// Decrypts the private items in a list event's content.
    ///
    /// Lists written before NIP-44 are NIP-04 ciphertexts, recognisable by their `?iv=`
    /// part; both are read.
    ///
    /// - Parameters:
    ///   - content: The list event's content
    ///   - signer: The list's owner
    /// - Returns: The private items as tags; empty for an empty content
    /// - Throws: ``NostrError/serializationError(type:reason:)`` if the decrypted text is not a list of tags
    public static func decryptPrivateItems(from content: String, signer: any NostrSigner) async throws -> [[String]] {
        guard !content.isEmpty else { return [] }
        
        let owner = try await signer.publicKey()
        let json = content.contains("?iv=")
            ? try await signer.nip04Decrypt(content, from: owner)
            : try await signer.nip44Decrypt(content, from: owner)
        
        return try privateItems(inJSON: json)
    }
    
    /// Encrypts private items for the content of a list event, with NIP-44 and a local key.
    ///
    /// - Parameters:
    ///   - tags: The private items, as tags (`["p", <pubkey>]`, `["word", "…"]`, …)
    ///   - keyPair: The key pair of the list's owner
    /// - Returns: The content of the list event; the empty string when there are no items
    public static func encryptPrivateItems(_ tags: [[String]], keyPair: KeyPair) throws -> String {
        guard !tags.isEmpty else { return "" }
        let json = String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
        return try NIP44.encrypt(plaintext: json, senderPrivateKey: keyPair.privateKey, recipientPublicKey: keyPair.publicKey)
    }
    
    /// Decrypts the private items in a list event's content with a local key.
    ///
    /// Lists written before NIP-44 are NIP-04 ciphertexts, recognisable by their `?iv=`
    /// part; both are read.
    ///
    /// - Parameters:
    ///   - content: The list event's content
    ///   - keyPair: The key pair of the list's owner
    /// - Returns: The private items as tags; empty for an empty content
    /// - Throws: ``NostrError/serializationError(type:reason:)`` if the decrypted text is not a list of tags
    public static func decryptPrivateItems(from content: String, keyPair: KeyPair) throws -> [[String]] {
        guard !content.isEmpty else { return [] }
        
        let json = content.contains("?iv=")
            ? try NostrCrypto.decryptMessage(content, with: try keyPair.getSharedSecret(with: keyPair.publicKey))
            : try NIP44.decrypt(payload: content, recipientPrivateKey: keyPair.privateKey, senderPublicKey: keyPair.publicKey)
        
        return try privateItems(inJSON: json)
    }
    
    private static func privateItems(inJSON json: String) throws -> [[String]] {
        guard let tags = try? JSONDecoder().decode([[String]].self, from: Data(json.utf8)) else {
            throw NostrError.serializationError(type: "list items", reason: "The decrypted content is not a list of tags")
        }
        return tags
    }
}
