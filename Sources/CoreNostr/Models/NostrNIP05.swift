//
//  NostrNIP05.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// A NIP-05 internet identifier for mapping Nostr keys to DNS-based identifiers.
///
/// NIP-05 provides a way to map human-readable internet identifiers (like email addresses)
/// to Nostr public keys through DNS-based verification using well-known JSON endpoints.
///
/// ## Example
/// ```swift
/// let identifier = try NostrNIP05Identifier(identifier: "bob@example.com")
/// print(identifier.localPart) // "bob"
/// print(identifier.domain) // "example.com"
/// 
/// let verifier = NostrNIP05Verifier()
/// let isValid = try await verifier.verify(identifier: identifier, publicKey: pubkey)
/// ```
///
/// ## Usage Notes
/// - NIP-05 is for identification, not verification (except for domain owners)
/// - Clients should always follow public keys, not NIP-05 addresses
/// - The `_@domain` format represents the "root" identifier for a domain
public struct NostrNIP05Identifier: Codable, Hashable, Sendable {
    /// The local part of the identifier (before the @)
    public let localPart: String
    
    /// The domain part of the identifier (after the @)
    public let domain: String
    
    /// The full identifier string
    public var identifier: String {
        return "\(localPart)@\(domain)"
    }
    
    /// Whether this is a root identifier (_@domain)
    public var isRootIdentifier: Bool {
        return localPart == "_"
    }
    
    /// The display identifier (shows just domain for root identifiers)
    public var displayIdentifier: String {
        return isRootIdentifier ? domain : identifier
    }
    
    /// Creates a NIP-05 identifier from a string.
    ///
    /// The text is one name, one `@` and one domain, read without regard to case and to
    /// space around it. The name is made of the characters NIP-05 allows (`a-z 0-9 - _ .`).
    /// The domain is a host name and nothing else — no port, no path, no user: the
    /// identifier decides which host is asked, so nothing in it may steer the request
    /// anywhere but to that host's well-known address.
    ///
    /// - Parameter identifier: The identifier string in format "local@domain"
    /// - Throws: ``NostrError/invalidNIP05(identifier:reason:)`` if the identifier format is invalid
    public init(identifier: String) throws {
        let parts = identifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            throw NostrError.invalidNIP05(identifier: identifier, reason: "Must be in format 'name@domain.com' or '_@domain.com'")
        }
        
        let localPart = String(parts[0])
        let domain = String(parts[1])
        
        guard !localPart.isEmpty, localPart.utf8.allSatisfy(Self.isNameCharacter) else {
            throw NostrError.invalidNIP05(identifier: identifier, reason: "Local part contains invalid characters")
        }
        guard Validation.isHostName(domain) else {
            throw NostrError.invalidNIP05(identifier: identifier, reason: "Domain format is invalid")
        }
        
        self.localPart = localPart
        self.domain = domain
    }
    
    /// Creates a NIP-05 identifier from local and domain parts.
    ///
    /// - Parameters:
    ///   - localPart: The local part (before @)
    ///   - domain: The domain part (after @)
    /// - Throws: ``NostrError/invalidNIP05(identifier:reason:)`` if the parts are invalid
    public init(localPart: String, domain: String) throws {
        try self.init(identifier: "\(localPart)@\(domain)")
    }
    
    /// The well-known URL for this identifier.
    public var wellKnownURL: URL? {
        // Both parts are made of characters that stand for themselves in a URL.
        URL(string: "https://\(domain)/.well-known/nostr.json?name=\(localPart)")
    }

    /// The characters NIP-05 allows in a name: `a-z0-9-_.`
    private static func isNameCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."):
            true
        default:
            false
        }
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case localPart
        case domain
    }

    /// Decodes an identifier, holding stored text to the same rules as typed text.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let localPart = try container.decode(String.self, forKey: .localPart)
        let domain = try container.decode(String.self, forKey: .domain)
        do {
            try self.init(localPart: localPart, domain: domain)
        } catch {
            throw DecodingError.dataCorruptedError(forKey: .domain, in: container, debugDescription: "Not a NIP-05 identifier")
        }
    }
}

/// The response structure from a NIP-05 well-known JSON endpoint.
///
/// A domain's document is read for what is usable in it: an entry that is not what NIP-05
/// describes — a name whose value is no text, a relay list that is no list — is passed
/// over rather than allowed to make every other name in the document unreadable.
public struct NostrNIP05Response: Codable, Sendable {
    /// Mapping of names to public keys
    public let names: [String: PublicKey]
    
