//
//  NIP46.swift
//  CoreNostr
//
//  NIP-46: Nostr Remote Signing
//  https://github.com/nostr-protocol/nips/blob/master/46.md
//

import Foundation

/// NIP-46: Nostr Remote Signing
///
/// This module provides types and utilities for implementing remote signing,
/// allowing applications to request cryptographic operations from a remote signer
/// (bunker) without exposing private keys to the client application.
public enum NIP46 {
    
    // MARK: - Connection URIs
    
    /// A bunker connection URI provided by a remote signer.
    ///
    /// Format: `bunker://<remote-signer-pubkey>?relay=<relay>&secret=<secret>`
    ///
    /// Used when the remote signer initiates the connection by providing
    /// credentials to the client.
    public struct BunkerURI: Sendable, Equatable {
        /// The remote signer's public key (hex format).
        public let signerPubkey: String
        
        /// Relay URLs for communication.
        public let relays: [String]
        
        /// Optional secret for connection authentication.
        public let secret: String?
        
        /// Initializes from a bunker:// URI string.
        ///
        /// - Parameter uri: The bunker URI string
        /// - Returns: nil if the URI is invalid
        public init?(from uri: String) {
            // Normalize the URI - handle both bunker:// and bunker: prefixes
            let normalized: String
            if uri.hasPrefix("bunker://") {
                normalized = uri
            } else if uri.hasPrefix("bunker:") {
                normalized = "bunker://" + uri.dropFirst("bunker:".count)
            } else {
                return nil
            }
            
            guard let components = URLComponents(string: normalized),
                  components.scheme == "bunker",
                  let host = components.host,
                  Validation.isValidPublicKey(host) else {
                return nil
            }
            
            // Events carry lowercase keys, and keys are compared as strings.
            self.signerPubkey = host.lowercased()
            
            // Parse relay URLs
            var relays: [String] = []
            if let queryItems = components.queryItems {
                for item in queryItems where item.name == "relay" {
                    if let relay = item.value, !relay.isEmpty {
                        relays.append(relay)
                    }
                }
                self.secret = queryItems.first { $0.name == "secret" }?.value
            } else {
                self.secret = nil
            }
            
            guard !relays.isEmpty else {
                return nil
            }
            
            self.relays = relays
        }
        
        /// Creates a BunkerURI directly.
        public init(signerPubkey: String, relays: [String], secret: String? = nil) {
            self.signerPubkey = signerPubkey
            self.relays = relays
            self.secret = secret
        }
    }
    
    /// A nostrconnect URI created by the client for the signer to connect to.
    ///
    /// Format: `nostrconnect://<client-pubkey>?relay=<relay>&secret=<secret>&name=<name>`
    ///
    /// Used when the client initiates the connection and waits for the signer
    /// to respond.
    public struct NostrConnectURI: Sendable, Equatable {
        /// The client's public key (hex format).
        public let clientPubkey: String
        
        /// Relay URLs where the client is listening.
        public let relays: [String]
        
        /// Required secret that the signer must return in its response.
        public let secret: String
        
        /// Optional requested permissions (comma-separated).
        public let permissions: String?
        
        /// Optional client application name.
        public let name: String?
        
        /// Optional client application URL.
        public let url: String?
        
        /// Optional client application image URL.
        public let image: String?
        
        /// Creates a NostrConnectURI.
        public init(
            clientPubkey: String,
            relays: [String],
            secret: String,
            permissions: String? = nil,
            name: String? = nil,
            url: String? = nil,
            image: String? = nil
        ) {
            self.clientPubkey = clientPubkey
            self.relays = relays
            self.secret = secret
            self.permissions = permissions
            self.name = name
            self.url = url
            self.image = image
        }
        
