//
//  NIP98.swift
//  CoreNostr
//
//  NIP-98: HTTP Auth, and the authorization events of Blossom (BUD-01)
//  https://github.com/nostr-protocol/nips/blob/master/98.md
//  https://github.com/hzrd149/blossom/blob/master/buds/01.md
//

import Foundation

/// NIP-98: proving to an HTTP server who is asking, with a signed event in the
/// `Authorization` header.
public enum NIP98 {

    /// The kind 27235 event that authorizes one HTTP request, as a template for a ``NostrSigner``.
    ///
    /// Servers compare the `u` tag with the request URL character for character, query
    /// included, and accept the event for about a minute after `createdAt`.
    ///
    /// - Parameters:
    ///   - url: The absolute URL of the request, exactly as it will be sent
    ///   - method: The HTTP method, for example `"POST"`
    ///   - payloadSHA256: The SHA-256 of the request body in hex, for requests that have one
    ///   - createdAt: When the request is made
    /// - Returns: The unsigned authorization event
    public static func authorizationTemplate(
        url: String,
        method: String,
        payloadSHA256: String? = nil,
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        var tags: [[String]] = [["u", url], ["method", method.uppercased()]]
        if let payloadSHA256 {
            tags.append(["payload", payloadSHA256.lowercased()])
        }
        return UnsignedEvent(kind: EventKind.httpAuthorization, content: "", tags: tags, createdAt: createdAt)
    }

    /// The value of the `Authorization` header for a signed authorization event:
    /// `Nostr <base64 of the event's JSON>`.
    ///
    /// Blossom uses the same header format for its kind 24242 events.
    /// - Returns: The header value, or nil if the event cannot be encoded
    public static func headerValue(for signed: NostrEvent) -> String? {
        guard let json = signed.jsonString else { return nil }
        return "Nostr " + Data(json.utf8).base64EncodedString()
    }
}

/// Blossom: media servers that store files under their SHA-256 (NIP-B7 and the BUD documents).
public enum Blossom {

    /// What a Blossom authorization event allows.
    public enum Action: String, Sendable, CaseIterable {
        /// Download a blob.
        case get
        /// Upload a blob.
        case upload
        /// List the blobs of a public key.
        case list
        /// Delete a blob.
        case delete
    }

    /// The kind 24242 event that authorizes one action on a Blossom server (BUD-01), as a
    /// template for a ``NostrSigner``.
    ///
    /// - Parameters:
    ///   - action: What is being authorized
    ///   - sha256: The hashes of the blobs concerned, in hex — required for uploads and deletions
    ///   - expiration: When the authorization stops being valid
    ///   - description: A sentence a person can read, shown by signers ("Upload photo.jpg")
    ///   - createdAt: When the authorization was made
    /// - Returns: The unsigned authorization event
    public static func authorizationTemplate(
        action: Action,
        sha256: [String] = [],
        expiration: Date,
        description: String,
        createdAt: Date = Date()
    ) -> UnsignedEvent {
        var tags: [[String]] = [["t", action.rawValue]]
        tags.append(contentsOf: sha256.map { ["x", $0.lowercased()] })
        tags.append(["expiration", String(Int64(expiration.timeIntervalSince1970))])
        return UnsignedEvent(kind: EventKind.blossomAuthorization, content: description, tags: tags, createdAt: createdAt)
    }

    /// The value of the `Authorization` header for a signed Blossom authorization event.
    public static func headerValue(for signed: NostrEvent) -> String? {
        NIP98.headerValue(for: signed)
    }

    /// What a Blossom server answers after an upload (BUD-02).
    public struct BlobDescriptor: Sendable, Equatable, Decodable {
        /// Where the blob can be fetched.
        public let url: String
        /// The blob's SHA-256, in hex.
        public let sha256: String
        /// The size in bytes.
        public let size: Int
        /// The MIME type, when the server knows it.
        public let type: String?
        /// When the server received it (Unix seconds).
        public let uploaded: Int64?

        public init(url: String, sha256: String, size: Int, type: String? = nil, uploaded: Int64? = nil) {
            self.url = url
            self.sha256 = sha256
            self.size = size
            self.type = type
            self.uploaded = uploaded
        }
    }

    /// The servers a kind 10063 list names, in the author's order of preference (BUD-03).
    public static func servers(from event: NostrEvent) -> [String] {
        guard event.kind == EventKind.blossomServerList else { return [] }
        var seen = Set<String>()
        return event.tags.compactMap { tag in
            guard tag.count >= 2, tag[0] == "server", !tag[1].isEmpty, seen.insert(tag[1]).inserted else { return nil }
            return tag[1]
        }
    }

    /// A kind 10063 server list, as a template for a ``NostrSigner``.
    public static func serverListTemplate(servers: [String], createdAt: Date = Date()) -> UnsignedEvent {
        UnsignedEvent(
            kind: EventKind.blossomServerList,
            content: "",
            tags: servers.map { ["server", $0] },
            createdAt: createdAt
        )
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// NIP-98: HTTP authorization
    public static let httpAuthorization = 27235

    /// Blossom (BUD-01): authorization of an action on a media server
    public static let blossomAuthorization = 24242

    /// Blossom (BUD-03): the media servers an account uses
    public static let blossomServerList = 10063

    /// NIP-96: the file storage servers an account uses
    public static let fileServerList = 10096

    /// NIP-78: arbitrary application data
    public static let applicationData = 30078

    /// NIP-84: highlight
    public static let highlight = 9802
}