    /// Optional mapping of public keys to relay URLs
    public let relays: [PublicKey: [String]]?
    
    /// Creates a NIP-05 response.
    ///
    /// - Parameters:
    ///   - names: Mapping of names to public keys
    ///   - relays: Optional mapping of public keys to relay URLs
    public init(names: [String: PublicKey], relays: [PublicKey: [String]]? = nil) {
        self.names = names
        self.relays = relays
    }
    
    /// Gets the public key for a given name.
    ///
    /// Names are compared without regard to case, as NIP-05 has it. The name as the
    /// document spells it in lower case comes first; another spelling counts only while
    /// every such spelling names the same key.
    ///
    /// - Parameter name: The local part to look up
    /// - Returns: The public key in lower-case hex if the document lists one for the name
    ///   and it is a public key, nil otherwise
    public func publicKey(for name: String) -> PublicKey? {
        let wanted = name.lowercased()
        let listed: PublicKey?
        if let exact = names[wanted] {
            listed = exact
        } else {
            let spellings = Set(names.lazy.filter { $0.key.lowercased() == wanted }.map { $0.value.lowercased() })
            listed = spellings.count == 1 ? spellings.first : nil
        }

        guard let key = listed?.lowercased(), Validation.isValidPublicKey(key) else { return nil }
        return key
    }
    
    /// Gets the relay URLs for a given public key.
    ///
    /// - Parameter publicKey: The public key to look up
    /// - Returns: The relay URLs the document lists for the key, without entries that are
    ///   no relay URLs; an empty array if there are none
    public func relayURLs(for publicKey: PublicKey) -> [String] {
        let wanted = publicKey.lowercased()
        let listed = relays?[wanted] ?? relays?.first { $0.key.lowercased() == wanted }?.value ?? []
        return listed.filter(Validation.isValidRelayURL)
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case names
        case relays
    }

    /// A key of a JSON object whose keys are data: names, public keys.
    private struct Entry: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }

    /// Decodes a well-known document. `names` has to be there, as an object; within it,
    /// and in `relays`, what cannot be read is left out.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let names = try container.nestedContainer(keyedBy: Entry.self, forKey: .names)
        self.names = names.allKeys.reduce(into: [:]) { result, name in
            result[name.stringValue] = try? names.decode(String.self, forKey: name)
        }

        guard let relays = try? container.nestedContainer(keyedBy: Entry.self, forKey: .relays) else {
            self.relays = nil
            return
        }
        self.relays = relays.allKeys.reduce(into: [:]) { result, key in
            result[key.stringValue] = relays.lenientList(key, of: String.self)
        }
    }
}

// MARK: - Transport

/// Fetches the document a domain publishes for NIP-05.
///
/// This is the only part of NIP-05 that touches the network, and so the part an app may
/// want to supply itself — to send the request through its own HTTP stack, or to answer
/// from a fixture in a test. ``URLSessionNIP05Transport`` is the one used otherwise.
///
/// An implementation has two duties that NIP-05 gives whoever fetches the document:
/// - it **does not follow redirects** — a redirect would let another host answer for the
///   domain; the answer has to come from the domain that was asked;
/// - it does not read without limit: the document comes from whatever domain an account
///   chose to name in its profile.
public protocol NIP05Transport: Sendable {
    /// The body of `https://<domain>/.well-known/nostr.json?name=<name>`.
    ///
    /// - Parameters:
    ///   - domain: The host to ask, as a ``NostrNIP05Identifier`` holds it
    ///   - name: The local part asked about, as a ``NostrNIP05Identifier`` holds it
    /// - Returns: The body of a response with status 200
    /// - Throws: When the domain could not be asked, answered with another status (a
    ///   redirect included), or sent more than the implementation is willing to read
    func wellKnown(domain: String, name: String) async throws -> Data
}

/// The NIP-05 transport on `URLSession`.
///
/// Whatever session it is given, each request is sent without cookies and past the cache,
/// refuses to be redirected, has to be answered in full before the timeout, and is given
/// up once the body grows past the limit.
public struct URLSessionNIP05Transport: NIP05Transport {
    /// The most a well-known document may weigh by default: 256 KB.
    public static let defaultMaximumBodySize = 256 * 1024

    private let session: URLSession
    private let timeout: TimeInterval
    private let maximumBodySize: Int