        /// Generates the URI string.
        ///
        /// Query values are percent-encoded with `+` escaped as `%2B`: parsers
        /// that form-decode the query (the spec example itself writes
        /// `name=My+Client`) would otherwise read a literal plus as a space.
        public func toString() -> String {
            var components = URLComponents()
            components.scheme = "nostrconnect"
            components.host = clientPubkey

            var queryItems: [URLQueryItem] = relays.map {
                URLQueryItem(name: "relay", value: Self.percentEncodedQueryValue($0))
            }
            queryItems.append(URLQueryItem(name: "secret", value: Self.percentEncodedQueryValue(secret)))

            if let permissions {
                queryItems.append(URLQueryItem(name: "perms", value: Self.percentEncodedQueryValue(permissions)))
            }
            if let name {
                queryItems.append(URLQueryItem(name: "name", value: Self.percentEncodedQueryValue(name)))
            }
            if let url {
                queryItems.append(URLQueryItem(name: "url", value: Self.percentEncodedQueryValue(url)))
            }
            if let image {
                queryItems.append(URLQueryItem(name: "image", value: Self.percentEncodedQueryValue(image)))
            }

            components.percentEncodedQueryItems = queryItems

            return components.string ?? ""
        }

        /// Parses a nostrconnect:// URI string.
        ///
        /// `name` is form-decoded, so both `My+Client` (the spec's own example,
        /// and what `URLSearchParams` produces) and `My%20Client` read as
        /// "My Client", while an escaped `%2B` stays a literal plus.
        public init?(from uri: String) {
            guard uri.hasPrefix("nostrconnect://") else { return nil }

            guard let components = URLComponents(string: uri),
                  components.scheme == "nostrconnect",
                  let host = components.host,
                  Validation.isValidPublicKey(host) else {
                return nil
            }

            // Events carry lowercase keys, and keys are compared as strings.
            self.clientPubkey = host.lowercased()

            guard let queryItems = components.percentEncodedQueryItems else { return nil }

            var relays: [String] = []
            var secret: String?
            var permissions: String?
            var name: String?
            var url: String?
            var image: String?

            for item in queryItems {
                switch item.name {
                case "relay":
                    if let value = item.value?.removingPercentEncoding, !value.isEmpty {
                        relays.append(value)
                    }
                case "secret":
                    secret = item.value?.removingPercentEncoding
                case "perms":
                    permissions = item.value?.removingPercentEncoding
                case "name":
                    name = item.value.flatMap(Self.formDecoded)
                case "url":
                    url = item.value?.removingPercentEncoding
                case "image":
                    image = item.value?.removingPercentEncoding
                default:
                    break
                }
            }

            guard !relays.isEmpty, let secretValue = secret, !secretValue.isEmpty else {
                return nil
            }

            self.relays = relays
            self.secret = secretValue
            self.permissions = permissions
            self.name = name
            self.url = url
            self.image = image
        }

        /// Characters left bare in a serialized query value: everything the
        /// query allows except the delimiters and `+`.
        private static let queryValueAllowed = CharacterSet.urlQueryAllowed
            .subtracting(CharacterSet(charactersIn: "+&="))

        private static func percentEncodedQueryValue(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? value
        }

        /// Decodes a still-percent-encoded query value as a form field: `+`
        /// becomes a space before percent-decoding, so `%2B` survives as `+`.
        private static func formDecoded(_ encoded: String) -> String? {
            encoded.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        }
    }
    
    // MARK: - Methods
    
    /// NIP-46 remote signing methods.
    public enum Method: String, Sendable, Codable, CaseIterable {
        /// Establish connection with the remote signer.
        case connect = "connect"
        
        /// Sign a Nostr event.
        case signEvent = "sign_event"
        
        /// Ping to check if signer is responsive.
        case ping = "ping"
        
        /// Get the user's public key.
        case getPublicKey = "get_public_key"
        
        /// Encrypt using NIP-04.
        case nip04Encrypt = "nip04_encrypt"
        
        /// Decrypt using NIP-04.
        case nip04Decrypt = "nip04_decrypt"
        
        /// Encrypt using NIP-44.
        case nip44Encrypt = "nip44_encrypt"
        
