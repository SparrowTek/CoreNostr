import Foundation

/// NIP-11: Relay Information Document
/// https://github.com/nostr-protocol/nips/blob/master/11.md
/// 
/// Data models for relay metadata. The actual fetching is done by platform-specific code.
///
/// A relay's document is read for what is usable in it. Relays are written by many
/// hands: a member of another shape than NIP-11 describes counts as missing, and an odd
/// entry in a list is passed over, rather than making everything else the relay says
/// about itself unreadable. Only what is no JSON object at all is no document.

/// Relay information document structure
public struct RelayInformation: Codable, Sendable {
    /// Relay name
    public let name: String?
    
    /// Relay description  
    public let description: String?
    
    /// Administrative contact pubkey
    public let pubkey: String?
    
    /// Administrative contact URI
    public let contact: String?
    
    /// List of NIP numbers supported by the relay
    public let supportedNips: [Int]?
    
    /// Relay software name
    public let software: String?
    
    /// Relay software version
    public let version: String?
    
    /// Relay limitations
    public let limitation: RelayLimitation?
    
    /// Event retention policies
    public let retentionPolicy: [RetentionPolicy]?
    
    /// Countries where the relay is operating
    public let relayCountries: [String]?
    
    /// Language tags preferred by the relay
    public let languageTags: [String]?
    
    /// Arbitrary tags for the relay
    public let tags: [String]?
    
    /// Posting policy URL
    public let postingPolicy: String?
    
    /// URL for relay payments
    public let paymentsUrl: String?
    
    /// Fee structure
    public let fees: RelayFees?
    
    /// Icon URL
    public let icon: String?
    
    /// Banner image URL
    public let banner: String?
    
    /// Link to the relay's privacy policy
    public let privacyPolicy: String?
    
    /// Link to the relay's terms of service
    public let termsOfService: String?
    
    private enum CodingKeys: String, CodingKey {
        case name, description, pubkey, contact
        case supportedNips = "supported_nips"
        case software, version, limitation
        case retentionPolicy = "retention"
        case relayCountries = "relay_countries"
        case languageTags = "language_tags"
        case tags
        case postingPolicy = "posting_policy"
        case paymentsUrl = "payments_url"
        case fees, icon, banner
        case privacyPolicy = "privacy_policy"
        case termsOfService = "terms_of_service"
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = container.lenient(.name)
        description = container.lenient(.description)
        pubkey = container.lenient(.pubkey)
        contact = container.lenient(.contact)
        // Some relays write the numbers as text.
        supportedNips = container.lenientList(.supportedNips, of: NIPNumber.self)?.map(\.value)
        software = container.lenient(.software)
        version = container.lenient(.version)
        limitation = container.lenient(.limitation)
        retentionPolicy = container.lenientList(.retentionPolicy)
        relayCountries = container.lenientList(.relayCountries)
        languageTags = container.lenientList(.languageTags)
        tags = container.lenientList(.tags)
        postingPolicy = container.lenient(.postingPolicy)
        paymentsUrl = container.lenient(.paymentsUrl)
        fees = container.lenient(.fees)
        icon = container.lenient(.icon)
        banner = container.lenient(.banner)
        privacyPolicy = container.lenient(.privacyPolicy)
        termsOfService = container.lenient(.termsOfService)
    }
    
    /// The number of a NIP, as a number or as text holding one.
    private struct NIPNumber: Decodable {
        let value: Int
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) {
                value = number
            } else if let number = Int(try container.decode(String.self)) {
                value = number
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not the number of a NIP")
            }
        }
    }
    
    public init(
        name: String? = nil,
        description: String? = nil,
        pubkey: String? = nil,
        contact: String? = nil,
        supportedNips: [Int]? = nil,
        software: String? = nil,
        version: String? = nil,
        limitation: RelayLimitation? = nil,
        retentionPolicy: [RetentionPolicy]? = nil,
        relayCountries: [String]? = nil,
        languageTags: [String]? = nil,
        tags: [String]? = nil,
        postingPolicy: String? = nil,
        paymentsUrl: String? = nil,
        fees: RelayFees? = nil,
        icon: String? = nil,
        banner: String? = nil,
        privacyPolicy: String? = nil,
        termsOfService: String? = nil
    ) {
        self.name = name
        self.description = description
        self.pubkey = pubkey
        self.contact = contact
        self.supportedNips = supportedNips
        self.software = software
        self.version = version
        self.limitation = limitation
        self.retentionPolicy = retentionPolicy
        self.relayCountries = relayCountries
        self.languageTags = languageTags
        self.tags = tags
        self.postingPolicy = postingPolicy
        self.paymentsUrl = paymentsUrl
        self.fees = fees
        self.icon = icon
        self.banner = banner
        self.privacyPolicy = privacyPolicy
        self.termsOfService = termsOfService
    }
}

/// Relay limitations structure
public struct RelayLimitation: Codable, Sendable {
    /// Maximum message length accepted
    public let maxMessageLength: Int?
    
    /// Maximum number of subscriptions per connection
    public let maxSubscriptions: Int?
    
