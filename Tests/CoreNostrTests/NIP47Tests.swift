import Testing
import Foundation
@testable import CoreNostr

@Suite("NIP-47: Nostr Wallet Connect")
struct NIP47Tests {
    
    @Test("Parses valid NWC URI with relay deduplication and normalization")
    func testValidURIParsing() throws {
        let uriString = "nostr+walletconnect://\(String(repeating: "a", count: 64))?relay=wss://relay1.com&relay=wss://relay1.com&relay=ws://relay2.com&secret=\(String(repeating: "b", count: 64))"
        
        guard let uri = NWCConnectionURI(from: uriString) else {
            Issue.record("Failed to parse valid NWC URI")
            return
        }
        
        #expect(uri.walletPubkey == String(repeating: "a", count: 64))
        #expect(uri.secret == String(repeating: "b", count: 64))
        #expect(uri.relays.count == 2)
        #expect(uri.relays.contains("wss://relay1.com"))
        #expect(uri.relays.contains("ws://relay2.com"))
        
        // Round-trip back to URI
        let regenerated = uri.toURI()
        #expect(regenerated.contains("relay=wss://relay1.com"))
        #expect(regenerated.contains("relay=ws://relay2.com"))
    }
    
    @Test("Rejects malformed NWC URIs")
    func testInvalidURIParsing() throws {
        let missingSecret = "nostr+walletconnect://\(String(repeating: "a", count: 64))?relay=wss://relay.com"
        #expect(NWCConnectionURI(from: missingSecret) == nil)

        let badSecretLength = "nostr+walletconnect://\(String(repeating: "a", count: 64))?relay=wss://relay.com&secret=1234"
        #expect(NWCConnectionURI(from: badSecretLength) == nil)

        let badPubkey = "nostr+walletconnect://nothex?relay=wss://relay.com&secret=\(String(repeating: "b", count: 64))"
        #expect(NWCConnectionURI(from: badPubkey) == nil)

        let invalidRelayScheme = "nostr+walletconnect://\(String(repeating: "a", count: 64))?relay=http://relay.com&secret=\(String(repeating: "b", count: 64))"
        #expect(NWCConnectionURI(from: invalidRelayScheme) == nil)
    }

    // MARK: - Enum Decoding Resilience

