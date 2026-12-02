import Testing
@testable import CoreNostr
import Foundation

@Suite("NIP-46: Remote Signing URIs and messages")
struct NIP46Tests {

    private let clientPubkey = "83f3b2ae6aa368e8275397b9c26cf550101d63ebaab900d19dd4a4429f5ad8f5"
    private let signerPubkey = "fa984bd7dbb282f07e16e7ae87b26a2a7b9b90b7246a44771f0cf5ae58018f52"

    // MARK: - nostrconnect://

    @Test("Parses the spec's nostrconnect example, including its form-encoded name")
    func parseSpecExample() throws {
        let uri = "nostrconnect://\(clientPubkey)?relay=wss%3A%2F%2Frelay1.example.com&perms=nip44_encrypt%2Cnip44_decrypt%2Csign_event%3A13%2Csign_event%3A14%2Csign_event%3A1059&name=My+Client&secret=0s8j2djs&relay=wss%3A%2F%2Frelay2.example2.com"

        let parsed = try #require(NIP46.NostrConnectURI(from: uri))

        #expect(parsed.clientPubkey == clientPubkey)
        #expect(parsed.relays == ["wss://relay1.example.com", "wss://relay2.example2.com"])
        #expect(parsed.secret == "0s8j2djs")
        #expect(parsed.name == "My Client")
        #expect(NIP46.parsePermissions(try #require(parsed.permissions)) == [
            NIP46.Permission(method: .nip44Encrypt),
            NIP46.Permission(method: .nip44Decrypt),
            NIP46.Permission(method: .signEvent, kind: 13),
            NIP46.Permission(method: .signEvent, kind: 14),
            NIP46.Permission(method: .signEvent, kind: 1059)
        ])
    }

    @Test("Percent-encoded spaces and escaped pluses in the name are preserved")
    func nameDecoding() throws {
        let uri = "nostrconnect://\(clientPubkey)?relay=wss://relay.example.com&secret=abc&name=My%20Client%2B"

        let parsed = try #require(NIP46.NostrConnectURI(from: uri))

        #expect(parsed.name == "My Client+")
    }

    @Test("nostrconnect URIs round-trip through toString, pluses included")
    func nostrConnectRoundTrip() throws {
        let original = NIP46.NostrConnectURI(
            clientPubkey: clientPubkey,
            relays: ["wss://relay.example.com", "wss://relay2.example.com"],
            secret: "s3cr3t",
            permissions: "sign_event:1,nip44_encrypt",
            name: "Space + Plus",
            url: "https://example.com/app?x=1&y=2",
            image: "https://example.com/icon.png"
        )

        let string = original.toString()
        #expect(string.hasPrefix("nostrconnect://\(clientPubkey)?"))
        #expect(!string.contains("Space + Plus"))

        let parsed = try #require(NIP46.NostrConnectURI(from: string))
        #expect(parsed == original)
    }

    @Test("nostrconnect URIs without a relay or secret are rejected")
    func nostrConnectValidation() {
        #expect(NIP46.NostrConnectURI(from: "nostrconnect://\(clientPubkey)?secret=abc") == nil)
        #expect(NIP46.NostrConnectURI(from: "nostrconnect://\(clientPubkey)?relay=wss://relay.example.com") == nil)
        #expect(NIP46.NostrConnectURI(from: "nostrconnect://\(clientPubkey)?relay=wss://relay.example.com&secret=") == nil)
        #expect(NIP46.NostrConnectURI(from: "bunker://\(clientPubkey)?relay=wss://relay.example.com&secret=abc") == nil)
        #expect(NIP46.NostrConnectURI(from: "nostrconnect://tooshort?relay=wss://relay.example.com&secret=abc") == nil)
    }

    // MARK: - bunker://

    @Test("Parses bunker URIs with both bunker:// and bunker: prefixes")
    func bunkerURIParsing() throws {
        let full = try #require(NIP46.BunkerURI(from: "bunker://\(signerPubkey)?relay=wss://relay.example.com&relay=wss://relay2.example.com&secret=xyz"))
        #expect(full.signerPubkey == signerPubkey)
        #expect(full.relays == ["wss://relay.example.com", "wss://relay2.example.com"])
        #expect(full.secret == "xyz")

        let short = try #require(NIP46.BunkerURI(from: "bunker:\(signerPubkey)?relay=wss://relay.example.com"))
        #expect(short.relays == ["wss://relay.example.com"])
        #expect(short.secret == nil)

        #expect(NIP46.BunkerURI(from: "bunker://\(signerPubkey)") == nil)
    }

    @Test("Connection URIs are refused unless the host is a public key", arguments: [
        String(repeating: "z", count: 64),
        String(repeating: "g", count: 63) + "0",
        String(repeating: "a", count: 63),
        String(repeating: "a", count: 65)
    ])
    func connectionURIHostValidation(host: String) {
        #expect(NIP46.BunkerURI(from: "bunker://\(host)?relay=wss://relay.example.com&secret=abc") == nil)
        #expect(NIP46.NostrConnectURI(from: "nostrconnect://\(host)?relay=wss://relay.example.com&secret=abc") == nil)
    }

    @Test("Connection URIs read an uppercase key as the lowercase key events carry")
    func connectionURIHostCase() throws {
        let bunker = try #require(
            NIP46.BunkerURI(from: "bunker://\(signerPubkey.uppercased())?relay=wss://relay.example.com")
        )
        #expect(bunker.signerPubkey == signerPubkey)

        let nostrConnect = try #require(
            NIP46.NostrConnectURI(from: "nostrconnect://\(clientPubkey.uppercased())?relay=wss://relay.example.com&secret=abc")
        )
        #expect(nostrConnect.clientPubkey == clientPubkey)
    }

    // MARK: - Permissions

    @Test("Permission strings parse and format symmetrically")
    func permissionParsing() throws {
        let scoped = try #require(NIP46.Permission(from: "sign_event:7"))
        #expect(scoped.method == .signEvent)
        #expect(scoped.kind == 7)
        #expect(scoped.toString() == "sign_event:7")

        let plain = try #require(NIP46.Permission(from: "nip44_decrypt"))
        #expect(plain.kind == nil)
        #expect(plain.toString() == "nip44_decrypt")

        #expect(NIP46.Permission(from: "teleport") == nil)
        #expect(NIP46.formatPermissions(NIP46.parsePermissions(" sign_event:1, ping ,bogus")) == "sign_event:1,ping")
    }

    @Test("A permission with a parameter that cannot be read is refused, not widened", arguments: [
        "sign_event:",
        "sign_event:abc",
        "sign_event:1x",
        "sign_event: 1",
        "sign_event:1.0",
        "sign_event:+1",
        "sign_event:-1",
        "sign_event:1:2",
        "sign_event:65536",
        "sign_event:99999999999999999999999999",
        "sign_event:\u{0661}",
        "nip44_encrypt:1",
        "ping:"
    ])
    func malformedPermissionParameter(permission: String) {
        #expect(NIP46.Permission(from: permission) == nil)
        #expect(NIP46.parsePermissions(permission).isEmpty)
    }

    @Test("Kind parameters cover the whole kind range")
    func permissionKindRange() {
        #expect(NIP46.Permission(from: "sign_event:0") == NIP46.Permission(method: .signEvent, kind: 0))
        #expect(NIP46.Permission(from: "sign_event:65535") == NIP46.Permission(method: .signEvent, kind: 65535))
        #expect(NIP46.Permission(from: "sign_event:007") == NIP46.Permission(method: .signEvent, kind: 7))
    }

    @Test("One unreadable permission does not take the readable ones with it")
    func malformedPermissionInAList() {
        let parsed = NIP46.parsePermissions("nip44_encrypt,sign_event:1x,sign_event:1,sign_event:")
        #expect(parsed == [
            NIP46.Permission(method: .nip44Encrypt),
            NIP46.Permission(method: .signEvent, kind: 1)
        ])
    }

    // MARK: - Requests and responses

    @Test("Requests round-trip through an encrypted, signed event")
    func requestRoundTrip() throws {
        let client = try KeyPair.generate()
        let signer = try KeyPair.generate()

        let request = NIP46.connectRequest(
            signerPubkey: signer.publicKey,
            secret: "abc",
            permissions: [NIP46.Permission(method: .signEvent, kind: 1)]
        )
        #expect(request.method == "connect")
        #expect(request.params == [signer.publicKey, "abc", "sign_event:1"])

        let event = try NIP46.createRequestEvent(request: request, signerPubkey: signer.publicKey, clientKeyPair: client)
        #expect(event.kind == EventKind.remoteSigningRequest.rawValue)
        #expect(event.tags == [["p", signer.publicKey]])
        #expect(try KeyPair.verifyEvent(event))

        let plaintext = try signer.decryptNIP44(payload: event.content, from: client.publicKey)
        let decoded = try JSONDecoder().decode(NIP46.Request.self, from: Data(plaintext.utf8))
        #expect(decoded.id == request.id)
        #expect(decoded.method == request.method)
        #expect(decoded.params == request.params)
    }

    @Test("Auth challenges are recognised by their result marker")
    func authChallengeResponse() {
        let challenge = NIP46.Response.authChallenge(id: "req-1", url: "https://signer.example.com/auth")
        #expect(challenge.isAuthChallenge)
        #expect(challenge.authURL == URL(string: "https://signer.example.com/auth"))

        #expect(!NIP46.Response.success(id: "req-2", result: "ack").isAuthChallenge)
        #expect(!NIP46.Response.failure(id: "req-3", error: "unauthorized").isAuthChallenge)
    }

    @Test("A request without params decodes as a request with none")
    func requestWithoutParams() throws {
        let request = try JSONDecoder().decode(NIP46.Request.self, from: Data(#"{"id":"1","method":"ping"}"#.utf8))
        #expect(request.id == "1")
        #expect(request.method == "ping")
        #expect(request.params.isEmpty)

        // The id and the method are still required: there is nothing to
        // answer, or nothing to do, without them.
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(NIP46.Request.self, from: Data(#"{"method":"ping","params":[]}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(NIP46.Request.self, from: Data(#"{"id":"1","params":[]}"#.utf8))
        }
    }

    @Test("Responses decode with a result, an error, or both")
    func responseDecoding() throws {
        let decoder = JSONDecoder()

        let success = try decoder.decode(NIP46.Response.self, from: Data(#"{"id":"1","result":"pong"}"#.utf8))
        #expect(success.result == "pong")
        #expect(success.error == nil)

        let failure = try decoder.decode(NIP46.Response.self, from: Data(#"{"id":"1","result":null,"error":"nope"}"#.utf8))
        #expect(failure.result == nil)
        #expect(failure.error == "nope")

        let challenge = try decoder.decode(
            NIP46.Response.self,
            from: Data(#"{"id":"1","result":"auth_url","error":"https://signer.example.com/auth"}"#.utf8)
        )
        #expect(challenge.isAuthChallenge)

        // An empty result is still a result.
        let empty = try decoder.decode(NIP46.Response.self, from: Data(#"{"id":"1","result":""}"#.utf8))
        #expect(empty.result == "")
    }

    @Test("A response whose result is present and null still decodes")
    func responseWithNullResult() throws {
        // How some signers say "nothing to change" to `switch_relays`.
        let response = try JSONDecoder().decode(NIP46.Response.self, from: Data(#"{"id":"1","result":null}"#.utf8))
        #expect(response.id == "1")
        #expect(response.result == nil)
        #expect(response.error == nil)
    }

    // MARK: - connect parameters

    @Test("connect parameters keep their positions when earlier ones are left out")
    func connectParameterPositions() throws {
        let metadata = NIP46.ClientMetadata(name: "My Client", url: "https://client.example.com")
        let metadataJSON = #"{"name":"My Client","url":"https://client.example.com"}"#

        #expect(NIP46.connectRequest(signerPubkey: signerPubkey).params == [signerPubkey])
        #expect(NIP46.connectRequest(signerPubkey: signerPubkey, secret: "abc").params == [signerPubkey, "abc"])
        #expect(
            NIP46.connectRequest(signerPubkey: signerPubkey, permissions: [NIP46.Permission(method: .ping)]).params
                == [signerPubkey, "", "ping"]
        )
        // Metadata is the fourth parameter, so the two before it are written
        // out even when there is nothing to put in them.
        #expect(
            NIP46.connectRequest(signerPubkey: signerPubkey, metadata: metadata).params
                == [signerPubkey, "", "", metadataJSON]
        )
        #expect(
            NIP46.connectRequest(
                signerPubkey: signerPubkey,
                secret: "abc",
                permissions: [NIP46.Permission(method: .signEvent, kind: 1)],
                metadata: metadata
            ).params == [signerPubkey, "abc", "sign_event:1", metadataJSON]
        )
    }

    @Test("Client metadata round-trips through the connect parameter")
    func clientMetadataRoundTrip() throws {
        let metadata = NIP46.ClientMetadata(
            name: "My Client",
            url: "https://client.example.com",
            image: "https://client.example.com/icon.png"
        )
        #expect(NIP46.ClientMetadata(connectParameter: try metadata.connectParameter()) == metadata)

        // Every field is optional.
        #expect(NIP46.ClientMetadata(connectParameter: "{}") == NIP46.ClientMetadata())
        #expect(NIP46.ClientMetadata(connectParameter: #"{"name":"Only a name"}"#)?.name == "Only a name")
    }

    @Test("Client metadata that is not an object is not metadata", arguments: [
        "",
        "My Client",
        #""My Client""#,
        "[]",
        "null",
        "42"
    ])
    func malformedClientMetadata(parameter: String) {
        #expect(NIP46.ClientMetadata(connectParameter: parameter) == nil)
    }

    @Test("Client metadata fields of the wrong type are left empty")
    func clientMetadataFieldTypes() throws {
        let metadata = try #require(
            NIP46.ClientMetadata(connectParameter: #"{"name":42,"url":["https://client.example.com"],"image":"icon.png"}"#)
        )
        #expect(metadata == NIP46.ClientMetadata(image: "icon.png"))
    }

    // MARK: - switch_relays and logout

    @Test("The session methods use the names the spec gives them")
    func sessionMethodNames() {
        #expect(NIP46.switchRelaysRequest().method == "switch_relays")
        #expect(NIP46.switchRelaysRequest().params.isEmpty)
        #expect(NIP46.logoutRequest().method == "logout")
        #expect(NIP46.logoutRequest().params.isEmpty)
        #expect(NIP46.Method(rawValue: "switch_relays") == .switchRelays)
        #expect(NIP46.Method(rawValue: "logout") == .logout)
    }

    @Test("A switch_relays result round-trips")
    func switchRelaysResultRoundTrip() throws {
        let relays = ["wss://relay.example.com", "wss://relay2.example.com/path"]
        let result = try NIP46.switchRelaysResult(relays)

        #expect(result == #"["wss://relay.example.com","wss://relay2.example.com/path"]"#)
        #expect(NIP46.relays(fromSwitchRelaysResult: result) == relays)
    }

    @Test("A switch_relays result that names no usable relays means no change", arguments: [
        "null",
        "[]",
        "ack",
        "",
        #"{"relays":["wss://relay.example.com"]}"#,
        #"["https://not-a-relay.example.com","not a url"]"#,
        #"[1,2,3]"#
    ])
    func switchRelaysResultWithoutRelays(result: String) {
        #expect(NIP46.relays(fromSwitchRelaysResult: result) == nil)
    }

    @Test("A switch_relays result keeps the relays that are usable")
    func switchRelaysResultFiltersRelays() {
        let result = #"["wss://relay.example.com","https://not-a-relay.example.com","ws://localhost:7777"]"#
        #expect(NIP46.relays(fromSwitchRelaysResult: result) == ["wss://relay.example.com", "ws://localhost:7777"])
        #expect(NIP46.relays(fromSwitchRelaysResult: nil) == nil)
    }

    @Test("A request does not decode as a response")
    func requestIsNotAResponse() throws {
        let request = NIP46.connectRequest(signerPubkey: signerPubkey, secret: "abc")
        let json = try JSONEncoder().encode(request)

        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(NIP46.Response.self, from: json)
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(NIP46.Response.self, from: Data(#"{"id":"1"}"#.utf8))
        }
    }

    @Test("A client's own request, handed back as a response, is refused")
    func reflectedRequestIsNotAResponse() throws {
        let client = try KeyPair.generate()
        let signer = try KeyPair.generate()
        let request = try NIP46.createRequestEvent(
            request: NIP46.connectRequest(signerPubkey: signer.publicKey, secret: "abc"),
            signerPubkey: signer.publicKey,
            clientKeyPair: client
        )

        // Both directions of a conversation share one NIP-44 key, so the
        // client can decrypt what it sent. That must not make it a response.
        #expect(throws: (any Error).self) {
            try NIP46.parseResponseEvent(
                event: request,
                clientSecret: client.privateKey,
                signerPubkey: signer.publicKey
            )
        }
    }

    @Test("Responses round-trip through their own encoding")
    func responseRoundTrip() throws {
        for response in [
            NIP46.Response.success(id: "1", result: "ack"),
            NIP46.Response.failure(id: "2", error: "unauthorized"),
            NIP46.Response.authChallenge(id: "3", url: "https://signer.example.com/auth")
        ] {
            let decoded = try JSONDecoder().decode(NIP46.Response.self, from: JSONEncoder().encode(response))
            #expect(decoded.id == response.id)
            #expect(decoded.result == response.result)
            #expect(decoded.error == response.error)
        }
    }
}
