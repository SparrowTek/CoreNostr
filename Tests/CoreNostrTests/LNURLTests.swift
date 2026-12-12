//
//  LNURLTests.swift
//  CoreNostrTests
//
//  LNURL-pay as far as a zap goes through it: LUD-01, LUD-06, LUD-12, LUD-16.
//

import Testing
import Foundation
@_spi(Testing) @testable import CoreNostr

@Suite("LNURL: encoding")
struct LNURLEncodingTests {
    /// The example of LUD-01.
    private let specLNURL = "LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2C35XVUKXEFCV5MKVV34X5EKZD3EV56NYD3HXQURZEPEXEJXXEPNXSCRVWFNV9NXZCN9XQ6XYEFHVGCXXCMYXYMNSERXFQ5FNS"
    private let specURL = "https://service.com/api?q=3fc3645b439ce8e7f2553a69e5267081d96dcd340693afabe04be7b0ccd178df"

    @Test("The specification's example decodes to its address")
    func decodeSpecExample() throws {
        #expect(try LNURL.decode(specLNURL).absoluteString == specURL)
        #expect(try LNURL.decode(specLNURL.lowercased()).absoluteString == specURL)
        #expect(try LNURL.decode("lightning:" + specLNURL).absoluteString == specURL)
        #expect(try LNURL.decode("  \(specLNURL)\n").absoluteString == specURL)
    }

    @Test("An address encodes to the specification's example")
    func encodeSpecExample() throws {
        let url = try #require(URL(string: specURL))
        #expect(try LNURL.encode(url) == specLNURL.lowercased())
    }

    @Test("The LNURL in NIP-57's example zap request is a pay address")
    func nip57Example() throws {
        let lnurl = "lnurl1dp68gurn8ghj7um5v93kketj9ehx2amn9uh8wetvdskkkmn0wahz7mrww4excup0dajx2mrv92x9xp"
        let url = try LNURL.decode(lnurl)

        #expect(url.scheme == "https")
        #expect(url.path().hasPrefix("/.well-known/lnurlp/"))
        #expect(try LNURL.encode(url) == lnurl)
    }

    @Test("What is not an LNURL is refused", arguments: [
        "",
        "lnurl1",
        "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6",
        "https://service.com/api?q=1",
        "alice@example.com",
        // The example with its last character changed: the checksum no longer holds.
        "LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2C35XVUKXEFCV5MKVV34X5EKZD3EV56NYD3HXQURZEPEXEJXXEPNXSCRVWFNV9NXZCN9XQ6XYEFHVGCXXCMYXYMNSERXFQ5FNQ"
    ])
    func refuseOtherStrings(text: String) {
        #expect(throws: LNURLError.invalidLNURL) {
            try LNURL.decode(text)
        }
    }

    @Test("Only https is contacted, and http on an onion host", arguments: [
        ("https://example.com/pay", true),
        ("http://exampleonionaddress.onion/pay", true),
        ("http://example.com/pay", false),
        ("ftp://example.com/pay", false),
        ("javascript:alert(1)", false),
        ("https:///pay", false)
    ])
    func acceptableAddresses(address: String, accepted: Bool) throws {
        let url = try #require(URL(string: address))
        let lnurl = try LNURL.encode(url)

        let decoded = try? LNURL.decode(lnurl)
        #expect((decoded != nil) == accepted)
    }
}

@Suite("LNURL: Lightning addresses")
struct LightningAddressTests {
    @Test("A Lightning address is a name and a domain")
    func parse() throws {
        let parsed = try #require(LightningAddress.parse("alice@example.com"))
        #expect(parsed.name == "alice")
        #expect(parsed.domain == "example.com")
    }

    @Test("Case and surrounding white space do not matter")
    func normalisation() throws {
        let parsed = try #require(LightningAddress.parse("  Alice@Example.COM\n"))
        #expect(parsed.name == "alice")
        #expect(parsed.domain == "example.com")
    }

    @Test("Names may use the characters LUD-16 allows", arguments: [
        "bob+tips@example.com",
        "a.b-c_d@sub.example.co",
        "_@example.com",
        "0@example.com",
        "alice@192.168.1.5",
        "alice@example.com:8080"
    ])
    func acceptedAddresses(address: String) {
        #expect(LightningAddress.parse(address) != nil)
    }