    /// Maximum number of filters per subscription
    public let maxFilters: Int?
    
    /// Maximum limit value for queries
    public let maxLimit: Int?
    
    /// Maximum subscription ID length
    public let maxSubidLength: Int?
    
    /// Maximum number of tags in an event
    public let maxEventTags: Int?
    
    /// Maximum content length
    public let maxContentLength: Int?
    
    /// Minimum proof-of-work difficulty required
    public let minPowDifficulty: Int?
    
    /// Whether authentication is required
    public let authRequired: Bool?
    
    /// Whether payment is required
    public let paymentRequired: Bool?
    
    /// Whether the relay restricts writing
    public let restrictedWrites: Bool?
    
    /// Minimum timestamp for events
    public let createdAtLowerLimit: Int?
    
    /// Maximum timestamp for events
    public let createdAtUpperLimit: Int?
    
    /// How many events the relay returns for a filter that sets no `limit`
    public let defaultLimit: Int?
    
    private enum CodingKeys: String, CodingKey {
        case maxMessageLength = "max_message_length"
        case maxSubscriptions = "max_subscriptions"
        case maxFilters = "max_filters"
        case maxLimit = "max_limit"
        case maxSubidLength = "max_subid_length"
        case maxEventTags = "max_event_tags"
        case maxContentLength = "max_content_length"
        case minPowDifficulty = "min_pow_difficulty"
        case authRequired = "auth_required"
        case paymentRequired = "payment_required"
        case restrictedWrites = "restricted_writes"
        case createdAtLowerLimit = "created_at_lower_limit"
        case createdAtUpperLimit = "created_at_upper_limit"
        case defaultLimit = "default_limit"
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        maxMessageLength = container.lenientInteger(.maxMessageLength)
        maxSubscriptions = container.lenientInteger(.maxSubscriptions)
        maxFilters = container.lenientInteger(.maxFilters)
        maxLimit = container.lenientInteger(.maxLimit)
        maxSubidLength = container.lenientInteger(.maxSubidLength)
        maxEventTags = container.lenientInteger(.maxEventTags)
        maxContentLength = container.lenientInteger(.maxContentLength)
        minPowDifficulty = container.lenientInteger(.minPowDifficulty)
        authRequired = container.lenient(.authRequired)
        paymentRequired = container.lenient(.paymentRequired)
        restrictedWrites = container.lenient(.restrictedWrites)
        createdAtLowerLimit = container.lenientInteger(.createdAtLowerLimit)
        createdAtUpperLimit = container.lenientInteger(.createdAtUpperLimit)
        defaultLimit = container.lenientInteger(.defaultLimit)
    }
    
    public init(
        maxMessageLength: Int? = nil,
        maxSubscriptions: Int? = nil,
        maxFilters: Int? = nil,
        maxLimit: Int? = nil,
        maxSubidLength: Int? = nil,
        maxEventTags: Int? = nil,
        maxContentLength: Int? = nil,
        minPowDifficulty: Int? = nil,
        authRequired: Bool? = nil,
        paymentRequired: Bool? = nil,
        restrictedWrites: Bool? = nil,
        createdAtLowerLimit: Int? = nil,
        createdAtUpperLimit: Int? = nil,
        defaultLimit: Int? = nil
    ) {
        self.maxMessageLength = maxMessageLength
        self.maxSubscriptions = maxSubscriptions
        self.maxFilters = maxFilters
        self.maxLimit = maxLimit
        self.maxSubidLength = maxSubidLength
        self.maxEventTags = maxEventTags
        self.maxContentLength = maxContentLength
        self.minPowDifficulty = minPowDifficulty
        self.authRequired = authRequired
        self.paymentRequired = paymentRequired
        self.restrictedWrites = restrictedWrites
        self.createdAtLowerLimit = createdAtLowerLimit
        self.createdAtUpperLimit = createdAtUpperLimit
        self.defaultLimit = defaultLimit
    }
}

/// Retention policy for events
public struct RetentionPolicy: Codable, Sendable {
    /// Time period in seconds
    public let time: Int?
    
    /// Number of events to retain
    public let count: Int?
    
    /// Event kinds this policy applies to, as far as they are named one by
    /// one. See also ``kindRanges``.
    public let kinds: [Int]?
    
    /// Ranges of event kinds this policy applies to, both ends included. A
    /// relay information document lists them among the kinds, as pairs:
    /// `"kinds": [0, 1, [5, 7], [40, 49]]`.
    public let kindRanges: [ClosedRange<Int>]?
    
    public init(time: Int? = nil, count: Int? = nil, kinds: [Int]? = nil, kindRanges: [ClosedRange<Int>]? = nil) {
        self.time = time
        self.count = count
        self.kinds = kinds
        self.kindRanges = kindRanges
    }
    
    /// Whether the policy applies to events of `kind`. A policy that names
    /// no kinds applies to all of them.
    public func applies(toKind kind: Int) -> Bool {
        guard kinds != nil || kindRanges != nil else { return true }
        return kinds?.contains(kind) == true || kindRanges?.contains { $0.contains(kind) } == true
    }
    
