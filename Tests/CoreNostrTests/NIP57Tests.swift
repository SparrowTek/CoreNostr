//
//  NIP57Tests.swift
//  CoreNostrTests
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Testing
import Foundation
@_spi(Testing) @testable import CoreNostr

@Suite("NIP-57: Lightning Zaps")
struct NIP57Tests {
    let sender: KeyPair
    let provider: KeyPair
    let stranger: KeyPair
    let recipient = "32e1827635450ebb3c5a7d12c1f8e7b2b514439ac10a67eef3d9fd9c5c68e245"
    let eventID = "3624762a1274dd9636e0c552b53086d70bc88c165bc4dc0f9e836a1eaf86c3b8"
    let otherEventID = String(repeating: "e", count: 64)
    let relays = ["wss://relay.example.com/"]
    let paidAt = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        sender = try KeyPair(privateKey: String(repeating: "0", count: 63) + "1")
        provider = try KeyPair(privateKey: String(repeating: "0", count: 63) + "2")
        stranger = try KeyPair(privateKey: String(repeating: "0", count: 63) + "3")
    }

    private var coordinate: String {
        "30023:\(recipient):an-article"
    }

    // MARK: - Fixtures

    /// A signed zap request with exactly the tags given — which lets a test write one that
    /// no well-behaved client would.
    private func request(
        amount: String? = "21000",
        recipients: [String]? = nil,
        events: [String] = [],
        coordinate: String? = nil,
        lnurl: String? = nil,
        comment: String = "",
        extraTags: [[String]] = [],
        signedBy author: KeyPair? = nil
    ) throws -> NostrEvent {
        var tags: [[String]] = [["relays"] + relays]
        if let amount { tags.append(["amount", amount]) }
        if let lnurl { tags.append(["lnurl", lnurl]) }
        tags += (recipients ?? [recipient]).map { ["p", $0] }
        tags += events.map { ["e", $0] }
        if let coordinate { tags.append(["a", coordinate]) }
        tags += extraTags

        let author = author ?? sender
        return try author.signEvent(NostrEvent(
            pubkey: author.publicKey,
            createdAt: paidAt.addingTimeInterval(-10),
            kind: EventKind.zapRequest.rawValue,
            tags: tags,
            content: comment
        ))
    }

    /// The receipt a service issues for `request`: an invoice that commits to the request
    /// as it was sent, and an event that says the invoice was paid.
    ///
    /// - Parameters:
    ///   - invoiceMillisats: What the invoice asks for.
    ///   - commitment: The text the invoice's description hash is made of; the request itself unless given.
    ///   - description: What goes into the receipt's `description` tag; the request itself unless given.
    ///   - rewrite: Changes to the receipt's tags before it is signed.
    private func receipt(
        for request: NostrEvent,
        invoiceMillisats: Int64? = 21_000,
        network: Bolt11Invoice.Network = .bitcoin,
        commitment: String? = nil,
        description: String? = nil,
        signedBy issuer: KeyPair? = nil,
        createdAt: Date? = nil,
        rewrite: ([[String]]) -> [[String]] = { $0 }
    ) throws -> NostrEvent {
        let requestJSON = try #require(request.jsonString)
        let bolt11 = try Bolt11Invoice.write(
            network: network,
            amountMillisats: invoiceMillisats,
            purpose: .hash(of: commitment ?? requestJSON),
            createdAt: paidAt.addingTimeInterval(-5)
        )

        var tags: [[String]] = []
        if let recipient = request.tags.first(where: { $0.first == "p" }) { tags.append(recipient) }
        tags.append(["P", request.pubkey])
        if let event = request.tags.first(where: { $0.first == "e" }) { tags.append(event) }
        if let address = request.tags.first(where: { $0.first == "a" }) { tags.append(address) }
        tags.append(["bolt11", bolt11])
        tags.append(["description", description ?? requestJSON])

        let issuer = issuer ?? provider
        return try issuer.signEvent(NostrEvent(
            pubkey: issuer.publicKey,
            createdAt: createdAt ?? paidAt,
            kind: EventKind.zapReceipt.rawValue,
            tags: rewrite(tags),
            content: ""
        ))
    }

    private func parsed(_ event: NostrEvent) throws -> ZapReceipt {
        try #require(event.parseZapReceipt())
    }

    private func replacing(_ name: String, with value: String?) -> ([[String]]) -> [[String]] {
        { tags in
            tags.filter { $0.first != name } + (value.map { [[name, $0]] } ?? [])
        }
    }

    // MARK: - Zap requests

    @Test("A zap request template follows the specification's layout")
    func zapRequestTemplate() throws {
        let lnurl = try LNURL.encode(try #require(URL(string: "https://service.com/.well-known/lnurlp/alice")))
        let template = try NIP57.zapRequestTemplate(
            amountMillisats: 21_000,
            recipient: recipient,
            relays: ["wss://relay.example.com/", "wss://other.example.com/"],
            eventID: eventID,
            eventKind: 1,
            lnurl: lnurl,
            comment: "Great post!",
            createdAt: paidAt
        )

        #expect(template.kind == 9734)
        #expect(template.content == "Great post!")
        #expect(template.createdAt == paidAt)
        #expect(template.tags == [
            ["relays", "wss://relay.example.com/", "wss://other.example.com/"],
            ["amount", "21000"],
            ["lnurl", lnurl],
            ["p", recipient],
            ["e", eventID],
            ["k", "1"]
        ])
    }

    @Test("A zap on a person names no event")
    func zapRequestForAPerson() throws {
        let template = try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: relays)

        #expect(template.tags == [["relays"] + relays, ["amount", "1000"], ["p", recipient]])
        #expect(template.content.isEmpty)
    }

    @Test("A zap on an addressable event names its address")
    func zapRequestForAnArticle() throws {
        let template = try NIP57.zapRequestTemplate(
            amountMillisats: 1_000,
            recipient: recipient,
            relays: relays,
            eventID: eventID,
            coordinate: coordinate,
            eventKind: 30023
        )

        #expect(template.tags.contains(["e", eventID]))
        #expect(template.tags.contains(["a", coordinate]))
        #expect(template.tags.contains(["k", "30023"]))
    }

    @Test("Keys and ids are written in lower case, relays once each, unusable relays not at all")
    func zapRequestNormalisation() throws {
        let template = try NIP57.zapRequestTemplate(
            amountMillisats: 1_000,
            recipient: recipient.uppercased(),
            relays: ["wss://relay.example.com/", "not a relay", "wss://relay.example.com/", "https://example.com"],
            eventID: eventID.uppercased()
        )

        #expect(template.tags == [["relays", "wss://relay.example.com/"], ["amount", "1000"], ["p", recipient], ["e", eventID]])
    }

    @Test("The lnurl tag takes the bech32 form and nothing else")
    func zapRequestRefusesACallbackAsLNURL() throws {
        // The address of a service's callback is what used to end up in this tag.
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(
                amountMillisats: 1_000,
                recipient: recipient,
                relays: relays,
                lnurl: "https://service.com/lnurlp/alice/callback"
            )
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: relays, lnurl: "alice@service.com")
        }
    }

    @Test("A zap request that a service would refuse is not built")
    func zapRequestValidation() throws {
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 0, recipient: recipient, relays: relays)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: -1, recipient: recipient, relays: relays)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: "npub1notakey", relays: relays)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: [])
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: ["https://example.com"])
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: relays, eventID: "event123")
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapRequestTemplate(amountMillisats: 1_000, recipient: recipient, relays: relays, coordinate: "30023:author:article")
        }
    }

    @Test("A signed zap request reads back as what was asked")
    func parseZapRequest() throws {
        let lnurl = try LNURL.encode(try #require(URL(string: "https://service.com/.well-known/lnurlp/alice")))
        let template = try NIP57.zapRequestTemplate(
            amountMillisats: 10_000,
            recipient: recipient,
            relays: relays,
            eventID: eventID,
            coordinate: coordinate,
            eventKind: 30023,
            lnurl: lnurl,
            comment: "Zapping your article"
        )
        let event = try sender.signEvent(template.unsigned(by: sender.publicKey))

        #expect(event.isZapRequest)
        #expect(!event.isZapReceipt)
        #expect(event.parseZapRequest() == ZapRequest(
            amount: 10_000,
            recipientPubkey: recipient,
            relays: relays,
            eventId: eventID,
            eventCoordinate: coordinate,
            content: "Zapping your article",
            lnurl: lnurl,
            eventKind: 30023
        ))
    }

    @Test("An amount is recommended, not required", arguments: [nil, "0", "-5", "lots"] as [String?])
    func zapRequestWithoutAUsableAmount(amount: String?) throws {
        let parsed = try #require(try request(amount: amount).parseZapRequest())

        #expect(parsed.amount == nil)
        #expect(parsed.recipientPubkey == recipient)
        #expect(parsed.relays == relays)
    }

    @Test("A zap request needs a recipient and relays for the receipt")
    func invalidZapRequests() throws {
        let withoutRelays = NostrEvent(pubkey: sender.publicKey, kind: 9734, tags: [["p", recipient], ["amount", "1000"]], content: "")
        let withoutRecipient = NostrEvent(pubkey: sender.publicKey, kind: 9734, tags: [["relays"] + relays], content: "")
        let emptyRelays = NostrEvent(pubkey: sender.publicKey, kind: 9734, tags: [["relays"], ["p", recipient]], content: "")
        let note = NostrEvent(pubkey: sender.publicKey, kind: 1, tags: [["relays"] + relays, ["p", recipient]], content: "")

        #expect(withoutRelays.parseZapRequest() == nil)
        #expect(withoutRecipient.parseZapRequest() == nil)
        #expect(emptyRelays.parseZapRequest() == nil)
        #expect(note.parseZapRequest() == nil)
    }

    @Test("The older way of building a zap request still works")
    func legacyBuilders() throws {
        let forUser = try CoreNostr.createZapRequestForUser(
            recipientPubkey: recipient, amount: 5_000, relays: relays, comment: "Thanks for your work!", keyPair: sender
        )
        #expect(forUser.kind == 9734)
        #expect(forUser.content == "Thanks for your work!")
        #expect(forUser.tags == [["relays"] + relays, ["amount", "5000"], ["p", recipient]])
        #expect(try KeyPair.verifyEvent(forUser))

        let forEvent = try CoreNostr.createZapRequestForEvent(
            eventId: eventID, eventAuthorPubkey: recipient, amount: 2_100, relays: relays, comment: "⚡️", keyPair: sender
        )
        #expect(forEvent.tags == [["relays"] + relays, ["amount", "2100"], ["p", recipient], ["e", eventID]])
        #expect(forEvent.content == "⚡️")
    }

    // MARK: - Reading receipts

    @Test("A receipt's tags are read as they stand")
    func parseZapReceipt() throws {
        let request = try request(events: [eventID], coordinate: coordinate)
        let event = try receipt(for: request) { $0 + [["preimage", "0123456789abcdef"]] }
        let receipt = try parsed(event)

        #expect(event.isZapReceipt)
        #expect(!event.isZapRequest)
        #expect(receipt.id == event.id)
        #expect(receipt.providerPubkey == provider.publicKey)
        #expect(receipt.createdAt == paidAt)
        #expect(receipt.recipientPubkey == recipient)
        #expect(receipt.senderPubkey == sender.publicKey)
        #expect(receipt.eventId == eventID)
        #expect(receipt.eventCoordinate == coordinate)
        #expect(receipt.preimage == "0123456789abcdef")
        #expect(receipt.bolt11.hasPrefix("lnbc210n1"))
        #expect(try receipt.parseZapRequest() == request)
    }

    @Test("An event that is not a receipt, or lacks what a receipt must carry, is none")
    func invalidZapReceipts() throws {
        let request = try request()
        let note = NostrEvent(pubkey: provider.publicKey, kind: 1, tags: [], content: "")

        #expect(note.parseZapReceipt() == nil)
        #expect(try receipt(for: request, rewrite: replacing("bolt11", with: nil)).parseZapReceipt() == nil)
        #expect(try receipt(for: request, rewrite: replacing("description", with: nil)).parseZapReceipt() == nil)
        #expect(try receipt(for: request, rewrite: replacing("p", with: nil)).parseZapReceipt() == nil)
    }

    // MARK: - Validating receipts (Appendix F)

    @Test("An honest receipt proves the zap it describes")
    func validReceipt() throws {
        let request = try request(events: [eventID], comment: "Great post!")
        let event = try receipt(for: request)
        let zap = try parsed(event).validate(expectedProviderPubkey: provider.publicKey)

        #expect(zap.id == event.id)
        #expect(zap.requestID == request.id)
        #expect(zap.providerPubkey == provider.publicKey)
        #expect(zap.senderPubkey == sender.publicKey)
        #expect(zap.recipientPubkey == recipient)
        #expect(zap.amountMillisats == 21_000)
        #expect(zap.amountSats == 21)
        #expect(zap.comment == "Great post!")
        #expect(zap.eventID == eventID)
        #expect(zap.coordinate == nil)
        #expect(zap.createdAt == paidAt)
        #expect(!zap.isAnonymous)
    }

    @Test("The service's key may be written in either case")
    func providerKeyCase() throws {
        let event = try receipt(for: try request())
        #expect(throws: Never.self) {
            try parsed(event).validate(expectedProviderPubkey: provider.publicKey.uppercased())
        }
    }

    @Test("A receipt from anyone but the recipient's service proves nothing")
    func wrongProvider() throws {
        // Everything about this receipt is consistent. It was just not issued by the
        // service the recipient's Lightning address points to.
        let forged = try receipt(for: try request(), signedBy: stranger)

        #expect(throws: ZapReceiptError.wrongProvider) {
            try parsed(forged).validate(expectedProviderPubkey: provider.publicKey)
        }
        // Without knowing the service, it passes: that is the limit of the weaker check.
        #expect(try parsed(forged).validateWithoutProvider().amountMillisats == 21_000)
    }

    @Test("The amount is the invoice's, whatever the request says")
    func amountComesFromTheInvoice() throws {
        // NIP-57 lets a request leave the amount out.
        let open = try request(amount: nil)
        let zap = try parsed(try receipt(for: open, invoiceMillisats: 5_000)).validate(expectedProviderPubkey: provider.publicKey)

        #expect(zap.amountMillisats == 5_000)
        #expect(try receipt(for: open, invoiceMillisats: 5_000).zapAmount == 5_000)
    }

    @Test("A receipt whose invoice is for another amount than was asked is refused")
    func amountMismatch() throws {
        // The request says a million sats; the invoice that was (perhaps) paid says one.
        let inflated = try receipt(for: try request(amount: "1000000000"), invoiceMillisats: 1_000)

        #expect(throws: ZapReceiptError.amountMismatch(requestedMillisats: 1_000_000_000, invoicedMillisats: 1_000)) {
            try parsed(inflated).validate(expectedProviderPubkey: provider.publicKey)
        }
        #expect(inflated.zapAmount == nil)
    }

    @Test("An amount tag that is not an amount makes the request malformed", arguments: ["0", "-5000", "lots", "", "1.5"])
    func malformedAmount(amount: String) throws {
        let event = try receipt(for: try request(amount: amount))

        #expect(throws: ZapReceiptError.malformedRequest("an amount above zero")) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("An invoice that does not commit to the request proves nothing about it")
    func descriptionHashMismatch() throws {
        // A real invoice for some other purpose, attached to someone's zap request.
        let event = try receipt(for: try request(), commitment: "a pizza")

        #expect(throws: ZapReceiptError.descriptionHashMismatch) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("The request has to arrive byte for byte as the invoice committed to it")
    func reserialisedDescription() throws {
        let request = try request()
        let original = try #require(request.jsonString)
        // The same event, written differently: the hash is over the text, not the event.
        let reserialised = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        try #require(reserialised != original)

        let event = try receipt(for: request, commitment: original, description: reserialised)
        #expect(throws: ZapReceiptError.descriptionHashMismatch) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A receipt's invoice has to be a mainnet invoice with an amount")
    func invalidInvoices() throws {
        let request = try request(amount: nil)

        #expect(throws: ZapReceiptError.invalidInvoice) {
            try parsed(try receipt(for: request, rewrite: replacing("bolt11", with: "lnbc210n1notaninvoice"))).validateWithoutProvider()
        }
        #expect(throws: ZapReceiptError.invalidInvoice) {
            try parsed(try receipt(for: request, invoiceMillisats: nil)).validateWithoutProvider()
        }
        #expect(throws: ZapReceiptError.invalidInvoice) {
            try parsed(try receipt(for: request, network: .testnet)).validateWithoutProvider()
        }
        #expect(throws: ZapReceiptError.invalidInvoice) {
            try parsed(try receipt(for: request, network: .regtest)).validateWithoutProvider()
        }
    }

    @Test("The description has to be a zap request", arguments: ["", "not json", "{}", "[]"])
    func descriptionIsNotARequest(description: String) throws {
        let event = try receipt(for: try request(), commitment: description, description: description)

        #expect(throws: ZapReceiptError.notAZapRequest) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A signed event of another kind is not a zap request")
    func descriptionOfAnotherKind() throws {
        let note = try sender.signEvent(NostrEvent(pubkey: sender.publicKey, kind: 1, tags: [["p", recipient]], content: "hello"))
        let event = try receipt(for: note)

        #expect(throws: ZapReceiptError.notAZapRequest) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A zap request nobody signed is nobody's zap")
    func forgedRequestSignature() throws {
        // A request that names a sender who never signed it.
        let genuine = try request()
        let forged = try NostrEvent(
            id: genuine.id,
            pubkey: stranger.publicKey,
            createdAt: genuine.createdAt,
            kind: genuine.kind,
            tags: genuine.tags,
            content: genuine.content,
            sig: genuine.sig
        )
        let event = try receipt(for: forged)

        #expect(throws: ZapReceiptError.invalidRequestSignature) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A request altered after signing is refused")
    func alteredRequest() throws {
        let genuine = try request(amount: "21000")
        let altered = try NostrEvent(
            id: genuine.id,
            pubkey: genuine.pubkey,
            createdAt: genuine.createdAt,
            kind: genuine.kind,
            tags: genuine.tags.map { $0.first == "amount" ? ["amount", "21000000"] : $0 },
            content: genuine.content,
            sig: genuine.sig
        )
        let event = try receipt(for: altered, invoiceMillisats: 21_000_000)

        #expect(throws: ZapReceiptError.invalidRequestSignature) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A request has exactly one recipient")
    func recipientCount() throws {
        let two = try receipt(for: try request(recipients: [recipient, stranger.publicKey]))
        #expect(throws: ZapReceiptError.malformedRequest("exactly one p tag")) {
            try parsed(two).validateWithoutProvider()
        }

        let none = try receipt(for: try request(recipients: [])) { $0 + [["p", recipient]] }
        #expect(throws: ZapReceiptError.malformedRequest("exactly one p tag")) {
            try parsed(none).validateWithoutProvider()
        }

        let notAKey = try receipt(for: try request(recipients: ["alice"]))
        #expect(throws: ZapReceiptError.malformedRequest("exactly one p tag")) {
            try parsed(notAKey).validateWithoutProvider()
        }
    }

    @Test("A request names at most one event, and by its id")
    func eventCount() throws {
        let two = try receipt(for: try request(events: [eventID, otherEventID]))
        #expect(throws: ZapReceiptError.malformedRequest("at most one e tag")) {
            try parsed(two).validateWithoutProvider()
        }

        let notAnID = try receipt(for: try request(events: ["event123"]))
        #expect(throws: ZapReceiptError.malformedRequest("an e tag that is an event id")) {
            try parsed(notAnID).validateWithoutProvider()
        }
    }

    @Test("An address in a request has to be an address")
    func malformedCoordinate() throws {
        let event = try receipt(for: try request(coordinate: "30023:author:article"))

        #expect(throws: ZapReceiptError.malformedRequest("an a tag that is an event address")) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A request that names the service has to name the one that answered")
    func namedProvider() throws {
        let named = try request(extraTags: [["P", provider.publicKey]])
        #expect(try parsed(try receipt(for: named)).validate(expectedProviderPubkey: provider.publicKey).amountMillisats == 21_000)

        // Another service picked the request up and issued a receipt for it.
        let hijacked = try receipt(for: named, signedBy: stranger)
        #expect(throws: ZapReceiptError.wrongProvider) {
            try parsed(hijacked).validateWithoutProvider()
        }

        let twice = try request(extraTags: [["P", provider.publicKey], ["P", stranger.publicKey]])
        #expect(throws: ZapReceiptError.malformedRequest("at most one P tag")) {
            try parsed(try receipt(for: twice)).validateWithoutProvider()
        }
    }

    @Test("Receipt and request have to name the same recipient")
    func recipientMismatch() throws {
        // A real zap to someone else, relabelled.
        let event = try receipt(for: try request(), rewrite: replacing("p", with: stranger.publicKey))

        #expect(throws: ZapReceiptError.recipientMismatch) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("A receipt cannot name an event the sender did not zap")
    func targetMismatch() throws {
        let onAnotherEvent = try receipt(for: try request(events: [eventID]), rewrite: replacing("e", with: otherEventID))
        #expect(throws: ZapReceiptError.targetMismatch) {
            try parsed(onAnotherEvent).validateWithoutProvider()
        }

        // A zap on a person, presented as a zap on a post.
        let onAPerson = try receipt(for: try request()) { $0 + [["e", eventID]] }
        #expect(throws: ZapReceiptError.targetMismatch) {
            try parsed(onAPerson).validateWithoutProvider()
        }

        let onAnotherArticle = try receipt(
            for: try request(coordinate: coordinate),
            rewrite: replacing("a", with: "30023:\(recipient):another-article")
        )
        #expect(throws: ZapReceiptError.targetMismatch) {
            try parsed(onAnotherArticle).validateWithoutProvider()
        }
    }

    @Test("A receipt that leaves out the zapped event still says what the sender zapped")
    func targetFromTheRequest() throws {
        let event = try receipt(for: try request(events: [eventID], coordinate: coordinate)) { tags in
            tags.filter { $0.first != "e" && $0.first != "a" }
        }
        let zap = try parsed(event).validateWithoutProvider()

        #expect(zap.eventID == eventID)
        #expect(zap.coordinate == coordinate)
    }

    @Test("A receipt cannot name another sender than the one who signed the request")
    func senderMismatch() throws {
        let event = try receipt(for: try request(), rewrite: replacing("P", with: stranger.publicKey))

        #expect(throws: ZapReceiptError.senderMismatch) {
            try parsed(event).validateWithoutProvider()
        }
    }

    @Test("Older receipts carry no sender tag: the sender is the request's author")
    func receiptWithoutSenderTag() throws {
        let event = try receipt(for: try request(), rewrite: replacing("P", with: nil))
        let receipt = try parsed(event)

        #expect(receipt.senderPubkey == nil)
        #expect(try receipt.validateWithoutProvider().senderPubkey == sender.publicKey)
    }

    @Test("A request made out to another LNURL than the recipient's is refused when the LNURL is known")
    func lnurlMismatch() throws {
        let mine = try LNURL.encode(try #require(URL(string: "https://service.com/.well-known/lnurlp/alice")))
        let theirs = try LNURL.encode(try #require(URL(string: "https://service.com/.well-known/lnurlp/mallory")))
        let event = try receipt(for: try request(lnurl: theirs))

        #expect(throws: ZapReceiptError.lnurlMismatch) {
            try parsed(event).validate(expectedProviderPubkey: provider.publicKey, expectedLNURL: mine)
        }
        #expect(throws: Never.self) {
            try parsed(event).validate(expectedProviderPubkey: provider.publicKey, expectedLNURL: theirs.uppercased())
        }
        // The tag is optional: a request without one is not held to it.
        #expect(throws: Never.self) {
            try parsed(try receipt(for: try request())).validate(expectedProviderPubkey: provider.publicKey, expectedLNURL: mine)
        }
    }

    @Test("An anonymous zap is marked as one")
    func anonymousZap() throws {
        let event = try receipt(for: try request(extraTags: [["anon"]], signedBy: stranger))
        let zap = try parsed(event).validateWithoutProvider()

        #expect(zap.isAnonymous)
        #expect(zap.senderPubkey == stranger.publicKey)
    }

    // MARK: - The specification's example

    @Test("The example receipt of NIP-57: its invoice reads as 1,000 sats, its request is not the one printed")
    func specificationExample() throws {
        let description = #"{"pubkey":"97c70a44366a6535c145b333f973ea86dfdc2d7a99da618c40c64705ad98e322","content":"","id":"d9cc14d50fcb8c27539aacf776882942c1a11ea4472f8cdec1dea82fab66279d","created_at":1674164539,"sig":"77127f636577e9029276be060332ea565deaf89ff215a494ccff16ae3f757065e2bc59b2e8c113dd407917a010b3abd36c8d7ad84c0e3ab7dab3a0b0caa9835d","kind":9734,"tags":[["e","3624762a1274dd9636e0c552b53086d70bc88c165bc4dc0f9e836a1eaf86c3b8"],["p","32e1827635450ebb3c5a7d12c1f8e7b2b514439ac10a67eef3d9fd9c5c68e245"],["relays","wss://relay.damus.io","wss://nostr-relay.wlvs.space","wss://nostr.fmt.wiz.biz","wss://relay.nostr.bg","wss://nostr.oxtr.dev","wss://nostr.v0l.io","wss://brb.io","wss://nostr.bitcoiner.social","ws://monad.jb55.com:8080","wss://relay.snort.social"]]}"#
        let bolt11 = "lnbc10u1p3unwfusp5t9r3yymhpfqculx78u027lxspgxcr2n2987mx2j55nnfs95nxnzqpp5jmrh92pfld78spqs78v9euf2385t83uvpwk9ldrlvf6ch7tpascqhp5zvkrmemgth3tufcvflmzjzfvjt023nazlhljz2n9hattj4f8jq8qxqyjw5qcqpjrzjqtc4fc44feggv7065fqe5m4ytjarg3repr5j9el35xhmtfexc42yczarjuqqfzqqqqqqqqlgqqqqqqgq9q9qxpqysgq079nkq507a5tw7xgttmj4u990j7wfggtrasah5gd4ywfr2pjcn29383tphp4t48gquelz9z78p4cq7ml3nrrphw5w6eckhjwmhezhnqpy6gyf0"
        let serviceKey = "9630f464cca6a5147aa8a35f0bcdd3ce485324e732fd39e09233b1d848238f31"
        let event = try NostrEvent(
            id: "67b48a14fb66c60c8f9070bdeb37afdfcc3d08ad01989460448e4081eddda446",
            pubkey: serviceKey,
            createdAt: 1_674_164_545,
            kind: 9735,
            tags: [
                ["p", "32e1827635450ebb3c5a7d12c1f8e7b2b514439ac10a67eef3d9fd9c5c68e245"],
                ["P", "97c70a44366a6535c145b333f973ea86dfdc2d7a99da618c40c64705ad98e322"],
                ["e", "3624762a1274dd9636e0c552b53086d70bc88c165bc4dc0f9e836a1eaf86c3b8"],
                ["k", "1"],
                ["bolt11", bolt11],
                ["description", description],
                ["preimage", "5d006d2cf1e73c7148e7519a4c68adc81642ce0e25a432b2434c99f97344c15f"]
            ],
            content: "",
            // The specification prints the receipt without its signature.
            sig: String(repeating: "0", count: 128)
        )

        // The invoice is a real one: a signed mainnet invoice for 10 micro-bitcoin with a
        // hashed description, good for a week.
        let invoice = try Bolt11Invoice(bolt11)
        #expect(invoice.network == .bitcoin)
        #expect(invoice.amountSats == 1_000)
        #expect(invoice.createdAt == Date(timeIntervalSince1970: 1_674_164_540))
        #expect(invoice.expiry == 604_800)
        #expect(invoice.paymentHash == "96c772a829fb7c780410f1d85cf12a89e8b3c78c0bac5fb47f62758bf961ec30")
        #expect(invoice.descriptionHash == "132c3de7685de2be270c4ff629092c92dea8cfa2fdff212a65bf56b95527900e")
        #expect(invoice.memo == nil)

        // The receipt's tags read as printed.
        let receipt = try parsed(event)
        #expect(receipt.providerPubkey == serviceKey)
        #expect(receipt.senderPubkey == "97c70a44366a6535c145b333f973ea86dfdc2d7a99da618c40c64705ad98e322")
        #expect(receipt.eventId == "3624762a1274dd9636e0c552b53086d70bc88c165bc4dc0f9e836a1eaf86c3b8")
        #expect(receipt.preimage == "5d006d2cf1e73c7148e7519a4c68adc81642ce0e25a432b2434c99f97344c15f")

        // The zap request printed with it was edited for the document: its id is not the
        // hash of its contents, and it is not the text the invoice committed to. A client
        // has to refuse exactly this.
        #expect(!invoice.commits(to: description))
        #expect(throws: ZapReceiptError.invalidRequestSignature) {
            try receipt.validate(expectedProviderPubkey: serviceKey)
        }
        #expect(event.zapAmount == nil)
    }

    // MARK: - Issuing receipts

    @Test("A receipt built from the template passes validation")
    func zapReceiptTemplate() throws {
        let request = try request(events: [eventID], coordinate: coordinate, extraTags: [["k", "30023"]])
        let requestJSON = try #require(request.jsonString)
        let bolt11 = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .hash(of: requestJSON))

        let template = try NIP57.zapReceiptTemplate(forRequestJSON: requestJSON, bolt11: bolt11, preimage: "00ff", paidAt: paidAt)
        #expect(template.kind == 9735)
        #expect(template.content.isEmpty)
        #expect(template.createdAt == paidAt)
        #expect(template.tags == [
            ["p", recipient],
            ["P", sender.publicKey],
            ["e", eventID],
            ["a", coordinate],
            ["k", "30023"],
            ["bolt11", bolt11],
            ["description", requestJSON],
            ["preimage", "00ff"]
        ])

        let event = try provider.signEvent(template.unsigned(by: provider.publicKey))
        let zap = try parsed(event).validate(expectedProviderPubkey: provider.publicKey)
        #expect(zap.amountMillisats == 21_000)
        #expect(zap.eventID == eventID)
        #expect(zap.coordinate == coordinate)
    }

    @Test("No receipt is built for what is not a zap request, or for an invoice made for something else")
    func zapReceiptTemplateValidation() throws {
        let request = try request()
        let requestJSON = try #require(request.jsonString)
        let bolt11 = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .hash(of: requestJSON))
        let unrelated = try Bolt11Invoice.write(amountMillisats: 21_000, purpose: .hash(of: "a pizza"))
        let note = try #require(try sender.signEvent(NostrEvent(pubkey: sender.publicKey, kind: 1, content: "hi")).jsonString)

        #expect(throws: NostrError.self) {
            try NIP57.zapReceiptTemplate(forRequestJSON: "not json", bolt11: bolt11, paidAt: paidAt)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapReceiptTemplate(forRequestJSON: note, bolt11: bolt11, paidAt: paidAt)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapReceiptTemplate(forRequestJSON: requestJSON, bolt11: unrelated, paidAt: paidAt)
        }
        #expect(throws: NostrError.self) {
            try NIP57.zapReceiptTemplate(forRequestJSON: requestJSON, bolt11: "lnbc1", paidAt: paidAt)
        }
    }

    // MARK: - Lightning address in a profile

    @Test("Extract lightning address from metadata")
    func lightningAddressFromMetadata() {
        #expect(LightningAddress.fromMetadata(["name": "Alice", "lud16": "alice@lightning.example.com"]) == "alice@lightning.example.com")
        #expect(LightningAddress.fromMetadata(["name": "Bob", "lud06": "LNURL1DP68GURN8GHJ7..."]) == nil)
        #expect(LightningAddress.fromMetadata(["name": "Charlie"]) == nil)
    }

    // MARK: - Statistics

    @Test("Totals count each zap that holds up, by the invoice's amount")
    func zapStatistics() throws {
        let fromSender = try receipt(for: try request(amount: "1000", events: [eventID]), invoiceMillisats: 1_000)
        let fromStranger = try receipt(for: try request(amount: "5000", events: [eventID], signedBy: stranger), invoiceMillisats: 5_000)
        let onProfile = try receipt(for: try request(amount: "3000", comment: "for you"), invoiceMillisats: 3_000)
        let receipts = [fromSender, fromStranger, onProfile]

        let eventStats = ZapStats.totalZapsForEvent(eventID, from: receipts)
        #expect(eventStats.count == 2)
        #expect(eventStats.totalAmount == 6_000)
        #expect(ZapStats.totalZapsForEvent(eventID.uppercased(), from: receipts).totalAmount == 6_000)

        let userStats = ZapStats.totalZapsForUser(recipient, from: receipts)
        #expect(userStats.count == 3)
        #expect(userStats.totalAmount == 9_000)

        let top = ZapStats.topZappers(from: receipts)
        #expect(top.map(\.pubkey) == [stranger.publicKey, sender.publicKey])
        #expect(top.map(\.totalAmount) == [5_000, 4_000])
        #expect(ZapStats.topZappers(from: receipts, limit: 1).map(\.pubkey) == [stranger.publicKey])
    }

    @Test("A receipt that does not hold up adds nothing")
    func forgedReceiptsAreNotCounted() throws {
        let genuine = try receipt(for: try request(amount: "1000", events: [eventID]), invoiceMillisats: 1_000)
        // A request for a fortune over an invoice for a thousandth of a sat.
        let inflated = try receipt(for: try request(amount: "100000000000", events: [eventID], comment: "1"), invoiceMillisats: 1)
        // A real invoice for something else.
        let unrelated = try receipt(for: try request(amount: "7000", events: [eventID], comment: "2"), invoiceMillisats: 7_000, commitment: "a pizza")
        // No invoice at all.
        let invented = try receipt(for: try request(amount: "9000", events: [eventID], comment: "3"), rewrite: replacing("bolt11", with: "lnbc90n1..."))
        let receipts = [genuine, inflated, unrelated, invented]

        let eventStats = ZapStats.totalZapsForEvent(eventID, from: receipts)
        #expect(eventStats.count == 1)
        #expect(eventStats.totalAmount == 1_000)
        let userStats = ZapStats.totalZapsForUser(recipient, from: receipts)
        #expect(userStats.count == 1)
        #expect(userStats.totalAmount == 1_000)
        #expect(ZapStats.topZappers(from: receipts).map(\.totalAmount) == [1_000])
        #expect(ZapStats.zaps(in: receipts).map(\.id) == [genuine.id])
    }

    @Test("The same zap is counted once, however often it arrives")
    func duplicates() throws {
        let request = try request(amount: "1000", events: [eventID])
        let first = try receipt(for: request, invoiceMillisats: 1_000)
        // The service published a second receipt for the same payment, a minute later.
        let second = try receipt(for: request, invoiceMillisats: 1_000, createdAt: paidAt.addingTimeInterval(60))
        try #require(first.id != second.id)

        #expect(ZapStats.zaps(in: [first, first, second]).map(\.id) == [first.id])
        let stats = ZapStats.totalZapsForEvent(eventID, from: [first, first, second])
        #expect(stats.count == 1)
        #expect(stats.totalAmount == 1_000)
    }

    @Test("Zap totals stop at the largest amount instead of overflowing")
    func totalsSaturate() throws {
        // 92,233,720 BTC — more than exist, and as much as fits twice into nothing.
        let fortune: Int64 = 9_223_372_000_000_000_000
        let receipts = try [sender, stranger].map {
            try receipt(for: try request(amount: String(fortune), events: [eventID], signedBy: $0), invoiceMillisats: fortune)
        }

        #expect(ZapStats.totalZapsForEvent(eventID, from: receipts).totalAmount == .max)
        #expect(ZapStats.totalZapsForUser(recipient, from: receipts).totalAmount == .max)
        #expect(ZapStats.topZappers(from: receipts).map(\.totalAmount) == [fortune, fortune])
        #expect(ZapStats.total(of: [.max, 1]) == .max)
        #expect(ZapStats.total(of: [-5, 0, 7, .min]) == 7)
    }

    @Test("Asking for a negative number of top zappers gets none", arguments: [-1, Int.min, 0])
    func topZappersLimit(limit: Int) throws {
        let receipts = [try receipt(for: try request())]
        #expect(ZapStats.topZappers(from: receipts, limit: limit).isEmpty)
    }

    // MARK: - Filters

    @Test("Zap receipt filter")
    func zapReceiptFilter() throws {
        let since = Date(timeIntervalSince1970: 1_000_000)
        let until = Date(timeIntervalSince1970: 2_000_000)
        let filter = Filter.zapReceipts(
            for: eventID,
            recipient: recipient,
            sender: sender.publicKey,
            since: since,
            until: until,
            limit: 100
        )

        #expect(filter.kinds == [EventKind.zapReceipt.rawValue])
        #expect(filter.e == [eventID])
        #expect(filter.p == [recipient])
        #expect(filter.tags == ["P": [sender.publicKey]])
        #expect(filter.since == 1_000_000)
        #expect(filter.until == 2_000_000)
        #expect(filter.limit == 100)

        // The sender is asked of the relay, in the tag receipts carry it in.
        let json = String(decoding: try JSONEncoder().encode(filter), as: UTF8.self)
        #expect(json.contains(##""#P":["\##(sender.publicKey)"]"##))

        // And the filter matches what it asks for.
        let mine = try receipt(for: try request(events: [eventID]), createdAt: Date(timeIntervalSince1970: 1_500_000))
        let theirs = try receipt(for: try request(events: [eventID], signedBy: stranger), createdAt: Date(timeIntervalSince1970: 1_500_000))
        #expect(filter.matches(mine))
        #expect(!filter.matches(theirs))
    }

    @Test("A filter without a sender asks for no sender")
    func zapReceiptFilterWithoutSender() {
        let filter = Filter.zapReceipts(recipient: recipient)

        #expect(filter.tags == nil)
        #expect(filter.e == nil)
        #expect(filter.p == [recipient])
    }

    // MARK: - Zap splits (Appendix G)

    private func note(zapTags: [[String]]) -> NostrEvent {
        NostrEvent(pubkey: sender.publicKey, kind: 1, tags: [["t", "nostr"]] + zapTags, content: "split me")
    }

    @Test("An event without zap tags is zapped to its author")
    func noSplits() {
        #expect(note(zapTags: []).zapSplits.isEmpty)
    }

    @Test("Receivers without weights share equally")
    func equalSplits() {
        let splits = note(zapTags: [
            ["zap", sender.publicKey, "wss://relay.example.com/"],
            ["zap", stranger.publicKey]
        ]).zapSplits

        #expect(splits == [
            ZapSplit(pubkey: sender.publicKey, relay: "wss://relay.example.com/", share: 0.5),
            ZapSplit(pubkey: stranger.publicKey, relay: nil, share: 0.5)
        ])
    }

    @Test("Weights are parts of their sum")
    func weightedSplits() {
        let splits = note(zapTags: [
            ["zap", sender.publicKey, "wss://relay.example.com/", "1"],
            ["zap", stranger.publicKey, "wss://relay.example.com/", "1"],
            ["zap", provider.publicKey, "wss://relay.example.com/", "2"]
        ]).zapSplits

        #expect(splits.map(\.pubkey) == [sender.publicKey, stranger.publicKey, provider.publicKey])
        #expect(splits.map(\.share) == [0.25, 0.25, 0.5])
    }

    @Test("Once anyone has a weight, receivers without one get nothing")
    func partialWeights() {
        let splits = note(zapTags: [
            ["zap", sender.publicKey, "wss://relay.example.com/", "3"],
            ["zap", stranger.publicKey, "wss://relay.example.com/"],
            ["zap", provider.publicKey, "wss://relay.example.com/", "0"]
        ]).zapSplits

        #expect(splits == [ZapSplit(pubkey: sender.publicKey, relay: "wss://relay.example.com/", share: 1)])
    }

    @Test("Tags that name no usable receiver are ignored")
    func unusableSplitTags() {
        let splits = note(zapTags: [
            ["zap"],
            ["zap", "not a key"],
            ["zap", sender.publicKey, "not a relay", "-4"],
            ["zap", sender.publicKey.uppercased(), "wss://relay.example.com/", "9"],
            ["zap", stranger.publicKey, "", "nan"],
            ["zap", provider.publicKey, "", "inf"]
        ]).zapSplits

        // One receiver per key; a weight that is no number is no weight; all without → equal shares.
        #expect(splits.map(\.pubkey) == [sender.publicKey, stranger.publicKey, provider.publicKey])
        #expect(splits.allSatisfy { $0.relay == nil })
        #expect(splits.allSatisfy { abs($0.share - 1.0 / 3.0) < 0.000_001 })
    }

    @Test("Weights of nothing leave the zap to the author")
    func zeroWeights() {
        #expect(note(zapTags: [["zap", sender.publicKey, "", "0"], ["zap", stranger.publicKey, "", "0"]]).zapSplits.isEmpty)
    }

    @Test("An amount is divided into whole sats that never add up to more than the amount")
    func splitAmounts() {
        let thirds = [sender, stranger, provider].map { ZapSplit(pubkey: $0.publicKey, relay: nil, share: 1.0 / 3.0) }

        let parts = ZapSplit.amounts(for: 1_000_000, among: thirds)
        #expect(parts.map(\.amountMillisats) == [333_000, 333_000, 333_000])
        #expect(parts.map(\.split) == thirds)

        // Two sats among three: nobody's part reaches a whole sat.
        #expect(ZapSplit.amounts(for: 2_000, among: thirds).isEmpty)
        #expect(ZapSplit.amounts(for: 0, among: thirds).isEmpty)
        #expect(ZapSplit.amounts(for: -1_000, among: thirds).isEmpty)

        let uneven = [
            ZapSplit(pubkey: sender.publicKey, relay: nil, share: 0.9),
            ZapSplit(pubkey: stranger.publicKey, relay: nil, share: 0.1)
        ]
        #expect(ZapSplit.amounts(for: 21_000, among: uneven).map(\.amountMillisats) == [18_000, 2_000])
        #expect(ZapSplit.amounts(for: 5_000, among: uneven).map(\.amountMillisats) == [4_000])
    }
}
