//
//  NIP57.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// NIP-57: Lightning Zaps
/// https://github.com/nostr-protocol/nips/blob/master/57.md
///
/// Defines how to send Bitcoin Lightning tips (zaps) to Nostr users and events.

// MARK: - Zap Request

/// What a zap request says: who is to be paid how much, for what, and where the receipt goes.
public struct ZapRequest: Sendable, Equatable {
    /// The amount in millisatoshis the sender intends to pay; nil when the request names none
    /// (NIP-57 recommends the tag, it does not require it).
    public let amount: Int64?
    
    /// The recipient's public key
    public let recipientPubkey: String
    
    /// The relays where the zap receipt should be published
    public let relays: [String]
    
    /// Optional event ID being zapped
    public let eventId: String?
    
    /// Optional event coordinate for parameterized replaceable events
    public let eventCoordinate: String?
    
    /// Optional comment/message with the zap
    public let content: String
    
    /// The recipient's LNURL in its bech32 form (`lnurl1…`), when the request carries it.
    public let lnurl: String?

    /// The kind of the event being zapped, when the request says.
    public let eventKind: Int?
    
    /// Initialize a zap request
    public init(
        amount: Int64?,
        recipientPubkey: String,
        relays: [String],
        eventId: String? = nil,
        eventCoordinate: String? = nil,
        content: String = "",
        lnurl: String? = nil,
        eventKind: Int? = nil
    ) {
        self.amount = amount
        self.recipientPubkey = recipientPubkey
        self.relays = relays
        self.eventId = eventId
        self.eventCoordinate = eventCoordinate
        self.content = content
        self.lnurl = lnurl
        self.eventKind = eventKind
    }
    
    /// The tags of the zap request event, in the order of the specification's example.
    public func toTags() -> [[String]] {
        var tags: [[String]] = [["relays"] + relays]

        if let amount {
            tags.append(["amount", String(amount)])
        }
        if let lnurl {
            tags.append(["lnurl", lnurl])
        }
        tags.append(["p", recipientPubkey])
        if let eventId {
            tags.append(["e", eventId])
        }
        if let eventCoordinate {
            tags.append(["a", eventCoordinate])
        }
        if let eventKind {
            tags.append(["k", String(eventKind)])
        }

        return tags
    }
}

/// NIP-57 helpers that build events.
public enum NIP57 {
    /// The zap request (kind 9734) for a payment, ready for a signer.
    ///
    /// A zap request is **not published**: once signed it travels to the recipient's Lightning
    /// service in the invoice request (``LNURLPayInfo/invoiceRequestURL(amountMillisats:zapRequest:lnurl:comment:)``).
    ///
    /// - Parameters:
    ///   - amountMillisats: What the sender intends to pay.
    ///   - recipient: The public key being zapped.
    ///   - relays: Where the service is to publish its receipt — the sender's read relays.
    ///   - eventID: The event being zapped, when it is an event and not a person.
    ///   - coordinate: The address of an addressable event being zapped (`kind:pubkey:d`).
    ///   - eventKind: The kind of the event being zapped.
    ///   - lnurl: The recipient's LNURL **in its bech32 form** (``LNURL/encode(_:)``). The
    ///     service's callback address does not belong here.
    ///   - comment: A message to go with the payment.
    ///   - createdAt: The time the request is dated.
    /// - Throws: ``NostrError/validationError(field:reason:)`` for an argument a service would refuse.
    public static func zapRequestTemplate(
        amountMillisats: Int64,
        recipient: PublicKey,
        relays: [String],
        eventID: EventID? = nil,
        coordinate: String? = nil,
        eventKind: Int? = nil,
        lnurl: String? = nil,
        comment: String = "",
        createdAt: Date = Date()
    ) throws -> UnsignedEvent {
        guard amountMillisats > 0 else {
            throw NostrError.validationError(field: "amount", reason: "A zap needs an amount above zero")
        }
        guard Validation.isValidPublicKey(recipient) else {
            throw NostrError.validationError(field: "recipient", reason: "Not a public key")
        }

        var seen = Set<String>()
        let relays = relays.filter { Validation.isValidRelayURL($0) && seen.insert($0).inserted }
        guard !relays.isEmpty else {
            throw NostrError.validationError(field: "relays", reason: "A zap request names at least one relay for the receipt")
        }

        if let eventID, !Validation.isValidEventId(eventID) {
            throw NostrError.validationError(field: "eventID", reason: "Not an event id")
        }
        if let coordinate, !isCoordinate(coordinate) {
            throw NostrError.validationError(field: "coordinate", reason: "Not an event address (kind:pubkey:identifier)")
        }
        if let lnurl, (try? LNURL.decode(lnurl)) == nil {
            throw NostrError.validationError(field: "lnurl", reason: "The lnurl tag takes the bech32 form (lnurl1…)")
        }

        let request = ZapRequest(
            amount: amountMillisats,
            recipientPubkey: recipient.lowercased(),
            relays: relays,
            eventId: eventID?.lowercased(),
            eventCoordinate: coordinate,
            content: comment,
            lnurl: lnurl?.lowercased(),
            eventKind: eventKind
        )
        return UnsignedEvent(
            kind: EventKind.zapRequest.rawValue,
            content: comment,
            tags: request.toTags(),
            createdAt: createdAt
        )
    }