    private enum CodingKeys: String, CodingKey {
        case time, count, kinds
    }
    
    /// A kind, or a range of kinds written as its two ends.
    private enum KindEntry: Decodable {
        case kind(Int)
        case range(ClosedRange<Int>)
        case unreadable
        
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let kind = try? container.decode(Int.self) {
                self = .kind(kind)
            } else if let ends = try? container.decode([Int].self), ends.count == 2, ends[0] <= ends[1] {
                self = .range(ends[0]...ends[1])
            } else {
                // Something this version has no reading of. It is passed
                // over: one odd entry is no reason to know nothing about
                // the relay at all.
                self = .unreadable
            }
        }
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try? container.decodeIfPresent(Int.self, forKey: .time)
        count = try? container.decodeIfPresent(Int.self, forKey: .count)
        
        guard let entries = try? container.decodeIfPresent([KindEntry].self, forKey: .kinds) else {
            kinds = nil
            kindRanges = nil
            return
        }
        
        var kinds: [Int] = []
        var ranges: [ClosedRange<Int>] = []
        for entry in entries {
            switch entry {
            case .kind(let kind): kinds.append(kind)
            case .range(let range): ranges.append(range)
            case .unreadable: break
            }
        }
        self.kinds = kinds
        self.kindRanges = ranges.isEmpty ? nil : ranges
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(time, forKey: .time)
        try container.encodeIfPresent(count, forKey: .count)
        
        guard kinds != nil || kindRanges != nil else { return }
        var entries = container.nestedUnkeyedContainer(forKey: .kinds)
        for kind in kinds ?? [] {
            try entries.encode(kind)
        }
        for range in kindRanges ?? [] {
            try entries.encode([range.lowerBound, range.upperBound])
        }
    }
}

/// Fee structure for relay services
public struct RelayFees: Codable, Sendable {
    /// Admission fees
    public let admission: [RelayFee]?
    
    /// Subscription fees
    public let subscription: [RelayFee]?
    
    /// Publication fees
    public let publication: [RelayFee]?
    
    public init(
        admission: [RelayFee]? = nil,
        subscription: [RelayFee]? = nil,
        publication: [RelayFee]? = nil
    ) {
        self.admission = admission
        self.subscription = subscription
        self.publication = publication
    }
    
    private enum CodingKeys: String, CodingKey {
        case admission, subscription, publication
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        admission = container.lenientList(.admission)
        subscription = container.lenientList(.subscription)
        publication = container.lenientList(.publication)
    }
}

/// Individual fee structure
public struct RelayFee: Codable, Sendable {
    /// Fee amount
    public let amount: Int
    
    /// Currency unit (e.g., "msats")
    public let unit: String
    
    /// Time period in seconds
    public let period: Int?
    
    /// Event kinds this fee applies to
    public let kinds: [Int]?
    
    public init(amount: Int, unit: String, period: Int? = nil, kinds: [Int]? = nil) {
        self.amount = amount
        self.unit = unit
        self.period = period
        self.kinds = kinds
    }
    
    private enum CodingKeys: String, CodingKey {
        case amount, unit, period, kinds
    }
    
    /// A fee has an amount and a unit; without either it says nothing and is no fee.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let amount = container.lenientInteger(.amount) else {
            throw DecodingError.dataCorruptedError(forKey: .amount, in: container, debugDescription: "A fee without an amount")
        }
        self.amount = amount
        unit = try container.decode(String.self, forKey: .unit)
        period = container.lenientInteger(.period)
        kinds = container.lenientList(.kinds)
    }
}

/// Helper extensions for working with relay information
public extension RelayInformation {
    /// Check if the relay supports a specific NIP
    func supports(nip: Int) -> Bool {
        supportedNips?.contains(nip) ?? false
    }
    
    /// Check if the relay has any limitations
    var hasLimitations: Bool {
        limitation != nil
    }
    
    /// Check if the relay requires authentication
    var requiresAuth: Bool {
        limitation?.authRequired ?? false
    }
    
    /// Check if the relay requires payment
    var requiresPayment: Bool {
        limitation?.paymentRequired ?? false || fees != nil
    }
    
    /// Get the minimum PoW difficulty if any
    var minimumPoWDifficulty: Int? {
        limitation?.minPowDifficulty
    }
}

/// NIP support checking
public extension RelayInformation {
    /// Common NIPs that might be supported
    enum CommonNIP: Int {
        case basicProtocol = 1
        case followLists = 2
        case openTimestamps = 3
        case encryptedDM = 4  // Deprecated
        case dns = 5
        case mnemonics = 6
        case webAuth = 7
        case mentionHandling = 8
        case eventDeletion = 9
        case replyThreading = 10
        case relayInfo = 11
        case genericTags = 12
        case proofOfWork = 13
        // Add more as needed
    }
    
    /// Check support for common NIPs
    func supports(_ commonNip: CommonNIP) -> Bool {
        supports(nip: commonNip.rawValue)
    }
}