    /// Creates the transport.
    ///
    /// - Parameters:
    ///   - session: The session to send requests on
    ///   - timeout: How long a domain has to answer completely, in seconds (1 to 120)
    ///   - maximumBodySize: The size in bytes past which a document is given up
    public init(
        session: URLSession = .shared,
        timeout: TimeInterval = 10,
        maximumBodySize: Int = URLSessionNIP05Transport.defaultMaximumBodySize
    ) {
        self.session = session
        self.timeout = timeout.isFinite ? min(max(timeout, 1), 120) : 10
        self.maximumBodySize = max(0, maximumBodySize)
    }

    public func wellKnown(domain: String, name: String) async throws -> Data {
        // The address is built from an identifier, never from the text as given: what is
        // no host name and no NIP-05 name does not reach the URL.
        let identifier = try NostrNIP05Identifier(localPart: name, domain: domain)
        guard let url = identifier.wellKnownURL else {
            throw NostrError.invalidURI(uri: identifier.identifier, reason: "Failed to construct well-known URL")
        }

        // The request's own timeout only limits the silence between two packets; a host
        // that keeps sending a little would be read for as long as it liked.
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { [timeout] in
                try await Task.sleep(for: .seconds(timeout))
                throw NostrError.timeout(operation: "NIP-05 lookup", duration: timeout)
            }
            group.addTask {
                try await body(at: url)
            }
            defer { group.cancelAll() }

            guard let body = try await group.next() else {
                throw NostrError.timeout(operation: "NIP-05 lookup", duration: timeout)
            }
            return body
        }
    }

    private func body(at url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false

        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectRefuser())

        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw NostrError.networkError(operation: .receive, reason: "The well-known endpoint did not answer over HTTP")
        }
        guard status == 200 else {
            throw NostrError.networkError(
                operation: .receive,
                reason: (300..<400).contains(status)
                    ? "Redirects not allowed for well-known endpoints per NIP-05"
                    : "HTTP error \(status) from well-known endpoint"
            )
        }

        let tooLarge = NostrError.networkError(
            operation: .receive,
            reason: "The well-known document is larger than \(maximumBodySize) bytes"
        )
        guard response.expectedContentLength <= Int64(maximumBodySize) else { throw tooLarge }

        var body = Data()
        for try await byte in bytes {
            guard body.count < maximumBodySize else { throw tooLarge }
            body.append(byte)
        }
        return body
    }
}

/// NIP-05 has the document served without a redirect, and has whoever fetches it ignore
/// one. Answering a redirect with "no request" makes the redirect itself the response.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

// MARK: - Verifier

/// A verifier for NIP-05 identifiers.
///
/// This class handles the verification process of NIP-05 identifiers by fetching
/// the well-known JSON endpoint and validating the mapping.
public final class NostrNIP05Verifier: Sendable {
    private let transport: any NIP05Transport

    /// Creates a verifier that fetches documents through a transport of the caller's.
    ///
    /// - Parameter transport: What fetches the well-known document
    public init(transport: any NIP05Transport) {
        self.transport = transport
    }
    
    /// Creates a new NIP-05 verifier on ``URLSessionNIP05Transport``.
    ///
    /// - Parameters:
    ///   - urlSession: The URL session to use for requests (defaults to shared)
    ///   - timeout: Request timeout in seconds (defaults to 10)
    public convenience init(urlSession: URLSession = .shared, timeout: TimeInterval = 10) {
        self.init(transport: URLSessionNIP05Transport(session: urlSession, timeout: timeout))
    }
    
    /// Verifies a NIP-05 identifier against a public key.
    ///
    /// This method fetches the well-known JSON endpoint and checks if the identifier
    /// maps to the given public key.
    ///
    /// - Parameters:
    ///   - identifier: The NIP-05 identifier to verify
    ///   - publicKey: The public key to verify against
    /// - Returns: True if the identifier is valid for the public key
    /// - Throws: Network or parsing errors
    public func verify(identifier: NostrNIP05Identifier, publicKey: PublicKey) async throws -> Bool {
        let response = try await fetchWellKnownResponse(for: identifier)
        return response.publicKey(for: identifier.localPart) == publicKey.lowercased()
    }
    