    /// The zap receipt (kind 9735) a Lightning service issues once the invoice it made for a
    /// zap request has been paid (NIP-57 Appendix E), ready for the service's signer.
    ///
    /// - Parameters:
    ///   - requestJSON: The zap request **exactly as it arrived** in the invoice request. The
    ///     invoice commits to these bytes, so the receipt has to carry them unchanged.
    ///   - bolt11: The invoice that was paid.
    ///   - preimage: The payment's preimage, if the service publishes it.
    ///   - paidAt: When the invoice was paid. Using the payment's time and nothing else
    ///     makes issuing the receipt twice give the same event.
    /// - Throws: ``NostrError/validationError(field:reason:)`` when the text is not a zap
    ///   request a receipt can be issued for, or the invoice does not commit to it.
    public static func zapReceiptTemplate(
        forRequestJSON requestJSON: String,
        bolt11: String,
        preimage: String? = nil,
        paidAt: Date
    ) throws -> UnsignedEvent {
        guard let request = try? JSONDecoder().decode(NostrEvent.self, from: Data(requestJSON.utf8)),
              request.kind == EventKind.zapRequest.rawValue else {
            throw NostrError.validationError(field: "request", reason: "Not a zap request")
        }
        guard let invoice = try? Bolt11Invoice(bolt11), invoice.commits(to: requestJSON) else {
            throw NostrError.validationError(field: "bolt11", reason: "The invoice does not commit to the zap request")
        }

        func tags(named name: String) -> [[String]] {
            request.tags.filter { $0.count >= 2 && $0[0] == name }.map { Array($0.prefix(2)) }
        }
        let recipients = tags(named: "p")
        guard recipients.count == 1 else {
            throw NostrError.validationError(field: "request", reason: "A zap request has exactly one p tag")
        }

        var receipt = recipients + [["P", request.pubkey]]
        receipt += tags(named: "e").prefix(1)
        receipt += tags(named: "a").prefix(1)
        receipt += tags(named: "k").prefix(1)
        receipt.append(["bolt11", bolt11])
        receipt.append(["description", requestJSON])
        if let preimage {
            receipt.append(["preimage", preimage])
        }
        return UnsignedEvent(kind: EventKind.zapReceipt.rawValue, content: "", tags: receipt, createdAt: paidAt)
    }

    /// Whether `text` has the shape `kind:pubkey:identifier` (the identifier may be empty).
    static func isCoordinate(_ text: String) -> Bool {
        let parts = text.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let kind = Int(parts[0]), kind >= 0 else { return false }
        return Validation.isValidPublicKey(String(parts[1]))
    }
}

// MARK: - Zap Receipt

/// A zap receipt (kind 9735) as it arrived: the tags a Lightning service put on it.
///
/// Nothing in this type has been checked. Whoever wrote the receipt chose every value in
/// it, including the amount in the zap request it embeds. Call
/// ``validate(expectedProviderPubkey:expectedLNURL:)`` — or, where the recipient's Lightning
/// service is not known, ``validateWithoutProvider()`` — before showing or counting anything.
public struct ZapReceipt: Sendable, Equatable {
    /// The receipt event's id.
    public let id: EventID

    /// The receipt's author: the Lightning service that says the invoice was paid.
    public let providerPubkey: PublicKey

    /// When the receipt says the invoice was paid.
    public let createdAt: Date

    /// The zap recipient's public key
    public let recipientPubkey: String
    
    /// The Lightning invoice (bolt11)
    public let bolt11: String
    
