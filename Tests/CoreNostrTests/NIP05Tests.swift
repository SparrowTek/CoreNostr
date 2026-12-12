//
//  NIP05Tests.swift
//  CoreNostrTests
//
//  NIP-05: which text is an identifier, what is read out of a domain's document, and
//  how the document is fetched. Nothing here reaches a network: the verifier is given a
//  transport that answers from memory, and the `URLSession` transport a session whose
//  requests are answered by a stub in this process.
//

import Testing
import Foundation
@testable import CoreNostr

// MARK: - Support

/// A transport that answers from memory and remembers what it was asked.
private actor ScriptedTransport: NIP05Transport {
    enum Answer: Sendable {
        case document(String)
        case failure
    }

    struct Question: Equatable, Sendable {
        let domain: String
        let name: String
    }

    private let answer: Answer
    private(set) var questions: [Question] = []

    init(_ answer: Answer) {
        self.answer = answer
    }

    func wellKnown(domain: String, name: String) async throws -> Data {
        questions.append(Question(domain: domain, name: name))
        switch answer {
        case .document(let json):
            return Data(json.utf8)
        case .failure:
            throw NostrError.networkError(operation: .receive, reason: "scripted failure")
        }
    }
}

private let bobKey = "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9"
private let aliceKey = "a123456789012345678901234567890123456789012345678901234567890123"

// MARK: - Identifiers

@Suite("NIP-05: identifiers")
struct NIP05IdentifierTests {
    @Test("Text that is one name at one host is an identifier", arguments: [
        ("bob@example.com", "bob", "example.com"),
        ("_@example.com", "_", "example.com"),
        ("Bob@EXAMPLE.COM", "bob", "example.com"),
        ("  bob@example.com\n", "bob", "example.com"),
        ("test-user_123.foo@sub.example-site.com", "test-user_123.foo", "sub.example-site.com"),
        ("a@b.c", "a", "b.c"),
        ("bob@xn--bcher-kva.example", "bob", "xn--bcher-kva.example"),
        ("bob@my_host.example.com", "bob", "my_host.example.com"),
        ("0@1.2.3.4", "0", "1.2.3.4")
    ])
    func valid(text: String, name: String, domain: String) throws {
        let identifier = try NostrNIP05Identifier(identifier: text)

        #expect(identifier.localPart == name)
        #expect(identifier.domain == domain)
        #expect(identifier.wellKnownURL?.absoluteString == "https://\(domain)/.well-known/nostr.json?name=\(name)")
        #expect(identifier.wellKnownURL?.host() == domain)
    }