    /// Discovers a public key from a NIP-05 identifier.
    ///
    /// This method fetches the well-known JSON endpoint and returns the public key
    /// mapped to the identifier.
    ///
    /// - Parameter identifier: The NIP-05 identifier to discover
    /// - Returns: The public key if found, nil otherwise
    /// - Throws: Network or parsing errors
    public func discoverPublicKey(for identifier: NostrNIP05Identifier) async throws -> PublicKey? {
        let response = try await fetchWellKnownResponse(for: identifier)
        return response.publicKey(for: identifier.localPart)
    }
    
    /// Fetches the well-known JSON response for an identifier.
    ///
    /// - Parameter identifier: The NIP-05 identifier
    /// - Returns: The parsed well-known response
    /// - Throws: Network or parsing errors
    public func fetchWellKnownResponse(for identifier: NostrNIP05Identifier) async throws -> NostrNIP05Response {
        let data = try await transport.wellKnown(domain: identifier.domain, name: identifier.localPart)
        do {
            return try JSONDecoder().decode(NostrNIP05Response.self, from: data)
        } catch {
            throw NostrError.serializationError(type: "NIP-05 well-known response", reason: "The document is not what NIP-05 describes")
        }
    }
}

/// A discovery service for finding users by NIP-05 identifiers.
public final class NostrNIP05Discovery: Sendable {
    private let verifier: NostrNIP05Verifier
    
    /// Creates a new NIP-05 discovery service.
    ///
    /// - Parameter verifier: The verifier to use (defaults to new instance)
    public init(verifier: NostrNIP05Verifier = NostrNIP05Verifier()) {
        self.verifier = verifier
    }
    
    /// Discovers a user's information from their NIP-05 identifier.
    ///
    /// This method performs the reverse lookup: it fetches the well-known JSON
    /// to get the public key, then can be used to find the user's metadata event.
    ///
    /// - Parameter identifier: The NIP-05 identifier to discover
    /// - Returns: Discovery result with public key and optional relay URLs
    /// - Throws: Network or parsing errors
    public func discover(identifier: NostrNIP05Identifier) async throws -> NostrNIP05DiscoveryResult? {
        let response = try await verifier.fetchWellKnownResponse(for: identifier)
        
        guard let publicKey = response.publicKey(for: identifier.localPart) else {
            return nil
        }
        
        let relayURLs = response.relayURLs(for: publicKey)
        
        return NostrNIP05DiscoveryResult(
            identifier: identifier,
            publicKey: publicKey,
            relayURLs: relayURLs
        )
    }
}

/// The result of a NIP-05 discovery operation.
public struct NostrNIP05DiscoveryResult: Codable, Hashable, Sendable {
    /// The NIP-05 identifier that was discovered
    public let identifier: NostrNIP05Identifier
    
    /// The public key associated with the identifier
    public let publicKey: PublicKey
    
    /// Optional relay URLs where the user can be found
    public let relayURLs: [String]
    
    /// Creates a discovery result.
    ///
    /// - Parameters:
    ///   - identifier: The NIP-05 identifier
    ///   - publicKey: The associated public key
    ///   - relayURLs: Optional relay URLs
    public init(identifier: NostrNIP05Identifier, publicKey: PublicKey, relayURLs: [String] = []) {
        self.identifier = identifier
        self.publicKey = publicKey
        self.relayURLs = relayURLs
    }
}

// MARK: - Extensions

extension NostrNIP05Identifier: CustomStringConvertible {
    public var description: String {
        return displayIdentifier
    }
}

extension NostrNIP05Identifier: ExpressibleByStringLiteral {
    /// Creates a NIP-05 identifier from a string literal.
    ///
    /// - Warning: This initializer traps on invalid input. It's safe for
    ///   **compile-time string literals that you have already validated by
    ///   eye** (typically test fixtures and built-in service identifiers);
    ///   it is **not safe** for runtime input, network-sourced strings, or
    ///   anything a user could mistype. For those cases use
    ///   ``init(identifier:)`` which throws.
    ///
    ///   If you are tempted to write
    ///   `let id: NostrNIP05Identifier = someRuntimeString`, stop — that's
    ///   a latent crash. Call `try NostrNIP05Identifier(identifier: …)`.
    ///
    /// - Parameter value: A valid NIP-05 identifier string (e.g., "user@example.com")
    public init(stringLiteral value: String) {
        do {
            try self.init(identifier: value)
        } catch {
            fatalError("Invalid NIP-05 identifier literal '\(value)': \(error.localizedDescription). Use try NostrNIP05Identifier(identifier:) for runtime parsing.")
        }
    }
}