    /// The original zap request (JSON encoded)
    public let zapRequest: String
    
    /// Optional zap sender's public key, as the receipt's `P` tag claims it
    public let senderPubkey: String?
    
    /// Optional event ID that was zapped
    public let eventId: String?
    
    /// Optional event coordinate that was zapped
    public let eventCoordinate: String?
    
    /// Optional payment preimage. It proves nothing by itself: there is no way to tell
    /// from outside that an invoice was paid.
    public let preimage: String?
    
    /// Initialize from a NostrEvent
    public init?(from event: NostrEvent) {
        guard event.kind == EventKind.zapReceipt.rawValue else { return nil }

        func value(of name: String) -> String? {
            event.tags.first { $0.count >= 2 && $0[0] == name }?[1]
        }

        guard let recipient = value(of: "p"),
              let bolt11 = value(of: "bolt11"),
              let description = value(of: "description") else {
            return nil
        }

        self.id = event.id
        self.providerPubkey = event.pubkey
        self.createdAt = Date(timeIntervalSince1970: TimeInterval(event.createdAt))
        self.recipientPubkey = recipient
        self.bolt11 = bolt11
        self.zapRequest = description
        self.senderPubkey = value(of: "P")
        self.eventId = value(of: "e")
        self.eventCoordinate = value(of: "a")
        self.preimage = value(of: "preimage")
    }
    
    /// The zap request embedded in the receipt, decoded but **not verified**.
    public func parseZapRequest() throws -> NostrEvent? {
        guard let data = zapRequest.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(NostrEvent.self, from: data)
    }
}

/// A zap that passed the checks a receipt can be put through: who sent how much to whom,
/// and for what.
public struct Zap: Sendable, Hashable, Identifiable {
    /// The receipt's event id.
    public let id: EventID
    /// The id of the zap request the receipt answers. One request is one payment: two
    /// receipts for the same request are the same zap.
    public let requestID: EventID
    /// The Lightning service that issued the receipt.
    public let providerPubkey: PublicKey
    /// Who zapped: the author of the zap request.
    public let senderPubkey: PublicKey
    /// Who was zapped.
    public let recipientPubkey: PublicKey
    /// The amount of the invoice, in millisatoshis.
    public let amountMillisats: Int64
    /// The message sent with the zap; empty when there was none.
    public let comment: String
    /// The event that was zapped, if it was an event.
    public let eventID: EventID?
    /// The address of the addressable event that was zapped, if it was one.
    public let coordinate: String?
    /// When the service says the invoice was paid.
    public let createdAt: Date
    /// Whether the sender asked not to be named (an `anon` tag on the request, signed by a
    /// throw-away key).
    public let isAnonymous: Bool

    /// The amount in whole satoshis, rounded down.
    public var amountSats: Int64 {
        amountMillisats / 1_000
    }
}

/// Why a zap receipt does not hold up.
public enum ZapReceiptError: Error, Sendable, Equatable, LocalizedError {
    /// The `description` tag is not a signed kind 9734 event.
    case notAZapRequest
    /// The embedded zap request's id or signature does not verify.
    case invalidRequestSignature
    /// The embedded zap request breaks a rule of NIP-57 Appendix D; the text says which.
    case malformedRequest(String)
    /// The `bolt11` tag is not a valid Lightning invoice on Bitcoin's main network, or the
    /// invoice names no amount.
    case invalidInvoice
    /// The invoice is for another amount than the request asked for.
    case amountMismatch(requestedMillisats: Int64, invoicedMillisats: Int64)
    /// The invoice does not commit to this zap request (its description hash is missing or another's).
    case descriptionHashMismatch
    /// The receipt names another recipient than the request.
    case recipientMismatch
    /// The receipt names another zapped event than the request.
    case targetMismatch
    /// The receipt names another sender than the request's author.
    case senderMismatch
    /// The receipt was not issued by the recipient's Lightning service.
    case wrongProvider
    /// The request was made out to another LNURL than the recipient's.
    case lnurlMismatch