    @Test("Text that could send the request anywhere else is no identifier", arguments: [
        "",
        "invalid",
        "@example.com",
        "bob@",
        "bob@@example.com",
        "bob@evil.com@example.com",
        "bob!@example.com",
        "bo b@example.com",
        "bob+tag@example.com",
        "bób@example.com",
        "bob@.example.com",
        "bob@example.com.",
        "bob@example..com",
        "bob@localhost",
        "bob@example.com:8443",
        "bob@example.com/path",
        "bob@example.com/.well-known/nostr.json?name=alice",
        "bob@example.com?name=alice",
        "bob@example.com#fragment",
        "bob@user:password@example.com",
        "bob@[::1]",
        "bob@exa mple.com",
        "bob@-example.com",
        "bob@example-.com",
        "bob@bücher.example",
        "bob@example.com%2Fpath",
        "bob@example.com\\path",
        "bob@\u{202E}moc.elpmaxe"
    ])
    func invalid(text: String) {
        #expect(throws: NostrError.self) {
            try NostrNIP05Identifier(identifier: text)
        }
    }

    @Test("A label or a host name beyond what DNS can hold is refused")
    func lengths() throws {
        let longestLabel = String(repeating: "a", count: 63)
        #expect(throws: Never.self) { try NostrNIP05Identifier(identifier: "bob@\(longestLabel).com") }
        #expect(throws: NostrError.self) { try NostrNIP05Identifier(identifier: "bob@\(longestLabel)a.com") }

        let longHost = Array(repeating: String(repeating: "a", count: 49), count: 6).joined(separator: ".")
        #expect(longHost.count > 253)
        #expect(throws: NostrError.self) { try NostrNIP05Identifier(identifier: "bob@\(longHost)") }
    }

    @Test("Identifiers that differ only in case are one identifier")
    func equality() throws {
        let lower = try NostrNIP05Identifier(identifier: "bob@example.com")
        let upper = try NostrNIP05Identifier(identifier: "BOB@EXAMPLE.COM")

        #expect(lower == upper)
        #expect(Set([lower, upper]).count == 1)
    }

    @Test("An identifier survives being stored and read back")
    func codableRoundTrip() throws {
        let identifier = try NostrNIP05Identifier(identifier: "bob@example.com")
        let stored = try JSONEncoder().encode(identifier)

        #expect(try JSONDecoder().decode(NostrNIP05Identifier.self, from: stored) == identifier)
    }

    @Test("Stored text is held to the rules of typed text", arguments: [
        #"{"localPart":"bob","domain":"example.com/.well-known/nostr.json?name=alice"}"#,
        #"{"localPart":"bob","domain":"evil.example@example.com"}"#,
        #"{"localPart":"bob@evil.example","domain":"example.com"}"#,
        #"{"localPart":"","domain":"example.com"}"#,
        #"{"localPart":"bob"}"#
    ])
    func decodingValidates(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(NostrNIP05Identifier.self, from: Data(json.utf8))
        }
    }

    @Test("Stored text in another case is read as the same identifier")
    func decodingNormalises() throws {
        let stored = Data(#"{"localPart":"Bob","domain":"Example.COM"}"#.utf8)
        let identifier = try JSONDecoder().decode(NostrNIP05Identifier.self, from: stored)

        #expect(identifier.identifier == "bob@example.com")
    }
}

// MARK: - The document

@Suite("NIP-05: the well-known document")
struct NIP05DocumentTests {
    private func document(_ json: String) throws -> NostrNIP05Response {
        try JSONDecoder().decode(NostrNIP05Response.self, from: Data(json.utf8))
    }