    @Test("What is not a Lightning address is refused", arguments: [
        "",
        "notanemail",
        "@example.com",
        "alice@",
        "alice@@example.com",
        "alice@example.com@evil.com",
        "al ice@example.com",
        "ali/ce@example.com",
        "ali?ce@example.com",
        "álice@example.com",
        "alice@example",
        "alice@exa mple.com",
        "alice@-bad.com",
        "alice@bad-.com",
        "alice@example..com",
        "alice@example.com/path",
        "alice@example.com?x=1",
        "alice@example.com#x",
        "alice@example.com:",
        "alice@example.com:0",
        "alice@example.com:99999",
        "alice@example.com:80:80",
        "alice@exämple.com"
    ])
    func refusedAddresses(address: String) {
        #expect(LightningAddress.parse(address) == nil)
        #expect(throws: LNURLError.invalidLightningAddress) {
            try LightningAddress.payRequestURL(for: address)
        }
    }

    @Test("The pay address of a Lightning address", arguments: [
        ("alice@example.com", "https://example.com/.well-known/lnurlp/alice"),
        ("Alice@Example.com", "https://example.com/.well-known/lnurlp/alice"),
        ("bob+tips@example.com", "https://example.com/.well-known/lnurlp/bob+tips"),
        ("alice@example.com:8080", "https://example.com:8080/.well-known/lnurlp/alice"),
        ("alice@exampleonionaddress.onion", "http://exampleonionaddress.onion/.well-known/lnurlp/alice")
    ])
    func payRequestURL(address: String, expected: String) throws {
        #expect(try LightningAddress.payRequestURL(for: address).absoluteString == expected)
    }

    @Test("A profile's pay address prefers its Lightning address over its LNURL")
    func profilePayAddress() throws {
        let lnurl = try LNURL.encode(try #require(URL(string: "https://service.com/pay/bob")))

        #expect(LightningAddress.payRequestURL(lud16: "alice@example.com", lud06: lnurl)?.absoluteString
                == "https://example.com/.well-known/lnurlp/alice")
        #expect(LightningAddress.payRequestURL(lud16: nil, lud06: lnurl)?.absoluteString
                == "https://service.com/pay/bob")
        #expect(LightningAddress.payRequestURL(lud16: "not an address", lud06: lnurl)?.absoluteString
                == "https://service.com/pay/bob")
        #expect(LightningAddress.payRequestURL(lud16: "", lud06: "") == nil)
        #expect(LightningAddress.payRequestURL(lud16: nil, lud06: nil) == nil)
    }
}

@Suite("LNURL: the pay service's answers")
struct LNURLPayTests {
    private let providerKey = "79f00d3f5a19ec806189fcab03c1be4ff81d18ee4f653c88fac41fe03570f432"

    private func info(_ json: String) throws -> LNURLPayInfo {
        try LNURLPayInfo.decode(from: Data(json.utf8))
    }

    // MARK: - The service's description

    @Test("A service that issues zap receipts")
    func zapService() throws {
        let info = try info("""
        {
          "status": "OK",
          "tag": "payRequest",
          "commentAllowed": 255,
          "callback": "https://service.com/lnurlp/alice/callback",
          "metadata": "[[\\"text/identifier\\",\\"alice@service.com\\"],[\\"text/plain\\",\\"Sats for alice\\"]]",
          "minSendable": 1000,
          "maxSendable": 10000000000,
          "payerData": {"name": {"mandatory": false}},
          "nostrPubkey": "\(providerKey)",
          "allowsNostr": true
        }
        """)

        #expect(info.callback.absoluteString == "https://service.com/lnurlp/alice/callback")
        #expect(info.minSendable == 1_000)
        #expect(info.maxSendable == 10_000_000_000)
        #expect(info.commentAllowed == 255)
        #expect(info.metadata.contains("Sats for alice"))
        #expect(info.allowsNostr)
        #expect(info.nostrPubkey == providerKey)
        #expect(info.supportsZaps)
    }

    @Test("A plain pay service issues no zap receipts")
    func plainService() throws {
        let info = try info("""
        {"tag":"payRequest","callback":"https://service.com/cb","metadata":"[]","minSendable":1000,"maxSendable":2000}
        """)

        #expect(!info.allowsNostr)
        #expect(info.nostrPubkey == nil)
        #expect(!info.supportsZaps)
        #expect(info.commentAllowed == 0)
    }

    @Test("A service that allows zaps without a usable key cannot be trusted with one", arguments: [
        #""allowsNostr":true"#,
        #""allowsNostr":true,"nostrPubkey":"""#,
        #""allowsNostr":true,"nostrPubkey":"npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6""#,
        #""allowsNostr":true,"nostrPubkey":"79f00d3f""#,
        #""allowsNostr":true,"nostrPubkey":42"#,
        #""allowsNostr":false,"nostrPubkey":"79f00d3f5a19ec806189fcab03c1be4ff81d18ee4f653c88fac41fe03570f432""#,
        #""allowsNostr":"yes","nostrPubkey":"79f00d3f5a19ec806189fcab03c1be4ff81d18ee4f653c88fac41fe03570f432""#
    ])
    func zapsNeedAKey(fields: String) throws {
        let info = try info("""
        {"callback":"https://service.com/cb","metadata":"[]","minSendable":1000,"maxSendable":2000,\(fields)}
        """)

        #expect(!info.supportsZaps)
    }