    public var errorDescription: String? {
        switch self {
        case .notAZapRequest: "The receipt does not contain a zap request."
        case .invalidRequestSignature: "The zap request in the receipt is not signed correctly."
        case .malformedRequest(let rule): "The zap request in the receipt is malformed: \(rule)."
        case .invalidInvoice: "The receipt's invoice cannot be read."
        case .amountMismatch: "The receipt's invoice is for a different amount than was requested."
        case .descriptionHashMismatch: "The receipt's invoice was not made for this zap request."
        case .recipientMismatch: "The receipt and its zap request name different recipients."
        case .targetMismatch: "The receipt and its zap request name different events."
        case .senderMismatch: "The receipt and its zap request name different senders."
        case .wrongProvider: "The receipt was not issued by the recipient's Lightning service."
        case .lnurlMismatch: "The zap request was made out to a different Lightning service."
        }
    }
}

public extension ZapReceipt {
    /// Checks everything a receipt can be held to **without knowing the recipient's Lightning
    /// service**, and returns the zap it describes.
    ///
    /// Checked: the `description` is a signed kind 9734 event that verifies and follows
    /// Appendix D; the invoice parses, names an amount, and commits to exactly that
    /// description by its hash; the amount is the one the request asked for; recipient,
    /// zapped event and sender agree between receipt and request.
    ///
    /// Not checked: that the receipt comes from the recipient's own service. Without that,
    /// anyone can issue a receipt for a zap request they signed themselves and an invoice
    /// of their own that nobody paid. Use ``validate(expectedProviderPubkey:expectedLNURL:)``
    /// wherever the service is known, and treat the result of this function as a claim.
    func validateWithoutProvider() throws(ZapReceiptError) -> Zap {
        guard let request = try? parseZapRequest(), request.kind == EventKind.zapRequest.rawValue else {
            throw .notAZapRequest
        }
        guard (try? KeyPair.verifyEvent(request)) == true else {
            throw .invalidRequestSignature
        }

        func values(of name: String) -> [String] {
            request.tags.filter { $0.count >= 2 && $0[0] == name }.map { $0[1] }
        }

        // Appendix D.
        let recipients = values(of: "p")
        guard recipients.count == 1, let recipient = recipients.first, Validation.isValidPublicKey(recipient) else {
            throw .malformedRequest("exactly one p tag")
        }
        let events = values(of: "e")
        guard events.count <= 1 else {
            throw .malformedRequest("at most one e tag")
        }
        if let event = events.first, !Validation.isValidEventId(event) {
            throw .malformedRequest("an e tag that is an event id")
        }
        let coordinate = values(of: "a").first
        if let coordinate, !NIP57.isCoordinate(coordinate) {
            throw .malformedRequest("an a tag that is an event address")
        }
        let providers = values(of: "P")
        guard providers.count <= 1 else {
            throw .malformedRequest("at most one P tag")
        }
        if let provider = providers.first, provider.lowercased() != providerPubkey.lowercased() {
            throw .wrongProvider
        }

        // The invoice, and what it commits to. Only a mainnet invoice is money.
        guard let invoice = try? Bolt11Invoice(bolt11), invoice.network == .bitcoin,
              let invoiced = invoice.amountMillisats else {
            throw .invalidInvoice
        }
        guard invoice.commits(to: zapRequest) else {
            throw .descriptionHashMismatch
        }
        if let amount = values(of: "amount").first {
            guard let requested = Int64(amount), requested > 0 else {
                throw .malformedRequest("an amount above zero")
            }
            guard requested == invoiced else {
                throw .amountMismatch(requestedMillisats: requested, invoicedMillisats: invoiced)
            }
        }

        // Receipt and request have to tell the same story.
        guard recipientPubkey.lowercased() == recipient.lowercased() else {
            throw .recipientMismatch
        }
        // A receipt may leave out what was zapped; it may not name something the sender did not.
        if let eventId, eventId.lowercased() != events.first?.lowercased() {
            throw .targetMismatch
        }
        if let eventCoordinate, eventCoordinate != coordinate {
            throw .targetMismatch
        }
        if let senderPubkey, senderPubkey.lowercased() != request.pubkey.lowercased() {
            throw .senderMismatch
        }

        return Zap(
            id: id,
            requestID: request.id,
            providerPubkey: providerPubkey.lowercased(),
            senderPubkey: request.pubkey,
            recipientPubkey: recipient.lowercased(),
            amountMillisats: invoiced,
            comment: request.content,
            eventID: events.first?.lowercased(),
            coordinate: coordinate,
            createdAt: createdAt,
            isAnonymous: request.tags.contains { $0.first == "anon" }
        )
    }

