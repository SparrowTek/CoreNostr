//
//  LNURL.swift
//  CoreNostr
//
//  The parts of LNURL-pay (LUD-01, LUD-06, LUD-12, LUD-16) a zap goes through:
//  where a Lightning address points, what its service answers, and how an
//  invoice is asked for. No networking: the caller fetches, these types say
//  what to fetch and read what came back.
//

import Foundation

/// The bech32 form of an LNURL (`lnurl1…`), as NIP-57 wants it in a zap request's `lnurl` tag.
public enum LNURL {
    /// The human-readable part of an encoded LNURL.
    public static let prefix = "lnurl"

    /// Encodes a service address as `lnurl1…`.
    public static func encode(_ url: URL) throws -> String {
        try Bech32.encode(hrp: prefix, data: Data(url.absoluteString.utf8))
    }

    /// Decodes `lnurl1…` (either case, with or without `lightning:` in front) to the address it holds.
    ///
    /// - Throws: ``LNURLError/invalidLNURL`` when the string is not an LNURL, or holds something
    ///   other than an `https` address (plain `http` is allowed for `.onion` hosts only, LUD-01).
    public static func decode(_ lnurl: String) throws(LNURLError) -> URL {
        var text = lnurl.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = text.firstIndex(of: ":"), text[..<colon].lowercased() == "lightning" {
            text = String(text[text.index(after: colon)...])
        }

        guard let decoded = try? Bech32.decode(text),
              decoded.hrp == prefix,
              let address = String(data: decoded.data, encoding: .utf8),
              let url = URL(string: address),
              isAcceptable(url) else {
            throw .invalidLNURL
        }
        return url
    }

    /// Whether a service address may be contacted: `https`, or `http` on an onion host.
    static func isAcceptable(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https": return true
        case "http": return host.lowercased().hasSuffix(".onion")
        default: return false
        }
    }
}

/// Why an LNURL step failed.
public enum LNURLError: Error, Sendable, Equatable, LocalizedError {
    /// Not an `lnurl1…` string, or not one that holds a usable address.
    case invalidLNURL
    /// Not a Lightning address (`name@domain`).
    case invalidLightningAddress
    /// The service's answer is not what LNURL-pay describes.
    case invalidResponse
    /// The service answered with an error of its own; the text is the service's.
    case service(reason: String)
    /// The amount is outside what the service accepts.
    case amountOutOfRange(minimumMillisats: Int64, maximumMillisats: Int64)
    /// The comment is longer than the service accepts.
    case commentTooLong(limit: Int)
    /// The invoice the service returned is not for the amount asked.
    case invoiceAmountMismatch(expectedMillisats: Int64, actualMillisats: Int64?)
    /// The event handed over as a zap request is not one (kind 9734).
    case notAZapRequest

    public var errorDescription: String? {
        switch self {
        case .invalidLNURL:
            "This is not a valid LNURL."
        case .invalidLightningAddress:
            "This is not a valid Lightning address."
        case .invalidResponse:
            "The Lightning service gave an answer that cannot be read."
        case .service(let reason):
            reason.isEmpty ? "The Lightning service refused the request." : reason
        case .amountOutOfRange(let minimum, let maximum):
            "The amount must be between \(minimum / 1_000) and \(maximum / 1_000) sats."
        case .commentTooLong(let limit):
            "The comment can be at most \(limit) characters."
        case .invoiceAmountMismatch:
            "The invoice is not for the amount that was asked for."
        case .notAZapRequest:
            "The event is not a zap request."
        }
    }
}

/// What an LNURL-pay service says about itself (the answer to the first request, LUD-06),
/// with the two fields NIP-57 adds.
public struct LNURLPayInfo: Sendable, Equatable, Decodable {
    /// Where an invoice is asked for.
    public let callback: URL
    /// The smallest amount the service takes, in millisatoshis.
    public let minSendable: Int64
    /// The largest amount the service takes, in millisatoshis.
    public let maxSendable: Int64
    /// The service's metadata, a JSON array kept as the string it arrived as.
    public let metadata: String
    /// How many characters of comment the service takes with a payment; 0 when none (LUD-12).
    public let commentAllowed: Int
    /// Whether the service issues zap receipts (NIP-57).
    public let allowsNostr: Bool
    /// The key the service signs zap receipts with (NIP-57); nil unless it is a valid public key.
    public let nostrPubkey: PublicKey?

    /// Whether a payment through this service can be a zap: it says so, and names the key
    /// its receipts will be signed with.
    public var supportsZaps: Bool {
        allowsNostr && nostrPubkey != nil
    }