    @Test("NWCErrorCode decodes known values")
    func testErrorCodeKnownValues() throws {
        let json = Data(#""RATE_LIMITED""#.utf8)
        let decoded = try JSONDecoder().decode(NWCErrorCode.self, from: json)
        #expect(decoded == .rateLimited)
        #expect(decoded.rawValue == "RATE_LIMITED")
    }

    @Test("NWCErrorCode decodes unknown values into .unknown case")
    func testErrorCodeUnknownValue() throws {
        let json = Data(#""SOME_FUTURE_ERROR""#.utf8)
        let decoded = try JSONDecoder().decode(NWCErrorCode.self, from: json)
        #expect(decoded == .unknown("SOME_FUTURE_ERROR"))
        #expect(decoded.rawValue == "SOME_FUTURE_ERROR")
    }

    @Test("NWCErrorCode round-trips through encode/decode")
    func testErrorCodeRoundTrip() throws {
        let codes: [NWCErrorCode] = [.rateLimited, .unauthorized, .other, .unknown("CUSTOM")]
        for code in codes {
            let data = try JSONEncoder().encode(code)
            let decoded = try JSONDecoder().decode(NWCErrorCode.self, from: data)
            #expect(decoded == code)
        }
    }

    @Test("NWCTransactionType decodes unknown values into .unknown case")
    func testTransactionTypeUnknownValue() throws {
        let json = Data(#""refund""#.utf8)
        let decoded = try JSONDecoder().decode(NWCTransactionType.self, from: json)
        #expect(decoded == .unknown("refund"))
        #expect(decoded.rawValue == "refund")
    }

    @Test("NWCTransactionType round-trips through encode/decode")
    func testTransactionTypeRoundTrip() throws {
        let types: [NWCTransactionType] = [.incoming, .outgoing, .unknown("custom")]
        for type in types {
            let data = try JSONEncoder().encode(type)
            let decoded = try JSONDecoder().decode(NWCTransactionType.self, from: data)
            #expect(decoded == type)
        }
    }

    @Test("NWCTransactionState decodes unknown values into .unknown case")
    func testTransactionStateUnknownValue() throws {
        let json = Data(#""processing""#.utf8)
        let decoded = try JSONDecoder().decode(NWCTransactionState.self, from: json)
        #expect(decoded == .unknown("processing"))
        #expect(decoded.rawValue == "processing")
    }

    @Test("NWCTransactionState round-trips through encode/decode")
    func testTransactionStateRoundTrip() throws {
        let states: [NWCTransactionState] = [.pending, .settled, .expired, .failed, .unknown("custom")]
        for state in states {
            let data = try JSONEncoder().encode(state)
            let decoded = try JSONDecoder().decode(NWCTransactionState.self, from: data)
            #expect(decoded == state)
        }
    }

    // MARK: - NWCTransaction Decoding Resilience

    @Test("NWCTransaction decodes with all fields present")
    func testTransactionFullDecode() throws {
        let json = Data("""
        {
            "type": "incoming",
            "state": "settled",
            "invoice": "lnbc50n1...",
            "description": "test payment",
            "description_hash": "abc123",
            "preimage": "deadbeef",
            "payment_hash": "hash123",
            "amount": 50000,
            "fees_paid": 100,
            "created_at": 1693876973,
            "expires_at": 1693880573,
            "settled_at": 1693877000,
            "metadata": {"key": "value"}
        }
        """.utf8)

        let tx = try JSONDecoder().decode(NWCTransaction.self, from: json)
        #expect(tx.type == .incoming)
        #expect(tx.state == .settled)
        #expect(tx.paymentHash == "hash123")
        #expect(tx.amount == 50000)
        #expect(tx.feesPaid == 100)
        #expect(tx.invoice == "lnbc50n1...")
    }

    @Test("NWCTransaction decodes with missing optional fields")
    func testTransactionMinimalDecode() throws {
        let json = Data("""
        {
            "type": "outgoing",
            "amount": 1000,
            "created_at": 1693876973
        }
        """.utf8)

        let tx = try JSONDecoder().decode(NWCTransaction.self, from: json)
        #expect(tx.type == .outgoing)
        #expect(tx.state == nil)
        #expect(tx.paymentHash == nil)
        #expect(tx.amount == 1000)
        #expect(tx.invoice == nil)
        #expect(tx.feesPaid == nil)
        #expect(tx.metadata == nil)
    }

    @Test("NWCTransaction decodes with unknown type and state values")
    func testTransactionUnknownEnumValues() throws {
        let json = Data("""
        {
            "type": "refund",
            "state": "processing",
            "payment_hash": "hash456",
            "amount": 2000,
            "created_at": 1693876973
        }
        """.utf8)

        let tx = try JSONDecoder().decode(NWCTransaction.self, from: json)
        #expect(tx.type == .unknown("refund"))
        #expect(tx.state == .unknown("processing"))
    }

    // MARK: - NWCResponse Decoding Resilience

    @Test("NWCResponse decodes with unknown error code")
    func testResponseUnknownErrorCode() throws {
        let json = Data("""
        {
            "result_type": "pay_invoice",
            "error": {
                "code": "BUDGET_EXCEEDED",
                "message": "Monthly budget reached"
            },
            "result": null
        }
        """.utf8)

        let response = try JSONDecoder().decode(NWCResponse.self, from: json)
        #expect(response.error?.code == .unknown("BUDGET_EXCEEDED"))
        #expect(response.error?.message == "Monthly budget reached")
        #expect(response.result == nil)
    }

    @Test("An error object missing a field still decodes as an error", arguments: [
        (#"{"code":"INSUFFICIENT_BALANCE"}"#, NWCErrorCode.insufficientBalance, ""),
        (#"{"message":"wallet is locked"}"#, NWCErrorCode.other, "wallet is locked"),
        (#"{}"#, NWCErrorCode.other, "")
    ])
    func testErrorDecodingWithMissingFields(errorJSON: String, code: NWCErrorCode, message: String) throws {
        let json = Data(#"{"result_type":"pay_invoice","error":\#(errorJSON),"result":null}"#.utf8)

        let response = try JSONDecoder().decode(NWCResponse.self, from: json)
        let error = try #require(response.error)
        #expect(error.code == code)
        #expect(error.message == message)
    }

    @Test("A response that does not name its method still decodes", arguments: [
        #"{"error":{"code":"UNAUTHORIZED","message":"no"}}"#,
        #"{"error":{"code":"UNAUTHORIZED","message":"no"},"result":null}"#,
        #"{"result_type":null,"error":{"code":"UNAUTHORIZED","message":"no"}}"#
    ])
    func testResponseWithoutResultType(json: String) throws {
        let response = try JSONDecoder().decode(NWCResponse.self, from: Data(json.utf8))
        #expect(response.resultType.isEmpty)
        #expect(response.error?.code == .unauthorized)
        #expect(response.result == nil)
    }

    @Test("A response is read with its label, its result, or neither")
    func testResponseShapes() throws {
        let answered = try JSONDecoder().decode(
            NWCResponse.self,
            from: Data(#"{"result_type":"get_balance","error":null,"result":{"balance":21000}}"#.utf8)
        )
        #expect(answered.resultType == "get_balance")
        #expect(answered.error == nil)
        #expect(answered.result?["balance"]?.value as? Int == 21_000)

        let unlabelled = try JSONDecoder().decode(NWCResponse.self, from: Data(#"{"result":{}}"#.utf8))
        #expect(unlabelled.resultType.isEmpty)
        #expect(unlabelled.result?.isEmpty == true)

        // Written out and read back, it is the same response.
        let again = try JSONDecoder().decode(NWCResponse.self, from: JSONEncoder().encode(answered))
        #expect(again.resultType == answered.resultType)
        #expect(again.result == answered.result)
    }

    @Test("An error describes itself without a dangling separator")
    func testErrorDescription() {
        #expect(NWCError(code: .paymentFailed, message: "no route").errorDescription == "PAYMENT_FAILED: no route")
        #expect(NWCError(code: .paymentFailed, message: "").errorDescription == "PAYMENT_FAILED")
    }

    // MARK: - URI Interop

    @Test("Parses slash-less NWC URI variant")
    func testSlashlessURIParsing() throws {
        let pubkey = String(repeating: "a", count: 64)
        let secret = String(repeating: "b", count: 64)
        let uriString = "nostr+walletconnect:\(pubkey)?relay=wss%3A%2F%2Frelay.damus.io&secret=\(secret)"

        guard let uri = NWCConnectionURI(from: uriString) else {
            Issue.record("Failed to parse slash-less NWC URI")
            return
        }

        #expect(uri.walletPubkey == pubkey)
        #expect(uri.secret == secret)
        #expect(uri.relays == ["wss://relay.damus.io"])
    }

    @Test("Parses a connection string pasted with whitespace around it", arguments: [
        "  nostr+walletconnect://%@?relay=wss://relay.example.com&secret=%@  ",
        "\nnostr+walletconnect://%@?relay=wss://relay.example.com&secret=%@\n",
        "\tnostr+walletconnect:%@?relay=wss://relay.example.com&secret=%@\r\n"
    ])
    func testURIParsingTrimsWhitespace(template: String) throws {
        let pubkey = String(repeating: "a", count: 64)
        let secret = String(repeating: "b", count: 64)
        let uriString = String(format: template, pubkey, secret)

        let uri = try #require(NWCConnectionURI(from: uriString))
        #expect(uri.walletPubkey == pubkey)
        #expect(uri.secret == secret)
        #expect(uri.relays == ["wss://relay.example.com"])
    }

    @Test("Reads the legacy scheme, and writes the current one", arguments: [
        "nostrwalletconnect://%@?relay=wss://relay.example.com&secret=%@",
        "nostrwalletconnect:%@?relay=wss://relay.example.com&secret=%@",
        "NostrWalletConnect://%@?relay=wss://relay.example.com&secret=%@"
    ])
    func testLegacySchemeParsing(template: String) throws {
        let pubkey = String(repeating: "a", count: 64)
        let secret = String(repeating: "b", count: 64)

        let uri = try #require(NWCConnectionURI(from: String(format: template, pubkey, secret)))
        #expect(uri.walletPubkey == pubkey)
        #expect(uri.secret == secret)
        #expect(uri.relays == ["wss://relay.example.com"])
        #expect(uri.toURI().hasPrefix("nostr+walletconnect://"))
    }

    @Test("Other schemes are not connection strings", arguments: [
        "bunker://%@?relay=wss://relay.example.com&secret=%@",
        "https://%@?relay=wss://relay.example.com&secret=%@",
        "walletconnect://%@?relay=wss://relay.example.com&secret=%@",
        "%@?relay=wss://relay.example.com&secret=%@"
    ])
    func testOtherSchemesRejected(template: String) {
        let uriString = String(format: template, String(repeating: "a", count: 64), String(repeating: "b", count: 64))
        #expect(NWCConnectionURI(from: uriString) == nil)
    }

    // MARK: - Request Encoding

    @Test("Request without params still encodes an empty params object")
    func testRequestAlwaysIncludesParams() throws {
        let clientKeyPair = try KeyPair.generate()
        let walletKeyPair = try KeyPair.generate()

        let event = try NostrEvent.nwcRequest(
            method: .getBalance,
            params: nil,
            walletPubkey: walletKeyPair.publicKey,
            clientSecret: clientKeyPair.privateKey,
            encryption: .nip44
        )

        let decrypted = try event.decryptNWCContent(
            with: walletKeyPair.privateKey,
            peerPubkey: clientKeyPair.publicKey
        )

        let json = try JSONSerialization.jsonObject(with: Data(decrypted.utf8)) as? [String: Any]
        #expect(json?["method"] as? String == "get_balance")
        #expect(json?["params"] as? [String: Any] != nil, "params key must be present as an object")
    }

    // MARK: - AnyCodable Numeric Support

    @Test("AnyCodable encodes and decodes UInt64 values (keysend TLV types)")
    func testAnyCodableUInt64() throws {
        // TLV record types are u64 and can exceed Int64.max
        let tlvType: UInt64 = 5_482_373_484
        let encoded = try JSONEncoder().encode(["type": AnyCodable(tlvType)])
        let jsonString = String(decoding: encoded, as: UTF8.self)
        #expect(jsonString.contains("5482373484"))

        let large: UInt64 = UInt64(Int64.max) + 1
        let encodedLarge = try JSONEncoder().encode(["type": AnyCodable(large)])
        let decoded = try JSONDecoder().decode([String: AnyCodable].self, from: encodedLarge)
        #expect(decoded["type"]?.value as? UInt64 == large)
    }

    @Test("AnyCodable encodes nested AnyCodable structures (multi_pay params shape)")
    func testAnyCodableNestedWrappers() throws {
        // multi_pay_invoice params: an AnyCodable wrapping [[String: AnyCodable]]
        let invoices: [[String: AnyCodable]] = [
            ["invoice": AnyCodable("lnbc1"), "id": AnyCodable("a")],
            ["invoice": AnyCodable("lnbc2"), "amount": AnyCodable(Int64(123))]
        ]
        let params: [String: AnyCodable] = ["invoices": AnyCodable(invoices)]

        let data = try JSONEncoder().encode(params)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let decodedInvoices = json?["invoices"] as? [[String: Any]]

        #expect(decodedInvoices?.count == 2)
        #expect(decodedInvoices?.first?["invoice"] as? String == "lnbc1")

        // Directly nested wrapper unwraps rather than throwing
        let nested = try JSONEncoder().encode(AnyCodable(AnyCodable("x")))
        #expect(String(decoding: nested, as: UTF8.self) == #""x""#)
    }

    @Test("AnyCodable gives back the value it was given, with the type it had")
    func testAnyCodableKeepsTypes() {
        #expect(AnyCodable(Int64(123)).value as? Int64 == 123)
        #expect(AnyCodable(42).value as? Int == 42)
        #expect(AnyCodable(UInt64.max).value as? UInt64 == .max)
        #expect(AnyCodable(1.5).value as? Double == 1.5)
        #expect(AnyCodable(true).value as? Bool == true)
        #expect(AnyCodable("text").value as? String == "text")
        #expect(AnyCodable(NSNull()).value is NSNull)

        // A whole number is not taken for a boolean, nor the other way round.
        #expect(AnyCodable(1).value as? Bool == nil)
        #expect(AnyCodable(true).value as? Int == nil)

        // Containers come back as plain values, wrappers inside them unwrapped.
        let array = AnyCodable([AnyCodable("a"), AnyCodable(Int64(2))]).value as? [Any]
        #expect(array?.first as? String == "a")
        #expect(array?.last as? Int64 == 2)
        let object = AnyCodable(["key": AnyCodable("value"), "plain": 7] as [String: Any]).value as? [String: Any]
        #expect(object?["key"] as? String == "value")
        #expect(object?["plain"] as? Int == 7)

        // A wrapper in a wrapper is one value.
        #expect(AnyCodable(AnyCodable("x")).value as? String == "x")
    }

    @Test("AnyCodable round-trips every JSON shape, nested")
    func testAnyCodableRoundTrip() throws {
        let json = #"{"a":[1,2.5,"three",true,null,{"deep":[false]}],"b":{"c":-7},"big":18446744073709551615}"#
        let decoded = try JSONDecoder().decode([String: AnyCodable].self, from: Data(json.utf8))

        let list = try #require(decoded["a"]?.value as? [Any])
        #expect(list.count == 6)
        #expect(list[0] as? Int == 1)
        #expect(list[1] as? Double == 2.5)
        #expect(list[2] as? String == "three")
        #expect(list[3] as? Bool == true)
        #expect(list[4] is NSNull)
        #expect(((list[5] as? [String: Any])?["deep"] as? [Any])?.first as? Bool == false)
        #expect((decoded["b"]?.value as? [String: Any])?["c"] as? Int == -7)
        #expect(decoded["big"]?.value as? UInt64 == .max)

        // Encoded again and read again, it is the same value.
        let again = try JSONDecoder().decode([String: AnyCodable].self, from: JSONEncoder().encode(decoded))
        #expect(again == decoded)
    }

    @Test("AnyCodable values compare and hash by what they hold")
    func testAnyCodableEquality() {
        #expect(AnyCodable("a") == AnyCodable("a"))
        #expect(AnyCodable("a") != AnyCodable("b"))
        #expect(AnyCodable(["k": 1]) == AnyCodable(["k": AnyCodable(1)]))
        #expect(Set([AnyCodable(1), AnyCodable(1), AnyCodable("1")]).count == 2)

        // A transaction is a value too, metadata and all.
        let transaction = NWCTransaction(type: .incoming, amount: 1_000, createdAt: 1_700_000_000, metadata: ["comment": AnyCodable("thanks")])
        #expect(transaction == transaction)
        #expect(transaction != NWCTransaction(type: .incoming, amount: 1_000, createdAt: 1_700_000_000, metadata: ["comment": AnyCodable("no thanks")]))
    }

    @Test("AnyCodable refuses to encode what JSON has no form for, and says what it was")
    func testAnyCodableUnsupportedValue() {
        struct NotJSON {}
        #expect(throws: EncodingError.self) {
            try JSONEncoder().encode(AnyCodable(NotJSON()))
        }
        #expect(throws: EncodingError.self) {
            try JSONEncoder().encode(["nested": AnyCodable([AnyCodable(Date())])])
        }
    }

    @Test("An AnyCodable can be handed to another task")
    func testAnyCodableIsSendable() async {
        let value = AnyCodable(["amount": Int64(21_000), "memo": "zap"] as [String: Any])
        let amount = await Task.detached { (value.value as? [String: Any])?["amount"] as? Int64 }.value
        #expect(amount == 21_000)
    }

    // MARK: - Budget

    @Test("What is left of a budget is never negative, whatever the wallet sent", arguments: [
        (used: Int64(2_000), total: Int64(10_000), remaining: Int64(8_000)),
        (used: 10_000, total: 10_000, remaining: 0),
        (used: 12_000, total: 10_000, remaining: 0),
        (used: -5, total: 10_000, remaining: 10_000),
        (used: 1, total: 0, remaining: 0),
        (used: 1, total: .min, remaining: 0),
        (used: .min, total: .max, remaining: .max),
        (used: .max, total: .max, remaining: 0)
    ])
    func testBudgetRemaining(used: Int64, total: Int64, remaining: Int64) {
        #expect(NWCBudget(used: used, total: total).remaining == remaining)
    }

    @Test("A renewal period reads back as it was written, known or not", arguments: ["daily", "weekly", "monthly", "yearly", "never", "fortnightly"])
    func testBudgetRenewalPeriod(rawValue: String) {
        #expect(NWCBudget.RenewalPeriod(rawValue: rawValue).rawValue == rawValue)
        #expect((NWCBudget.RenewalPeriod(rawValue: rawValue) == .unknown(rawValue)) == (rawValue == "fortnightly"))
    }

    @Test("get_budget is a method a wallet can announce")
    func testGetBudgetMethod() throws {
        let info = try #require(NWCInfo(content: "pay_invoice get_budget some_future_method", tags: []))
        #expect(info.methods == [.payInvoice, .getBudget])
        #expect(NWCMethod(rawValue: "get_budget") == .getBudget)
    }

    // MARK: - Info event

    @Test("An info event's extensions are read from its tag")
    func testInfoExtensions() throws {
        let info = try #require(NWCInfo(
            content: "pay_invoice get_balance",
            tags: [["encryption", "nip44_v2 nip04"], ["notifications", "payment_received"], ["extensions", "02 03 04"]]
        ))

        #expect(info.extensions == ["02", "03", "04"])
        #expect(info.methods == [.payInvoice, .getBalance])
        #expect(info.encryptionSchemes == [.nip44, .nip04])
        #expect(info.notifications == [.paymentReceived])

        // And written back the same way.
        #expect(info.toTags().contains(["extensions", "02 03 04"]))
        let reparsed = try #require(NWCInfo(content: info.toContent(), tags: info.toTags()))
        #expect(reparsed.extensions == info.extensions)

        let none = try #require(NWCInfo(content: "pay_invoice", tags: []))
        #expect(none.extensions.isEmpty)
        #expect(!none.toTags().contains { $0.first == "extensions" })
    }

    @Test("A wallet with no encryption tag speaks NIP-04; one that names only unknown schemes does not")
    func testEncryptionTagFallback() throws {
        // No tag at all: the wallet predates it.
        let legacy = try #require(NWCInfo(content: "pay_invoice", tags: []))
        #expect(legacy.encryptionSchemes == [.nip04])

        // A tag naming something this library does not know. Assuming NIP-04
        // here would send the wallet requests it has said it cannot read.
        let unknown = try #require(NWCInfo(content: "pay_invoice", tags: [["encryption", "nip99_v1"]]))
        #expect(unknown.encryptionSchemes.isEmpty)

        let mixed = try #require(NWCInfo(content: "pay_invoice", tags: [["encryption", "nip99_v1 nip44_v2"]]))
        #expect(mixed.encryptionSchemes == [.nip44])
    }

    @Test("Capabilities stored before extensions were recorded still decode")
    func testStoredInfoWithoutExtensions() throws {
        // What `JSONEncoder` wrote for an `NWCInfo` before the field existed.
        let stored = Data(#"{"methods":["pay_invoice","get_balance"],"notifications":["payment_received"],"encryptionSchemes":["nip44_v2"]}"#.utf8)

        let info = try JSONDecoder().decode(NWCInfo.self, from: stored)
        #expect(info.methods == [.payInvoice, .getBalance])
        #expect(info.notifications == [.paymentReceived])
        #expect(info.encryptionSchemes == [.nip44])
        #expect(info.extensions.isEmpty)

        let current = NWCInfo(methods: [.payInvoice], extensions: ["02", "05"])
        let roundTripped = try JSONDecoder().decode(NWCInfo.self, from: JSONEncoder().encode(current))
        #expect(roundTripped.extensions == ["02", "05"])
    }

    @Test("An info event is built with the extensions it is given")
    func testInfoEventExtensions() throws {
        let wallet = try KeyPair.generate()
        let event = try NostrEvent.nwcInfo(
            methods: [.payInvoice],
            extensions: ["05", "02"],
            pubkey: wallet.publicKey,
            privkey: wallet.privateKey
        )

        #expect(event.tags.contains(["extensions", "02 05"]))
        #expect(try KeyPair.verifyEvent(event))
    }
}