    /// Validates the receipt as NIP-57 Appendix F requires, and returns the zap it proves.
    ///
    /// On top of ``validateWithoutProvider()``: the receipt has to be signed by the key the recipient's Lightning
    /// service announced as its `nostrPubkey` (``LNURLPayInfo/nostrPubkey``).
    ///
    /// - Parameters:
    ///   - expectedProviderPubkey: The recipient's service's `nostrPubkey`.
    ///   - expectedLNURL: The recipient's LNURL in bech32 form. When given, a request that
    ///     names another one is refused.
    func validate(
        expectedProviderPubkey: PublicKey,
        expectedLNURL: String? = nil
    ) throws(ZapReceiptError) -> Zap {
        guard providerPubkey.lowercased() == expectedProviderPubkey.lowercased() else {
            throw .wrongProvider
        }
        let zap = try validateWithoutProvider()

        if let expectedLNURL,
           let request = try? parseZapRequest(),
           let named = request.tags.first(where: { $0.count >= 2 && $0[0] == "lnurl" })?[1],
           named.lowercased() != expectedLNURL.lowercased() {
            throw .lnurlMismatch
        }
        return zap
    }
}

// MARK: - Lightning Address

/// Utilities for working with Lightning addresses and LNURL
public struct LightningAddress: Sendable {
    /// Splits a Lightning address (`alice@example.com`, LUD-16) into its name and domain,
    /// both in lower case.
    ///
    /// - Returns: nil unless the text is one name of the characters LUD-16 allows
    ///   (`a-z 0-9 - _ .`, and `+` for a tag), one `@`, and a host name.
    public static func parse(_ address: String) -> (name: String, domain: String)? {
        let parts = address
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let name = String(parts[0])
        let domain = String(parts[1])
        guard !name.isEmpty, name.utf8.allSatisfy(isNameCharacter), isHostName(domain) else { return nil }
        return (name, domain)
    }

    private static func isNameCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "+"):
            true
        default:
            false
        }
    }

    /// A host name, optionally with a port.
    private static func isHostName(_ text: String) -> Bool {
        let hostAndPort = text.split(separator: ":", omittingEmptySubsequences: false)
        guard let host = hostAndPort.first, hostAndPort.count <= 2 else { return false }
        if hostAndPort.count == 2 {
            guard let port = Int(hostAndPort[1]), (1...65_535).contains(port) else { return false }
        }
        return Validation.isHostName(host)
    }
    
    /// The LNURL-pay address a Lightning address stands for.
    ///
    /// The name is misleading — this is the address of the service's description, not of its
    /// callback — and so is kept only for existing callers.
    @available(*, deprecated, renamed: "payRequestURL(for:)")
    public static func getLNURLCallback(for address: String) -> URL? {
        try? payRequestURL(for: address)
    }
    
    /// Extract Lightning address from a user's metadata
    public static func fromMetadata(_ metadata: [String: Any]) -> String? {
        // Look for lightning address in various fields
        if let lud16 = metadata["lud16"] as? String {
            return lud16
        }
        
        // Check lud06 (LNURL)
        if let lud06 = metadata["lud06"] as? String,
           lud06.lowercased().starts(with: "lnurl") {
            // This is an encoded LNURL, not a Lightning address
            return nil
        }
        
        return nil
    }
}

// MARK: - CoreNostr Extensions

public extension CoreNostr {
    /// Create a zap request event
    static func createZapRequest(
        _ zapRequest: ZapRequest,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            kind: EventKind.zapRequest.rawValue,
            tags: zapRequest.toTags(),
            content: zapRequest.content
        )
        
        return try keyPair.signEvent(event)
    }
    
    /// Create a zap request for a user
    static func createZapRequestForUser(
        recipientPubkey: String,
        amount: Int64,
        relays: [String],
        comment: String = "",
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let zapRequest = ZapRequest(
            amount: amount,
            recipientPubkey: recipientPubkey,
            relays: relays,
            content: comment
        )
        
        return try createZapRequest(zapRequest, keyPair: keyPair)
    }
    
    /// Create a zap request for an event
    static func createZapRequestForEvent(
        eventId: String,
        eventAuthorPubkey: String,
        amount: Int64,
        relays: [String],
        comment: String = "",
        keyPair: KeyPair
    ) throws -> NostrEvent {
        let zapRequest = ZapRequest(
            amount: amount,
            recipientPubkey: eventAuthorPubkey,
            relays: relays,
            eventId: eventId,
            content: comment
        )
        
        return try createZapRequest(zapRequest, keyPair: keyPair)
    }
}