    public init(
        callback: URL,
        minSendable: Int64,
        maxSendable: Int64,
        metadata: String = "[]",
        commentAllowed: Int = 0,
        allowsNostr: Bool = false,
        nostrPubkey: PublicKey? = nil
    ) {
        self.callback = callback
        self.minSendable = minSendable
        self.maxSendable = maxSendable
        self.metadata = metadata
        self.commentAllowed = max(0, commentAllowed)
        self.allowsNostr = allowsNostr
        self.nostrPubkey = nostrPubkey.flatMap { Validation.isValidPublicKey($0) ? $0.lowercased() : nil }
    }

    /// Reads a service's answer.
    ///
    /// - Throws: ``LNURLError/service(reason:)`` when the service answered with an error,
    ///   ``LNURLError/invalidResponse`` when the answer is not an LNURL-pay description.
    public static func decode(from data: Data) throws(LNURLError) -> LNURLPayInfo {
        if let failure = try? JSONDecoder().decode(ServiceFailure.self, from: data), failure.isError {
            throw .service(reason: failure.reason ?? "")
        }
        guard let info = try? JSONDecoder().decode(LNURLPayInfo.self, from: data) else {
            throw .invalidResponse
        }
        return info
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        if let tag = try container.decodeIfPresent(String.self, forKey: .tag), tag != "payRequest" {
            throw DecodingError.dataCorruptedError(forKey: .tag, in: container, debugDescription: "Not a pay request")
        }

        let callbackText = try container.decode(String.self, forKey: .callback)
        guard let callback = URL(string: callbackText), LNURL.isAcceptable(callback) else {
            throw DecodingError.dataCorruptedError(forKey: .callback, in: container, debugDescription: "Unusable callback")
        }

        let minimum = try Self.amount(in: container, forKey: .minSendable)
        let maximum = try Self.amount(in: container, forKey: .maxSendable)
        guard minimum > 0, maximum >= minimum else {
            throw DecodingError.dataCorruptedError(forKey: .minSendable, in: container, debugDescription: "Unusable limits")
        }

        self.init(
            callback: callback,
            minSendable: minimum,
            maxSendable: maximum,
            metadata: (try? container.decodeIfPresent(String.self, forKey: .metadata)) ?? "[]",
            commentAllowed: (try? container.decodeIfPresent(Int.self, forKey: .commentAllowed)) ?? 0,
            allowsNostr: (try? container.decodeIfPresent(Bool.self, forKey: .allowsNostr)) ?? false,
            nostrPubkey: try? container.decodeIfPresent(String.self, forKey: .nostrPubkey)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case tag, callback, minSendable, maxSendable, metadata, commentAllowed, allowsNostr, nostrPubkey
    }

    /// Services write amounts as whole numbers, as numbers with a zero fraction, and as strings.
    private static func amount(
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> Int64 {
        if let whole = try? container.decode(Int64.self, forKey: key) {
            return whole
        }
        if let number = try? container.decode(Double.self, forKey: key), let whole = Int64(exactly: number) {
            return whole
        }
        if let text = try? container.decode(String.self, forKey: key), let whole = Int64(text) {
            return whole
        }
        throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Not a whole amount")
    }

    // MARK: - Asking for an invoice

    /// Checks an amount and a comment against what the service accepts.
    public func validate(amountMillisats: Int64, comment: String = "") throws(LNURLError) {
        guard (minSendable...maxSendable).contains(amountMillisats) else {
            throw .amountOutOfRange(minimumMillisats: minSendable, maximumMillisats: maxSendable)
        }
        guard comment.count <= commentAllowed || comment.isEmpty else {
            throw .commentTooLong(limit: commentAllowed)
        }
    }

    /// The address to request an invoice from (LUD-06, and NIP-57 Appendix B for a zap).
    ///
    /// Every value is percent-encoded down to unreserved characters. That matters for the
    /// zap request: a service that decodes a query the form way reads a bare `+` as a
    /// space, and a zap request altered by one character no longer verifies.
    ///
    /// - Parameters:
    ///   - amountMillisats: The amount to pay.
    ///   - zapRequest: The signed kind 9734 event, for a zap; nil for a plain payment.
    ///   - lnurl: The recipient's `lnurl1…`, sent along with a zap request.
    ///   - comment: A comment for a plain payment (LUD-12). A zap's comment is the zap
    ///     request's content; it is not sent twice.
    public func invoiceRequestURL(
        amountMillisats: Int64,
        zapRequest: NostrEvent? = nil,
        lnurl: String? = nil,
        comment: String = ""
    ) throws(LNURLError) -> URL {
        try validate(amountMillisats: amountMillisats, comment: zapRequest == nil ? comment : "")

        var parameters = [("amount", String(amountMillisats))]
        if let zapRequest {
            guard zapRequest.kind == EventKind.zapRequest.rawValue, let json = zapRequest.jsonString else {
                throw .notAZapRequest
            }
            parameters.append(("nostr", json))
            if let lnurl {
                parameters.append(("lnurl", lnurl))
            }
        } else if !comment.isEmpty {
            parameters.append(("comment", comment))
        }

        // The callback may bring a query of its own; a fragment means nothing to a server.
        guard var components = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
            throw .invalidResponse
        }
        components.fragment = nil
        guard var address = components.string else { throw .invalidResponse }

        for (index, parameter) in parameters.enumerated() {
            guard let value = parameter.1.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else {
                throw .invalidResponse
            }
            let isFirst = index == 0 && components.percentEncodedQuery == nil
            address += "\(isFirst ? "?" : "&")\(parameter.0)=\(value)"
        }

        guard let url = URL(string: address) else { throw .invalidResponse }
        return url
    }

    /// RFC 3986 "unreserved": the characters that mean only themselves anywhere in an address.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}

/// The service's answer to an invoice request (LUD-06).
public struct LNURLPayInvoice: Sendable, Equatable {
    /// The invoice to pay.
    public let invoice: Bolt11Invoice

    /// Reads the answer and makes sure the invoice is for the amount that was asked.
    ///
    /// A service — or anything between it and the app — could answer with an invoice for
    /// more. Nothing may be paid before this check.
    ///
    /// - Throws: ``LNURLError/service(reason:)`` for an error answer, ``LNURLError/invalidResponse``
    ///   when there is no readable invoice, ``LNURLError/invoiceAmountMismatch(expectedMillisats:actualMillisats:)``
    ///   when the invoice is for a different amount or for none.
    public static func decode(
        from data: Data,
        expectingMillisats amountMillisats: Int64
    ) throws(LNURLError) -> LNURLPayInvoice {
        if let failure = try? JSONDecoder().decode(ServiceFailure.self, from: data), failure.isError {
            throw .service(reason: failure.reason ?? "")
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let invoice = try? Bolt11Invoice(answer.pr) else {
            throw .invalidResponse
        }
        guard invoice.amountMillisats == amountMillisats else {
            throw .invoiceAmountMismatch(expectedMillisats: amountMillisats, actualMillisats: invoice.amountMillisats)
        }
        return LNURLPayInvoice(invoice: invoice)
    }

    private struct Answer: Decodable {
        let pr: String
    }
}

/// `{"status": "ERROR", "reason": "…"}` — how every LNURL endpoint reports a failure.
private struct ServiceFailure: Decodable {
    let status: String?
    let reason: String?

    var isError: Bool {
        status?.uppercased() == "ERROR"
    }
}

// MARK: - Lightning addresses

public extension LightningAddress {
    /// The LNURL-pay address a Lightning address stands for (LUD-16):
    /// `https://<domain>/.well-known/lnurlp/<name>`, or `http://` for an onion host.
    ///
    /// - Throws: ``LNURLError/invalidLightningAddress`` when the text is not `name@domain`.
    static func payRequestURL(for address: String) throws(LNURLError) -> URL {
        guard let (name, domain) = parse(address) else { throw .invalidLightningAddress }

        // `parse` allows a port after the host, and nothing else with a colon in it.
        let hostAndPort = domain.split(separator: ":", maxSplits: 1)
        guard let host = hostAndPort.first.map(String.init) else { throw .invalidLightningAddress }

        var components = URLComponents()
        components.scheme = host.hasSuffix(".onion") ? "http" : "https"
        components.host = host
        components.port = hostAndPort.count == 2 ? Int(hostAndPort[1]) : nil
        components.path = "/.well-known/lnurlp/\(name)"
        guard let url = components.url, LNURL.isAcceptable(url) else { throw .invalidLightningAddress }
        return url
    }

    /// The LNURL-pay address of a profile: its Lightning address (`lud16`) when it has a
    /// usable one, otherwise its encoded LNURL (`lud06`).
    static func payRequestURL(lud16: String?, lud06: String?) -> URL? {
        if let lud16, let url = try? payRequestURL(for: lud16) {
            return url
        }
        if let lud06, let url = try? LNURL.decode(lud06) {
            return url
        }
        return nil
    }
}