        /// Decrypt using NIP-44.
        case nip44Decrypt = "nip44_decrypt"
        
        /// Ask the signer which relays the connection should use from now on.
        case switchRelays = "switch_relays"
        
        /// Tell the signer the session is no longer needed.
        case logout = "logout"
    }
    
    // MARK: - Client Metadata
    
    /// What a client says about itself when it connects, so that the signer
    /// can label the connection.
    ///
    /// The fields mirror the `nostrconnect://` query parameters. A `bunker://`
    /// URI carries nothing that identifies the client, so in that flow this —
    /// the fourth `connect` parameter — is the signer's only source for it.
    ///
    /// It is supplied by the client and unauthenticated: a display hint, never
    /// grounds for an authorization decision.
    public struct ClientMetadata: Sendable, Codable, Equatable {
        /// The name of the client application.
        public var name: String?
        
        /// The canonical URL of the client application.
        public var url: String?
        
        /// A small image representing the client application.
        public var image: String?
        
        public init(name: String? = nil, url: String? = nil, image: String? = nil) {
            self.name = name
            self.url = url
            self.image = image
        }
        
        /// Reads the metadata from a `connect` request's fourth parameter.
        ///
        /// - Returns: `nil` if the parameter is not a JSON object. Fields that
        ///   are missing, or are not strings, are left empty.
        public init?(connectParameter: String) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(connectParameter.utf8)) as? [String: Any] else {
                return nil
            }
            self.init(
                name: object["name"] as? String,
                url: object["url"] as? String,
                image: object["image"] as? String
            )
        }
        
        /// The JSON-stringified object sent as the fourth `connect` parameter.
        public func connectParameter() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(self), as: UTF8.self)
        }
    }
    
    // MARK: - Request/Response
    
    /// A request to the remote signer.
    public struct Request: Sendable, Codable {
        /// Unique request identifier.
        public let id: String
        
        /// The method to invoke.
        public let method: String
        
        /// Positional parameters for the method.
        public let params: [String]
        
        /// Creates a new request.
        public init(id: String = UUID().uuidString, method: Method, params: [String] = []) {
            self.id = id
            self.method = method.rawValue
            self.params = params
        }
        
        /// Creates a request with a raw method string.
        public init(id: String = UUID().uuidString, methodString: String, params: [String] = []) {
            self.id = id
            self.method = methodString
            self.params = params
        }
        
        /// Decodes a request, reading a missing `params` as no parameters.
        ///
        /// Clients leave the array out for methods that take none, such as
        /// `ping`. A request the signer cannot decode gets no answer at all,
        /// so the client would be left waiting out its timeout.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decode(String.self, forKey: .id)
            self.method = try container.decode(String.self, forKey: .method)
            self.params = try container.decodeIfPresent([String].self, forKey: .params) ?? []
        }
    }
    
    /// A response from the remote signer.
    public struct Response: Sendable, Codable {
        /// The request ID this response corresponds to.
        public let id: String
        
        /// The result string (interpretation depends on method).
        public let result: String?
        
        /// Error message if the request failed.
        public let error: String?
        
        init(id: String, result: String?, error: String?) {
            self.id = id
            self.result = result
            self.error = error
        }
        
        /// Decodes a response, which has to have a `result` field, an `error`
        /// field, or both.
        ///
        /// Both are optional on the wire, so without this any object with an
        /// `id` would decode as a response — a request included. A request
        /// and its response are encrypted under the same conversation key,
        /// which lets a relay hand a client its own request back; read as a
        /// response, that would look like a success with nothing in it.
        ///
        /// A field that is present and `null` counts: `switch_relays` answers
        /// `null` when there is nothing to change, and some signers write
        /// that as the field's value rather than as a string.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let id = try container.decode(String.self, forKey: .id)
            
            guard container.contains(.result) || container.contains(.error) else {
                throw DecodingError.dataCorrupted(DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "A NIP-46 response has a result or an error"
                ))
            }
            
            self.init(
                id: id,
                result: try container.decodeIfPresent(String.self, forKey: .result),
                error: try container.decodeIfPresent(String.self, forKey: .error)
            )
        }
        
        /// Whether this is an auth_url challenge.
        public var isAuthChallenge: Bool {
            result == "auth_url" && error != nil
        }
        
        /// The auth URL if this is an auth challenge.
        public var authURL: URL? {
            guard isAuthChallenge, let urlString = error else { return nil }
            return URL(string: urlString)
        }
        
        /// Creates a successful response.
        public static func success(id: String, result: String) -> Response {
            Response(id: id, result: result, error: nil)
        }
        
        /// Creates an error response.
        public static func failure(id: String, error: String) -> Response {
            Response(id: id, result: nil, error: error)
        }
        
        /// Creates an auth challenge response.
        public static func authChallenge(id: String, url: String) -> Response {
            Response(id: id, result: "auth_url", error: url)
        }
    }
    
    // MARK: - Unsigned Event for Signing
    
    /// An unsigned event to be sent for remote signing.
    ///
    /// Contains only the fields needed for signing, without id, pubkey, or sig.
    public struct UnsignedEvent: Sendable, Codable, Equatable, Hashable {
        public let kind: Int
        public let content: String
        public let tags: [[String]]
        public let created_at: Int64
        
        public init(kind: Int, content: String, tags: [[String]] = [], createdAt: Date = Date()) {
            self.kind = kind
            self.content = content
            self.tags = tags
            self.created_at = createdAt.unixSeconds
        }
        
        /// Creates from a NostrEvent (strips id, pubkey, sig).
        public init(from event: NostrEvent) {
            self.kind = event.kind
            self.content = event.content
            self.tags = event.tags
            self.created_at = event.createdAt
        }
        
        /// JSON string representation for sending to signer.
        public func toJSON() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = try encoder.encode(self)
            guard let json = String(data: data, encoding: .utf8) else {
                throw NIP46Error.serializationFailed
            }
            return json
        }
    }
    
    // MARK: - Errors
    
    /// Errors that can occur during NIP-46 operations.
    public enum NIP46Error: LocalizedError, Sendable {
        case invalidURI
        case connectionFailed(String)
        case signingFailed(String)
        case encryptionFailed(String)
        case decryptionFailed(String)
        case timeout
        case unauthorized
        /// The signer asked its user, who said no.
        case declined
        case methodNotSupported(String)
        case invalidResponse
        case serializationFailed
        case authRequired(URL)
        case secretMismatch
        case signerDisconnected
        
        public var errorDescription: String? {
            switch self {
            case .invalidURI:
                return "Invalid bunker or nostrconnect URI"
            case .connectionFailed(let reason):
                return "Connection failed: \(reason)"
            case .signingFailed(let reason):
                return "Signing failed: \(reason)"
            case .encryptionFailed(let reason):
                return "Encryption failed: \(reason)"
            case .decryptionFailed(let reason):
                return "Decryption failed: \(reason)"
            case .timeout:
                return "Request timed out"
            case .unauthorized:
                return "Not authorized to perform this operation"
            case .declined:
                return "The request was declined"
            case .methodNotSupported(let method):
                return "Method not supported: \(method)"
            case .invalidResponse:
                return "Invalid response from remote signer"
            case .serializationFailed:
                return "Failed to serialize request"
            case .authRequired(let url):
                return "Authentication required at: \(url)"
            case .secretMismatch:
                return "Connection secret mismatch"
            case .signerDisconnected:
                return "Remote signer disconnected"
            }
        }
    }
    
    // MARK: - Permissions
    
    /// Represents a permission request for a specific method.
    public struct Permission: Sendable, Equatable {
        /// The method being permitted.
        public let method: Method
        
        /// Optional kind restriction for sign_event.
        public let kind: Int?
        
        public init(method: Method, kind: Int? = nil) {
            self.method = method
            self.kind = kind
        }
        
        /// Parses a permission string (e.g., "sign_event:1" or "nip44_encrypt").
        ///
        /// A parameter narrows a permission, so one that cannot be read makes
        /// the whole string invalid. Dropping it instead would turn
        /// `sign_event:1x`, or a `sign_event:` with nothing after it, into
        /// permission to sign every kind. Only `sign_event` takes a parameter,
        /// and it has to be an event kind written in plain digits.
        ///
        /// - Returns: `nil` if the method is unknown or the parameter invalid
        public init?(from string: String) {
            let parts = string.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let method = parts.first.flatMap({ Method(rawValue: String($0)) }) else {
                return nil
            }
            
            guard parts.count == 2 else {
                self.init(method: method)
                return
            }
            
            let parameter = parts[1]
            guard method == .signEvent,
                  !parameter.isEmpty,
                  parameter.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  let kind = Int(parameter),
                  Validation.isValidEventKind(kind) else {
                return nil
            }
            
            self.init(method: method, kind: kind)
        }
        
        /// String representation for transmission.
        public func toString() -> String {
            if let kind = kind {
                return "\(method.rawValue):\(kind)"
            }
            return method.rawValue
        }
    }
    
    /// Parses a comma-separated permissions string.
    public static func parsePermissions(_ string: String) -> [Permission] {
        string.split(separator: ",")
            .compactMap { Permission(from: String($0).trimmingCharacters(in: .whitespaces)) }
    }
    
    /// Formats permissions as a comma-separated string.
    public static func formatPermissions(_ permissions: [Permission]) -> String {
        permissions.map { $0.toString() }.joined(separator: ",")
    }
    
    // MARK: - Event Creation Helpers
    
    /// Creates a NIP-46 request event.
    ///
    /// - Parameters:
    ///   - request: The request to send
    ///   - signerPubkey: The remote signer's public key
    ///   - clientKeyPair: The client's key pair: the request is encrypted
    ///     and signed with it
    /// - Returns: A signed NostrEvent ready to publish
    public static func createRequestEvent(
        request: Request,
        signerPubkey: String,
        clientKeyPair: KeyPair
    ) throws -> NostrEvent {
        // Serialize request to JSON
        let encoder = JSONEncoder()
        let requestData = try encoder.encode(request)
        guard let requestJSON = String(data: requestData, encoding: .utf8) else {
            throw NIP46Error.serializationFailed
        }
        
        // Encrypt with NIP-44
        let encryptedContent = try NIP44.encrypt(
            plaintext: requestJSON,
            senderPrivateKey: clientKeyPair.privateKey,
            recipientPublicKey: signerPubkey
        )
        
        // Create and sign event
        let event = NostrEvent(
            pubkey: clientKeyPair.publicKey,
            createdAt: Date(),
            kind: EventKind.remoteSigningRequest.rawValue,
            tags: [["p", signerPubkey]],
            content: encryptedContent
        )
        
        return try clientKeyPair.signEvent(event)
    }
    
    /// Decrypts and parses a NIP-46 response from an event.
    ///
    /// - Parameters:
    ///   - event: The response event
    ///   - clientSecret: The client's private key for decryption
    ///   - signerPubkey: The signer's public key
    /// - Returns: The parsed response
    public static func parseResponseEvent(
        event: NostrEvent,
        clientSecret: String,
        signerPubkey: String
    ) throws -> Response {
        // Decrypt content
        let decrypted = try NIP44.decrypt(
            payload: event.content,
            recipientPrivateKey: clientSecret,
            senderPublicKey: signerPubkey
        )
        
        // Parse response
        guard let data = decrypted.data(using: .utf8) else {
            throw NIP46Error.invalidResponse
        }
        
        let decoder = JSONDecoder()
        return try decoder.decode(Response.self, from: data)
    }
    
    // MARK: - Request Builders
    
    /// Creates a connect request.
    ///
    /// The parameters are positional — signer key, secret, requested
    /// permissions, client metadata — so one that is left out is written as
    /// an empty string whenever a later one is given.
    ///
    /// - Parameters:
    ///   - signerPubkey: The remote signer's public key
    ///   - secret: The secret from the `bunker://` URI, if it had one
    ///   - permissions: Permissions to ask the signer for
    ///   - metadata: How the client describes itself to the signer. A
    ///     `bunker://` URI says nothing about the client, so a client
    ///     connecting with one should send this.
    public static func connectRequest(
        signerPubkey: String,
        secret: String? = nil,
        permissions: [Permission]? = nil,
        metadata: ClientMetadata? = nil
    ) -> Request {
        let serializedMetadata = metadata.flatMap { try? $0.connectParameter() }
        
        var params = [signerPubkey]
        
        if let secret = secret {
            params.append(secret)
        } else if permissions != nil || serializedMetadata != nil {
            params.append("") // Empty secret placeholder
        }
        
        if let permissions = permissions {
            params.append(formatPermissions(permissions))
        } else if serializedMetadata != nil {
            params.append("") // Empty permissions placeholder
        }
        
        if let serializedMetadata {
            params.append(serializedMetadata)
        }
        
        return Request(method: .connect, params: params)
    }
    
    /// Creates a sign_event request.
    public static func signEventRequest(event: UnsignedEvent) throws -> Request {
        let json = try event.toJSON()
        return Request(method: .signEvent, params: [json])
    }
    
    /// Creates a get_public_key request.
    public static func getPublicKeyRequest() -> Request {
        Request(method: .getPublicKey)
    }
    
    /// Creates a ping request.
    public static func pingRequest() -> Request {
        Request(method: .ping)
    }
    
    /// Creates a switch_relays request.
    public static func switchRelaysRequest() -> Request {
        Request(method: .switchRelays)
    }
    
    /// Creates a logout request.
    public static func logoutRequest() -> Request {
        Request(method: .logout)
    }
    
    /// Reads the result of a `switch_relays` request.
    ///
    /// The signer answers with a JSON-stringified array of relay URLs, or
    /// with `null` when there is nothing to change.
    ///
    /// - Returns: The relays to use from now on, or `nil` if the signer asked
    ///   for no change — or sent something that is not a list of relay URLs,
    ///   which is no reason to abandon relays that work.
    public static func relays(fromSwitchRelaysResult result: String?) -> [String]? {
        guard let result,
              let urls = try? JSONDecoder().decode([String].self, from: Data(result.utf8)) else {
            return nil
        }
        
        let relays = urls.filter(Validation.isValidRelayURL)
        return relays.isEmpty ? nil : relays
    }
    
    /// Formats a list of relays as the result of a `switch_relays` request.
    public static func switchRelaysResult(_ relays: [String]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(relays), as: UTF8.self)
    }
    
    /// Creates a NIP-04 encrypt request.
    public static func nip04EncryptRequest(thirdPartyPubkey: String, plaintext: String) -> Request {
        Request(method: .nip04Encrypt, params: [thirdPartyPubkey, plaintext])
    }
    
    /// Creates a NIP-04 decrypt request.
    public static func nip04DecryptRequest(thirdPartyPubkey: String, ciphertext: String) -> Request {
        Request(method: .nip04Decrypt, params: [thirdPartyPubkey, ciphertext])
    }
    
    /// Creates a NIP-44 encrypt request.
    public static func nip44EncryptRequest(thirdPartyPubkey: String, plaintext: String) -> Request {
        Request(method: .nip44Encrypt, params: [thirdPartyPubkey, plaintext])
    }
    
    /// Creates a NIP-44 decrypt request.
    public static func nip44DecryptRequest(thirdPartyPubkey: String, ciphertext: String) -> Request {
        Request(method: .nip44Decrypt, params: [thirdPartyPubkey, ciphertext])
    }
}