    @Test("The service's key is kept in lower case")
    func keyIsLowercased() throws {
        let info = try info("""
        {"callback":"https://service.com/cb","minSendable":1,"maxSendable":2,"allowsNostr":true,"nostrPubkey":"\(providerKey.uppercased())"}
        """)

        #expect(info.nostrPubkey == providerKey)
        #expect(info.supportsZaps)
    }

    @Test("Amounts written as fractions with nothing behind the point, or as text, are read", arguments: [
        #""minSendable":1000.0,"maxSendable":2000.0"#,
        #""minSendable":"1000","maxSendable":"2000""#,
        #""minSendable":1e3,"maxSendable":2e3"#
    ])
    func lenientAmounts(fields: String) throws {
        let info = try info(#"{"callback":"https://service.com/cb","metadata":"[]",\#(fields)}"#)

        #expect(info.minSendable == 1_000)
        #expect(info.maxSendable == 2_000)
    }

    @Test("The service's own error is passed on")
    func serviceError() {
        #expect(throws: LNURLError.service(reason: "Unknown user")) {
            try info(#"{"status":"ERROR","reason":"Unknown user"}"#)
        }
        #expect(throws: LNURLError.service(reason: "")) {
            try info(#"{"status":"error"}"#)
        }
    }

    @Test("An answer that is not a pay description is refused", arguments: [
        "",
        "not json",
        "[]",
        "{}",
        #"{"minSendable":1000,"maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","minSendable":1000}"#,
        #"{"callback":"http://service.com/cb","minSendable":1000,"maxSendable":2000}"#,
        #"{"callback":"","minSendable":1000,"maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","minSendable":0,"maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","minSendable":-5,"maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","minSendable":3000,"maxSendable":2000}"#,
        #"{"callback":"https://service.com/cb","minSendable":1000.5,"maxSendable":2000}"#,
        #"{"tag":"withdrawRequest","callback":"https://service.com/cb","minSendable":1000,"maxSendable":2000}"#
    ])
    func invalidDescriptions(json: String) {
        #expect(throws: LNURLError.invalidResponse) {
            try info(json)
        }
    }

    // MARK: - Asking for an invoice

    private func service(
        callback: String = "https://service.com/cb",
        commentAllowed: Int = 0,
        zaps: Bool = true
    ) throws -> LNURLPayInfo {
        LNURLPayInfo(
            callback: try #require(URL(string: callback)),
            minSendable: 1_000,
            maxSendable: 1_000_000,
            commentAllowed: commentAllowed,
            allowsNostr: zaps,
            nostrPubkey: zaps ? providerKey : nil
        )
    }

    @Test("A plain invoice request names the amount")
    func plainInvoiceRequest() throws {
        let url = try service().invoiceRequestURL(amountMillisats: 21_000)
        #expect(url.absoluteString == "https://service.com/cb?amount=21000")
    }

    @Test("A callback keeps the query it came with, and loses its fragment")
    func callbackWithQuery() throws {
        let url = try service(callback: "https://service.com/cb?id=7&x=a%20b#top")
            .invoiceRequestURL(amountMillisats: 21_000)
        #expect(url.absoluteString == "https://service.com/cb?id=7&x=a%20b&amount=21000")
    }

    @Test("A comment is sent when the service takes comments")
    func comment() throws {
        let url = try service(commentAllowed: 20).invoiceRequestURL(amountMillisats: 21_000, comment: "hello world +1&2=3")
        #expect(url.absoluteString == "https://service.com/cb?amount=21000&comment=hello%20world%20%2B1%262%3D3")
    }