// MARK: - NostrEvent Extensions

public extension NostrEvent {
    /// Check if this is a zap request
    var isZapRequest: Bool {
        kind == EventKind.zapRequest.rawValue
    }
    
    /// Check if this is a zap receipt
    var isZapReceipt: Bool {
        kind == EventKind.zapReceipt.rawValue
    }
    
    /// Reads what a zap request (kind 9734) asks for.
    ///
    /// - Returns: nil unless the event is a zap request with a recipient and at least one
    ///   relay for the receipt. An `amount` tag is optional; one that is not a number above
    ///   zero is read as no amount.
    func parseZapRequest() -> ZapRequest? {
        guard isZapRequest else { return nil }

        func value(of name: String) -> String? {
            tags.first { $0.count >= 2 && $0[0] == name }?[1]
        }

        guard let relaysTag = tags.first(where: { $0.count >= 2 && $0[0] == "relays" }),
              let recipientPubkey = value(of: "p") else {
            return nil
        }

        return ZapRequest(
            amount: value(of: "amount").flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil },
            recipientPubkey: recipientPubkey,
            relays: Array(relaysTag.dropFirst()),
            eventId: value(of: "e"),
            eventCoordinate: value(of: "a"),
            content: content,
            lnurl: value(of: "lnurl"),
            eventKind: value(of: "k").flatMap { Int($0) }
        )
    }
    
    /// Parse zap receipt from this event
    func parseZapReceipt() -> ZapReceipt? {
        guard isZapReceipt else { return nil }
        return ZapReceipt(from: self)
    }
    
    /// The amount of a zap receipt in millisatoshis, taken from its **invoice** once the
    /// receipt has passed ``ZapReceipt/validateWithoutProvider()``; nil for anything else.
    ///
    /// The receipt's service is not checked here. See ``ZapReceipt/validateWithoutProvider()``
    /// for what that means.
    var zapAmount: Int64? {
        (try? parseZapReceipt()?.validateWithoutProvider())?.amountMillisats
    }
}

// MARK: - Zap Splits

/// One receiver of a zap on an event that names its own receivers (NIP-57 Appendix G).
public struct ZapSplit: Sendable, Hashable {
    /// Who receives this part.
    public let pubkey: PublicKey
    /// Where the receiver's profile can be found, when the tag says.
    public let relay: String?
    /// The receiver's part of the whole, between 0 and 1. The shares of an event add up to 1.
    public let share: Double

    public init(pubkey: PublicKey, relay: String?, share: Double) {
        self.pubkey = pubkey
        self.relay = relay
        self.share = share
    }

    /// Divides an amount among receivers by their shares.
    ///
    /// Every part is a whole number of satoshis — Lightning services refuse anything finer —
    /// and the parts never add up to more than `totalMillisats`. Receivers whose part would
    /// be nothing are left out.
    public static func amounts(
        for totalMillisats: Int64,
        among splits: [ZapSplit]
    ) -> [(split: ZapSplit, amountMillisats: Int64)] {
        guard totalMillisats > 0 else { return [] }
        return splits.compactMap { split in
            let sats = (Double(totalMillisats) * split.share / 1_000).rounded(.down)
            guard sats >= 1, let amount = Int64(exactly: sats * 1_000) else { return nil }
            return (split, amount)
        }
    }
}

public extension NostrEvent {
    /// Who a zap on this event should go to, when the event says so itself with `zap` tags
    /// (NIP-57 Appendix G); empty when the zap goes to the author.
    ///
    /// Without weights the receivers share equally. Once any receiver has a weight, those
    /// without one receive nothing and are left out.
    var zapSplits: [ZapSplit] {
        var seen = Set<String>()
        let receivers: [(pubkey: String, relay: String?, weight: Double?)] = tags.compactMap { tag in
            guard tag.count >= 2, tag[0] == "zap", Validation.isValidPublicKey(tag[1]),
                  seen.insert(tag[1].lowercased()).inserted else {
                return nil
            }
            let relay = tag.count > 2 && Validation.isValidRelayURL(tag[2]) ? tag[2] : nil
            let weight = tag.count > 3 ? Double(tag[3]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } : nil
            return (tag[1].lowercased(), relay, weight)
        }
        guard !receivers.isEmpty else { return [] }

        guard receivers.contains(where: { $0.weight != nil }) else {
            let share = 1 / Double(receivers.count)
            return receivers.map { ZapSplit(pubkey: $0.pubkey, relay: $0.relay, share: share) }
        }

        let total = receivers.reduce(0) { $0 + ($1.weight ?? 0) }
        guard total > 0, total.isFinite else { return [] }
        return receivers.compactMap { receiver in
            guard let weight = receiver.weight, weight > 0 else { return nil }
            return ZapSplit(pubkey: receiver.pubkey, relay: receiver.relay, share: weight / total)
        }
    }
}