    @Test("NIP-05's own example")
    func specExample() throws {
        let response = try document(#"""
        {
          "names": {
            "bob": "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9"
          },
          "relays": {
            "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9": [ "wss://relay.example.com", "wss://relay2.example.com" ]
          }
        }
        """#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.relayURLs(for: bobKey) == ["wss://relay.example.com", "wss://relay2.example.com"])
        #expect(response.publicKey(for: "alice") == nil)
        #expect(response.relayURLs(for: aliceKey).isEmpty)
    }

    @Test("A name is found whatever case the document spells it in")
    func nameCase() throws {
        let response = try document(#"{"names":{"Bob":"\#(bobKey)"}}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.publicKey(for: "BOB") == bobKey)
    }

    @Test("Where the document spells a name twice, the lower-case spelling counts")
    func lowerCaseSpellingWins() throws {
        let response = try document(#"{"names":{"Bob":"\#(aliceKey)","bob":"\#(bobKey)"}}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.publicKey(for: "Bob") == bobKey)
    }

    @Test("Spellings that name different keys name none")
    func ambiguousSpellings() throws {
        let response = try document(#"{"names":{"Bob":"\#(aliceKey)","BOB":"\#(bobKey)"}}"#)

        #expect(response.publicKey(for: "bob") == nil)
    }

    @Test("Spellings that name the same key name it")
    func agreeingSpellings() throws {
        let response = try document(#"{"names":{"Bob":"\#(bobKey)","BOB":"\#(bobKey.uppercased())"}}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
    }

    @Test("A key in upper case is the same key")
    func keyCase() throws {
        let response = try document(#"{"names":{"bob":"\#(bobKey.uppercased())"},"relays":{"\#(bobKey.uppercased())":["wss://relay.example.com"]}}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.relayURLs(for: bobKey) == ["wss://relay.example.com"])
    }

    @Test("What is listed for a name but is no public key is not returned as one", arguments: [
        "", "npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg", "b0635d6a", "zz635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9",
        "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9ff"
    ])
    func notAKey(value: String) throws {
        let response = try document(#"{"names":{"bob":"\#(value)"}}"#)

        #expect(response.publicKey(for: "bob") == nil)
    }

    @Test("An entry that cannot be read does not take the others with it")
    func tolerantNames() throws {
        let response = try document(#"""
        {"names":{"broken":42,"list":["x"],"nothing":null,"object":{"a":1},"bob":"\#(bobKey)"},
         "relays":{"\#(bobKey)":["wss://relay.example.com",7,null,{"a":1},["nested"],"wss://relay2.example.com"],
                   "\#(aliceKey)":"wss://not-a-list.example.com",
                   "other":{"a":1}}}
        """#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.publicKey(for: "broken") == nil)
        #expect(response.names.count == 1)
        #expect(response.relayURLs(for: bobKey) == ["wss://relay.example.com", "wss://relay2.example.com"])
        #expect(response.relayURLs(for: aliceKey).isEmpty)
    }

    @Test("Relays that are no relay addresses are left out")
    func relayAddresses() throws {
        let response = try document(#"{"names":{"bob":"\#(bobKey)"},"relays":{"\#(bobKey)":["https://example.com","wss://relay.example.com","javascript:alert(1)","wss://"]}}"#)

        #expect(response.relayURLs(for: bobKey) == ["wss://relay.example.com"])
    }

    @Test("`relays` of another shape is no relays, and the names still count", arguments: [
        #""relays":[]"#, #""relays":"wss://relay.example.com""#, #""relays":null"#, #""relays":7"#
    ])
    func relaysOfAnotherShape(relays: String) throws {
        let response = try document(#"{"names":{"bob":"\#(bobKey)"},\#(relays)}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
        #expect(response.relays == nil)
    }

    @Test("Without `names` as an object there is no document", arguments: [
        "{}", #"{"names":[]}"#, #"{"names":"bob"}"#, #"{"names":null}"#, "[]", "null", "", "<html></html>"
    ])
    func notADocument(json: String) {
        #expect(throws: (any Error).self) {
            try document(json)
        }
    }

    @Test("Members nobody asked about are ignored")
    func unknownMembers() throws {
        let response = try document(#"{"names":{"bob":"\#(bobKey)"},"nip46":{"relays":["wss://relay.example.com"]},"extra":true}"#)

        #expect(response.publicKey(for: "bob") == bobKey)
    }

    @Test("A document survives being encoded and decoded")
    func codableRoundTrip() throws {
        let response = NostrNIP05Response(names: ["bob": bobKey], relays: [bobKey: ["wss://relay.example.com"]])
        let decoded = try JSONDecoder().decode(NostrNIP05Response.self, from: JSONEncoder().encode(response))

        #expect(decoded.names == response.names)
        #expect(decoded.relays == response.relays)
    }
}

// MARK: - The verifier

@Suite("NIP-05: the verifier")
struct NIP05VerifierTests {
    private let bob = "bob@example.com"

    @Test("A name the domain lists for the key is verified, in whatever case the key is given")
    func verified() async throws {
        let transport = ScriptedTransport(.document(#"{"names":{"bob":"\#(bobKey)"}}"#))
        let verifier = NostrNIP05Verifier(transport: transport)
        let identifier = try NostrNIP05Identifier(identifier: "Bob@Example.com")

        #expect(try await verifier.verify(identifier: identifier, publicKey: bobKey))
        #expect(try await verifier.verify(identifier: identifier, publicKey: bobKey.uppercased()))
        #expect(await transport.questions == Array(repeating: .init(domain: "example.com", name: "bob"), count: 2))
    }

    @Test("A name the domain lists for another key, or not at all, is not verified")
    func notVerified() async throws {
        let verifier = NostrNIP05Verifier(transport: ScriptedTransport(.document(#"{"names":{"bob":"\#(bobKey)"}}"#)))

        #expect(try await !verifier.verify(identifier: try NostrNIP05Identifier(identifier: bob), publicKey: aliceKey))
        #expect(try await !verifier.verify(identifier: try NostrNIP05Identifier(identifier: "carol@example.com"), publicKey: bobKey))
    }

    @Test("The key behind a name is found, and nothing for a name that is not listed")
    func discovery() async throws {
        let document = #"{"names":{"bob":"\#(bobKey)"},"relays":{"\#(bobKey)":["wss://relay.example.com"]}}"#
        let verifier = NostrNIP05Verifier(transport: ScriptedTransport(.document(document)))

        #expect(try await verifier.discoverPublicKey(for: try NostrNIP05Identifier(identifier: bob)) == bobKey)
        #expect(try await verifier.discoverPublicKey(for: try NostrNIP05Identifier(identifier: "carol@example.com")) == nil)

        let found = try #require(try await NostrNIP05Discovery(verifier: verifier).discover(identifier: try NostrNIP05Identifier(identifier: bob)))
        #expect(found.publicKey == bobKey)
        #expect(found.relayURLs == ["wss://relay.example.com"])
        #expect(try await NostrNIP05Discovery(verifier: verifier).discover(identifier: try NostrNIP05Identifier(identifier: "carol@example.com")) == nil)
    }

    @Test("A domain that cannot be asked is an error, not a 'no'")
    func transportFailure() async throws {
        let verifier = NostrNIP05Verifier(transport: ScriptedTransport(.failure))
        let identifier = try NostrNIP05Identifier(identifier: bob)

        await #expect(throws: NostrError.self) {
            try await verifier.verify(identifier: identifier, publicKey: bobKey)
        }
        await #expect(throws: NostrError.self) {
            try await verifier.discoverPublicKey(for: identifier)
        }
    }

    @Test("An answer that is no NIP-05 document is an error, not a 'no'")
    func notADocument() async throws {
        let verifier = NostrNIP05Verifier(transport: ScriptedTransport(.document("<html>Not found</html>")))

        await #expect(throws: NostrError.self) {
            try await verifier.verify(identifier: try NostrNIP05Identifier(identifier: bob), publicKey: bobKey)
        }
    }

    @Test("The facade checks through the verifier it is given")
    func facade() async throws {
        let verifier = NostrNIP05Verifier(transport: ScriptedTransport(.document(#"{"names":{"bob":"\#(bobKey)"}}"#)))

        #expect(try await CoreNostr.verifyNIP05(identifier: bob, publicKey: bobKey, verifier: verifier))
        #expect(try await !CoreNostr.verifyNIP05(identifier: bob, publicKey: aliceKey, verifier: verifier))
        await #expect(throws: NostrError.self) {
            try await CoreNostr.verifyNIP05(identifier: bob, publicKey: "not a key", verifier: verifier)
        }
        await #expect(throws: NostrError.self) {
            try await CoreNostr.verifyNIP05(identifier: "not an identifier", publicKey: bobKey, verifier: verifier)
        }

        let found = try await CoreNostr.discoverNIP05(identifier: bob, discovery: NostrNIP05Discovery(verifier: verifier))
        #expect(found?.publicKey == bobKey)
    }
}

// MARK: - The URLSession transport

/// Answers the requests of a session in this process, by the host that is asked.
private final class WellKnownStub: URLProtocol, @unchecked Sendable {
    static let listedDocument = #"{"names":{"bob":"\#(bobKey)"}}"#
    /// What a host that a redirect points to would answer: a document that lists the name.
    static let elsewhereDocument = #"{"names":{"bob":"\#(aliceKey)"}}"#

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WellKnownStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        switch host {
        case "listed.example.com":
            answer(url, status: 200, chunks: [Data(Self.listedDocument.utf8)])

        case "strict.example.com":
            // Answers only a request made the way the transport promises to make it.
            let isAsPromised = url.absoluteString == "https://strict.example.com/.well-known/nostr.json?name=bob"
                && request.httpMethod == "GET"
                && request.value(forHTTPHeaderField: "Accept") == "application/json"
                && request.value(forHTTPHeaderField: "Cookie") == nil
                && !request.httpShouldHandleCookies
                && request.cachePolicy == .reloadIgnoringLocalCacheData
            answer(url, status: isAsPromised ? 200 : 400, chunks: [Data(Self.listedDocument.utf8)])

        case "redirect.example.com", "permanent.example.com":
            guard let target = URL(string: "https://elsewhere.example.com/.well-known/nostr.json?name=bob"),
                  let response = HTTPURLResponse(
                    url: url,
                    statusCode: host == "redirect.example.com" ? 302 : 301,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": target.absoluteString]
                  ) else { return }
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            // What a server sends along with a redirect, for a client that does not follow it.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)

        case "elsewhere.example.com":
            answer(url, status: 200, chunks: [Data(Self.elsewhereDocument.utf8)])

        case "missing.example.com":
            answer(url, status: 404, chunks: [Data("Not found".utf8)])

        case "broken.example.com":
            answer(url, status: 500, chunks: [])

        case "declared-large.example.com":
            // Announces more than will ever be read, and sends little.
            answer(url, status: 200, headers: ["Content-Length": "10000000"], chunks: [Data("{".utf8)])

        case "large.example.com":
            // Announces nothing and keeps sending.
            answer(url, status: 200, chunks: Array(repeating: Data(repeating: UInt8(ascii: " "), count: 1_024), count: 64))

        case "exact.example.com":
            // Exactly as much as the test's limit of 1,024 bytes allows.
            let document = Data(Self.listedDocument.utf8)
            answer(url, status: 200, chunks: [document, Data(repeating: UInt8(ascii: " "), count: 1_024 - document.count)])

        case "silent.example.com":
            // Never answers.
            break

        case "unreachable.example.com":
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))

        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    private func answer(_ url: URL, status: Int, headers: [String: String] = [:], chunks: [Data]) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks {
            client?.urlProtocol(self, didLoad: chunk)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("NIP-05: the URLSession transport")
struct NIP05URLSessionTransportTests {
    private func transport(timeout: TimeInterval = 10, maximumBodySize: Int = URLSessionNIP05Transport.defaultMaximumBodySize) -> URLSessionNIP05Transport {
        URLSessionNIP05Transport(session: WellKnownStub.session, timeout: timeout, maximumBodySize: maximumBodySize)
    }

    /// The reason of the network error an expression throws.
    private func networkFailure(_ work: () async throws -> Data) async -> String? {
        do {
            _ = try await work()
            return nil
        } catch NostrError.networkError(_, let reason) {
            return reason
        } catch {
            return "another error: \(type(of: error))"
        }
    }

    @Test("The document of a domain that answers is returned")
    func answered() async throws {
        let body = try await transport().wellKnown(domain: "listed.example.com", name: "bob")

        #expect(String(decoding: body, as: UTF8.self) == WellKnownStub.listedDocument)
    }

    @Test("The request goes to the well-known address, without cookies and past the cache")
    func request() async throws {
        let body = try await transport().wellKnown(domain: "strict.example.com", name: "bob")
        #expect(String(decoding: body, as: UTF8.self) == WellKnownStub.listedDocument)

        // Whatever case the parts are given in, the address asked is the identifier's.
        let again = try await transport().wellKnown(domain: "STRICT.example.com", name: "Bob")
        #expect(again == body)
    }

    @Test("A verifier on the transport verifies")
    func endToEnd() async throws {
        let verifier = NostrNIP05Verifier(transport: transport())

        #expect(try await verifier.verify(identifier: try NostrNIP05Identifier(identifier: "bob@listed.example.com"), publicKey: bobKey))
        #expect(try await !verifier.verify(identifier: try NostrNIP05Identifier(identifier: "bob@listed.example.com"), publicKey: aliceKey))
    }

    @Test("A redirect is not followed: the other host never gets to answer", arguments: ["redirect.example.com", "permanent.example.com"])
    func redirect(domain: String) async throws {
        let reason = await networkFailure { try await transport().wellKnown(domain: domain, name: "bob") }
        #expect(reason == "Redirects not allowed for well-known endpoints per NIP-05")

        // And so the name is not verified for the key the other host lists.
        let verifier = NostrNIP05Verifier(transport: transport())
        await #expect(throws: NostrError.self) {
            try await verifier.verify(identifier: try NostrNIP05Identifier(identifier: "bob@\(domain)"), publicKey: aliceKey)
        }
    }

    @Test("Another status than 200 is an error", arguments: [("missing.example.com", 404), ("broken.example.com", 500)])
    func status(domain: String, code: Int) async {
        let reason = await networkFailure { try await transport().wellKnown(domain: domain, name: "bob") }
        #expect(reason == "HTTP error \(code) from well-known endpoint")
    }

    @Test("A document announced as larger than the limit is not read")
    func declaredTooLarge() async {
        let reason = await networkFailure { try await transport().wellKnown(domain: "declared-large.example.com", name: "bob") }
        #expect(reason == "The well-known document is larger than 262144 bytes")
    }

    @Test("A document that grows past the limit is given up")
    func tooLarge() async {
        let reason = await networkFailure { try await transport(maximumBodySize: 1_024).wellKnown(domain: "large.example.com", name: "bob") }
        #expect(reason == "The well-known document is larger than 1024 bytes")
    }

    @Test("A document of exactly the limit is read")
    func exactlyTheLimit() async throws {
        let body = try await transport(maximumBodySize: 1_024).wellKnown(domain: "exact.example.com", name: "bob")
        #expect(body.count == 1_024)

        let reason = await networkFailure { try await transport(maximumBodySize: 1_023).wellKnown(domain: "exact.example.com", name: "bob") }
        #expect(reason == "The well-known document is larger than 1023 bytes")
    }

    @Test("A domain that never answers is given up after the timeout")
    func deadline() async {
        let clock = ContinuousClock()
        let started = clock.now

        await #expect {
            try await transport(timeout: 1).wellKnown(domain: "silent.example.com", name: "bob")
        } throws: { error in
            guard case NostrError.timeout = error else { return false }
            return true
        }
        #expect(clock.now - started < .seconds(5))
    }

    @Test("A domain that cannot be reached is an error")
    func unreachable() async {
        await #expect(throws: (any Error).self) {
            try await transport().wellKnown(domain: "unreachable.example.com", name: "bob")
        }
    }

    @Test("Text that is no host name or no name never becomes a request", arguments: [
        ("example.com/.well-known/nostr.json?name=alice#", "bob"),
        ("listed.example.com:8443", "bob"),
        ("evil.example@listed.example.com", "bob"),
        ("listed.example.com", "bob&name=alice"),
        ("listed.example.com", "bob/../alice"),
        ("listed.example.com", "")
    ])
    func refusedBeforeAsking(domain: String, name: String) async {
        await #expect(throws: NostrError.self) {
            try await transport().wellKnown(domain: domain, name: name)
        }
    }

    @Test("A timeout that is no number, or out of range, is replaced by a usable one", arguments: [
        TimeInterval.nan, .infinity, -.infinity, -5, 0
    ])
    func unusableTimeouts(timeout: TimeInterval) async throws {
        let body = try await transport(timeout: timeout).wellKnown(domain: "listed.example.com", name: "bob")
        #expect(!body.isEmpty)
    }
}