    @Test("A comment the service has no room for is refused before anything is sent")
    func commentLimits() throws {
        #expect(throws: LNURLError.commentTooLong(limit: 0)) {
            try service().invoiceRequestURL(amountMillisats: 21_000, comment: "hi")
        }
        #expect(throws: LNURLError.commentTooLong(limit: 3)) {
            try service(commentAllowed: 3).invoiceRequestURL(amountMillisats: 21_000, comment: "four")
        }
        // An empty comment is no comment.
        #expect(try service().invoiceRequestURL(amountMillisats: 21_000, comment: "").query() == "amount=21000")
    }

    @Test("An amount outside the service's limits is refused", arguments: [Int64(999), 1_000_001, 0, -1])
    func amountLimits(amount: Int64) throws {
        #expect(throws: LNURLError.amountOutOfRange(minimumMillisats: 1_000, maximumMillisats: 1_000_000)) {
            try service().invoiceRequestURL(amountMillisats: amount)
        }
    }

    @Test("The limits themselves are allowed", arguments: [Int64(1_000), 1_000_000])
    func amountAtLimits(amount: Int64) throws {
        #expect(try service().invoiceRequestURL(amountMillisats: amount).query() == "amount=\(amount)")
    }

    @Test("A zap request travels in the invoice request and arrives as it left")
    func zapInvoiceRequest() throws {
        let sender = try KeyPair(privateKey: String(repeating: "1", count: 64))
        let lnurl = try LNURL.encode(try #require(URL(string: "https://service.com/.well-known/lnurlp/alice")))
        let template = try NIP57.zapRequestTemplate(
            amountMillisats: 21_000,
            recipient: providerKey,
            relays: ["wss://relay.example.com/"],
            lnurl: lnurl,
            comment: "1+1 = 2 & \"quotes\" / ünïcode ⚡️"
        )
        let request = try sender.signEvent(template.unsigned(by: sender.publicKey))

        let url = try service(commentAllowed: 5).invoiceRequestURL(
            amountMillisats: 21_000,
            zapRequest: request,
            lnurl: lnurl,
            comment: "this comment is the zap request's content and is not sent twice"
        )

        // Nothing in the address can be mistaken for a separator or a space.
        let query = try #require(url.query(percentEncoded: true))
        let values = query.split(separator: "&").map { $0.split(separator: "=", maxSplits: 1) }
        #expect(values.map { String($0[0]) } == ["amount", "nostr", "lnurl"])
        #expect(!query.contains("+"))
        #expect(!query.contains("\""))
        #expect(!query.contains(" "))

        // What the service decodes is the event that was signed.
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let sent = try #require(items.first { $0.name == "nostr" }?.value)
        #expect(sent == request.jsonString)
        let received = try JSONDecoder().decode(NostrEvent.self, from: Data(sent.utf8))
        #expect(received == request)
        #expect(try KeyPair.verifyEvent(received))
        #expect(items.first { $0.name == "lnurl" }?.value == lnurl)
        #expect(items.first { $0.name == "amount" }?.value == "21000")
    }

    @Test("Only a zap request can be sent as one")
    func notAZapRequest() throws {
        let sender = try KeyPair(privateKey: String(repeating: "1", count: 64))
        let note = try sender.signEvent(NostrEvent(pubkey: sender.publicKey, kind: 1, tags: [], content: "hello"))

        #expect(throws: LNURLError.notAZapRequest) {
            try service().invoiceRequestURL(amountMillisats: 21_000, zapRequest: note)
        }
    }

    // MARK: - The invoice

    @Test("An invoice for the amount asked is accepted")
    func invoice() throws {
        let bolt11 = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .hash(of: "zap request"))
        let answer = try LNURLPayInvoice.decode(
            from: Data(#"{"pr":"\#(bolt11)","routes":[]}"#.utf8),
            expectingMillisats: 21_000
        )

        #expect(answer.invoice.amountMillisats == 21_000)
        #expect(answer.invoice.string == bolt11)
    }

    @Test("An invoice for another amount, or for none, is refused")
    func invoiceForAnotherAmount() throws {
        let tooMuch = try Bolt11Invoice.write(amountMillisats: 210_000, purpose: .memo("x"))
        #expect(throws: LNURLError.invoiceAmountMismatch(expectedMillisats: 21_000, actualMillisats: 210_000)) {
            try LNURLPayInvoice.decode(from: Data(#"{"pr":"\#(tooMuch)"}"#.utf8), expectingMillisats: 21_000)
        }

        let open = try Bolt11Invoice.write(amountMillisats: nil, purpose: .memo("x"))
        #expect(throws: LNURLError.invoiceAmountMismatch(expectedMillisats: 21_000, actualMillisats: nil)) {
            try LNURLPayInvoice.decode(from: Data(#"{"pr":"\#(open)"}"#.utf8), expectingMillisats: 21_000)
        }
    }

    @Test("An answer without a readable invoice is refused", arguments: [
        "",
        "{}",
        #"{"pr":""}"#,
        #"{"pr":"lnbc1notaninvoice"}"#,
        #"{"pr":42}"#,
        #"{"invoice":"lnbc1"}"#
    ])
    func unreadableInvoice(json: String) {
        #expect(throws: LNURLError.invalidResponse) {
            try LNURLPayInvoice.decode(from: Data(json.utf8), expectingMillisats: 21_000)
        }
    }

    @Test("The service's refusal to make an invoice is passed on")
    func invoiceRefused() {
        #expect(throws: LNURLError.service(reason: "Amount too low")) {
            try LNURLPayInvoice.decode(
                from: Data(#"{"status":"ERROR","reason":"Amount too low"}"#.utf8),
                expectingMillisats: 21_000
            )
        }
    }
}