// MARK: - Zap Statistics

/// Helper for calculating zap statistics
///
/// Every function counts only receipts that pass ``ZapReceipt/validateWithoutProvider()``. Which Lightning
/// service may issue receipts for whom is not known here: pass receipts that were already
/// matched to their recipient's service (``ZapReceipt/validate(expectedProviderPubkey:expectedLNURL:)``)
/// when the numbers have to be trusted.
public struct ZapStats: Sendable {
    /// The zaps among `receipts` that hold up, each once: a receipt that arrives twice, or a
    /// second receipt for a zap request already seen, is not a second zap.
    public static func zaps(in receipts: [NostrEvent]) -> [Zap] {
        var receiptIDs = Set<EventID>()
        var requestIDs = Set<EventID>()
        return receipts.compactMap { receipt in
            guard receiptIDs.insert(receipt.id).inserted,
                  let zap = try? receipt.parseZapReceipt()?.validateWithoutProvider(),
                  requestIDs.insert(zap.requestID).inserted else {
                return nil
            }
            return zap
        }
    }

    /// Calculate total zaps for an event
    public static func totalZapsForEvent(_ eventId: String, from receipts: [NostrEvent]) -> (count: Int, totalAmount: Int64) {
        let eventZaps = zaps(in: receipts).filter { $0.eventID == eventId.lowercased() }
        return (eventZaps.count, total(of: eventZaps.map(\.amountMillisats)))
    }
    
    /// Calculate total zaps for a user
    public static func totalZapsForUser(_ pubkey: String, from receipts: [NostrEvent]) -> (count: Int, totalAmount: Int64) {
        let userZaps = zaps(in: receipts).filter { $0.recipientPubkey == pubkey.lowercased() }
        return (userZaps.count, total(of: userZaps.map(\.amountMillisats)))
    }
    
    /// Adds up amounts read from zap receipts.
    ///
    /// An amount that is not above zero is not counted, and a total too large
    /// for an `Int64` stops at the largest one instead of trapping.
    static func total(of amounts: some Sequence<Int64>) -> Int64 {
        amounts.reduce(0) { total, amount in
            guard amount > 0 else { return total }
            let (sum, overflowed) = total.addingReportingOverflow(amount)
            return overflowed ? .max : sum
        }
    }
    
    /// Get top zappers for an event or user
    public static func topZappers(from receipts: [NostrEvent], limit: Int = 10) -> [(pubkey: String, totalAmount: Int64)] {
        var zapperTotals: [String: Int64] = [:]
        
        for zap in zaps(in: receipts) {
            zapperTotals[zap.senderPubkey] = total(of: [zapperTotals[zap.senderPubkey] ?? 0, zap.amountMillisats])
        }
        
        return zapperTotals
            .filter { $0.value > 0 }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(max(0, limit))
            .map { ($0.key, $0.value) }
    }
}

// MARK: - Filter Extensions

public extension Filter {
    /// Create a filter for zap receipts
    ///
    /// - Parameters:
    ///   - eventId: The event that was zapped.
    ///   - recipient: The public key that was zapped.
    ///   - sender: The zapper. Receipts carry the sender in an upper-case `P` tag,
    ///     which services have only been writing since late 2023 — older zaps will not match.
    ///   - since: The earliest time a receipt may be dated.
    ///   - until: The latest time a receipt may be dated.
    ///   - limit: The most receipts a relay is to send of those it has stored.
    static func zapReceipts(
        for eventId: String? = nil,
        recipient: String? = nil,
        sender: String? = nil,
        since: Date? = nil,
        until: Date? = nil,
        limit: Int? = nil
    ) -> Filter {
        Filter(
            kinds: [EventKind.zapReceipt.rawValue],
            since: since,
            until: until,
            limit: limit,
            e: eventId.map { [$0] },
            p: recipient.map { [$0] },
            tags: sender.map { ["P": [$0]] }
        )
    }
}
