//
//  NIP58.swift
//  CoreNostr
//
//  NIP-58: Badges
//  https://github.com/nostr-protocol/nips/blob/master/58.md
//

import Foundation

/// NIP-58: Badges
///
/// This NIP defines a system for creating, awarding, and displaying badges.
/// Badges are a way to recognize users for achievements, participation, or
/// other acknowledgments in a decentralized manner.
///
/// ## Example Usage
/// ```swift
/// // Create a badge definition
/// let badgeDefinition = try NIP58.createBadgeDefinition(
///     identifier: "contributor-2024",
///     name: "2024 Contributor",
///     description: "Contributed to the project in 2024",
///     image: "https://example.com/badge.png",
///     keyPair: issuerKeyPair
/// )
/// 
/// // Award the badge to users
/// let award = try NIP58.createBadgeAward(
///     badgeDefinition: badgeDefinition,
///     awardedTo: ["user-pubkey-1", "user-pubkey-2"],
///     keyPair: issuerKeyPair
/// )
/// ```
public enum NIP58 {
    
    // MARK: - Event Kinds
    
    /// Badge Definition event kind (parameterized replaceable)
    public static let badgeDefinitionKind = EventKind.badgeDefinition
    
    /// Badge Award event kind
    public static let badgeAwardKind = EventKind.badgeAward
    
    /// Profile Badges event kind (parameterized replaceable)
    public static let profileBadgesKind = EventKind.profileBadges
    
    // MARK: - Badge Definition
    
    /// Creates a badge definition event.
    ///
    /// - Parameters:
    ///   - identifier: Unique identifier for the badge
    ///   - name: Short name for the badge
    ///   - description: What the badge represents
    ///   - image: High-resolution badge image URL
    ///   - thumbnails: Optional thumbnail URLs at various sizes
    ///   - keyPair: The issuer's key pair
    /// - Returns: A signed badge definition event
    /// - Throws: NostrError if signing fails
    public static func createBadgeDefinition(
        identifier: String,
        name: String? = nil,
        description: String? = nil,
        image: String? = nil,
        thumbnails: [ThumbnailSize: String]? = nil,
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags: [[String]] = []
        
        // Required: d tag with unique identifier
        tags.append(["d", identifier])
        
        // Optional: name
        if let name = name {
            tags.append(["name", name])
        }
        
        // Optional: description
        if let description = description {
            tags.append(["description", description])
        }
        
        // Optional: image
        if let image = image {
            tags.append(["image", image])
        }
        
        // Optional: thumbnails. NIP-58: the address first, then the dimensions.
        if let thumbnails = thumbnails {
            for (size, url) in thumbnails.sorted(by: { $0.key.pixels < $1.key.pixels }) {
                tags.append(["thumb", url, "\(size.pixels)x\(size.pixels)"])
            }
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: badgeDefinitionKind,
            tags: tags,
            content: ""
        )
        
        return try keyPair.signEvent(event)
    }
    
    /// Thumbnail sizes for badge images
    public enum ThumbnailSize: Int, CaseIterable, Sendable {
        case tiny = 16
        case small = 32
        case medium = 64
        case large = 128
        case xlarge = 256
        case xxlarge = 512
        
        /// Size in pixels (square)
        public var pixels: Int { rawValue }
    }
    
    // MARK: - Badge Award
    
    /// Creates a badge award event.
    ///
    /// - Parameters:
    ///   - badgeDefinition: The badge definition event being awarded
    ///   - awardedTo: Public keys of users receiving the badge
    ///   - content: Optional award message
    ///   - keyPair: The issuer's key pair
    /// - Returns: A signed badge award event
    /// - Throws: NostrError if the event is no badge definition, if `keyPair` is not the
    ///   key that defined the badge (only a badge's issuer awards it), if nobody is
    ///   awarded, or if signing fails
    public static func createBadgeAward(
        badgeDefinition: NostrEvent,
        awardedTo: [PublicKey],
        content: String = "",
        keyPair: KeyPair
    ) throws -> NostrEvent {
        guard badgeDefinition.kind == badgeDefinitionKind else {
            throw NostrError.invalidEvent(reason: .invalidKind)
        }
        guard badgeDefinition.pubkey == keyPair.publicKey else {
            throw NostrError.notPermitted(operation: "badge award", reason: "Only the issuer of a badge can award it")
        }
        guard !awardedTo.isEmpty else {
            throw NostrError.validationError(field: "awardedTo", reason: "A badge award names at least one public key")
        }
        
        // Extract d tag value from badge definition
        guard let dTag = badgeDefinition.tags.first(where: { $0.count >= 2 && $0[0] == "d" }),
              let identifier = dTag.count >= 2 ? dTag[1] : nil else {
            throw NostrError.missingField(field: "d tag", in: "badge definition")
        }
        
        var tags: [[String]] = []
        
        // Required: a tag referencing the badge definition
        let aTag = "\(badgeDefinitionKind):\(badgeDefinition.pubkey):\(identifier)"
        tags.append(["a", aTag])
        
        // Required: p tags for each awarded user
        for pubkey in awardedTo {
            tags.append(["p", pubkey])
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: badgeAwardKind,
            tags: tags,
            content: content
        )
        
        return try keyPair.signEvent(event)
    }
    
    // MARK: - Profile Badges
    
    /// Creates a profile badges event displaying selected badges.
    ///
    /// - Parameters:
    ///   - badges: Array of badge display items
    ///   - keyPair: The user's key pair
    /// - Returns: A signed profile badges event
    /// - Throws: NostrError if signing fails
    public static func createProfileBadges(
        badges: [BadgeDisplay],
        keyPair: KeyPair
    ) throws -> NostrEvent {
        var tags: [[String]] = []
        
        // Required: d tag with "profile_badges"
        tags.append(["d", "profile_badges"])
        
        // Add ordered pairs of a and e tags
        for badge in badges {
            tags.append(["a", badge.badgeDefinitionTag])
            tags.append(badge.relayHint.map { ["e", badge.badgeAwardEventId, $0] } ?? ["e", badge.badgeAwardEventId])
        }
        
        let event = NostrEvent(
            pubkey: keyPair.publicKey,
            createdAt: Date(),
            kind: profileBadgesKind,
            tags: tags,
            content: ""
        )
        
        return try keyPair.signEvent(event)
    }
    
    /// Represents a badge to display on a profile
    public struct BadgeDisplay: Sendable, Hashable {
        /// The "a" tag value for the badge definition
        public let badgeDefinitionTag: String
        
        /// The event ID of the badge award
        public let badgeAwardEventId: EventID
        
        /// A relay the badge award can be found on
        public let relayHint: String?
        
        /// Creates a badge display from a badge definition and award
        ///
        /// - Throws: NostrError if the events are not a definition and an award, or if
        ///   the award is not an award of this badge by its issuer
        public init(definition: NostrEvent, award: NostrEvent, relayHint: String? = nil) throws {
            guard definition.kind == badgeDefinitionKind else {
                throw NostrError.invalidEvent(reason: .invalidKind)
            }
            
            guard award.kind == badgeAwardKind else {
                throw NostrError.invalidEvent(reason: .invalidKind)
            }
            
            // Extract d tag from definition
            guard let identifier = definition.tags.first(where: { $0.count >= 2 && $0[0] == "d" })?[1] else {
                throw NostrError.missingField(field: "d tag", in: "badge definition")
            }
            
            let coordinate = "\(badgeDefinitionKind):\(definition.pubkey):\(identifier)"
            guard parseBadgeAward(from: award)?.badgeReference == coordinate else {
                throw NostrError.validationError(field: "award", reason: "The award is not an award of this badge by its issuer")
            }
            
            self.badgeDefinitionTag = coordinate
            self.badgeAwardEventId = award.id
            self.relayHint = relayHint
        }
        
        /// Creates a badge display with explicit values
        public init(badgeDefinitionTag: String, badgeAwardEventId: EventID, relayHint: String? = nil) {
            self.badgeDefinitionTag = badgeDefinitionTag
            self.badgeAwardEventId = badgeAwardEventId
            self.relayHint = relayHint
        }
    }
    
    /// A picture of a badge: one of its thumbnails.
    public struct BadgeImage: Sendable, Hashable {
        /// Where the picture is
        public let url: String
        
        /// Its width in pixels, where the definition says
        public let width: Int?
        
        /// Its height in pixels, where the definition says
        public let height: Int?
        
        public init(url: String, width: Int? = nil, height: Int? = nil) {
            self.url = url
            self.width = width
            self.height = height
        }
        
        /// Reads a `thumb` tag: `["thumb", <url>, "<width>x<height>"]`, the dimensions
        /// being optional. Definitions written by older versions of this library have
        /// the two the other way round; those are read as well.
        init?(thumbTag tag: [String]) {
            guard tag.count >= 2, tag[0] == "thumb" else { return nil }
            
            if tag.count >= 3, let size = Self.size(tag[1]), Self.size(tag[2]) == nil {
                self.init(url: tag[2], width: size.width, height: size.height)
            } else {
                let size = tag.count >= 3 ? Self.size(tag[2]) : nil
                self.init(url: tag[1], width: size?.width, height: size?.height)
            }
        }
        
        /// `256x256` as two numbers above zero.
        private static func size(_ text: String) -> (width: Int, height: Int)? {
            let parts = text.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]), width > 0, height > 0 else {
                return nil
            }
            return (width, height)
        }
    }
    
    // MARK: - Badge Parsing
    
    /// Parses a badge definition from an event.
    public static func parseBadgeDefinition(from event: NostrEvent) -> BadgeDefinition? {
        guard event.kind == badgeDefinitionKind else {
            return nil
        }
        
        guard let dTag = event.tags.first(where: { $0.count >= 2 && $0[0] == "d" }),
              let identifier = dTag.count >= 2 ? dTag[1] : nil else {
            return nil
        }
        
        let name = event.tags.first(where: { $0.count >= 2 && $0[0] == "name" })?[1]
        let description = event.tags.first(where: { $0.count >= 2 && $0[0] == "description" })?[1]
        let image = event.tags.first(where: { $0.count >= 2 && $0[0] == "image" })?[1]
        
        return BadgeDefinition(
            event: event,
            identifier: identifier,
            name: name,
            description: description,
            image: image,
            thumbnails: event.tags.compactMap(BadgeImage.init(thumbTag:))
        )
    }
    
    /// Parsed badge definition
    public struct BadgeDefinition: Sendable {
        public let event: NostrEvent
        public let identifier: String
        public let name: String?
        public let description: String?
        public let image: String?
        
        /// The thumbnails of the image, in the order the definition lists them
        public let thumbnails: [BadgeImage]
        
        /// The issuer's public key
        public var issuer: PublicKey {
            event.pubkey
        }
        
        /// The address awards and profiles name the badge by: `30009:<issuer>:<identifier>`
        public var coordinate: String {
            "\(NIP58.badgeDefinitionKind):\(issuer):\(identifier)"
        }
        
        /// The thumbnail to show in a space `width` pixels wide: the smallest one that
        /// is at least that wide, or failing that the widest there is.
        ///
        /// Thumbnails that do not say how wide they are come last.
        public func thumbnail(forWidth width: Int) -> BadgeImage? {
            let sized = thumbnails
                .compactMap { thumbnail in thumbnail.width.map { (thumbnail: thumbnail, width: $0) } }
                .sorted { $0.width < $1.width }
            return (sized.first { $0.width >= width } ?? sized.last)?.thumbnail ?? thumbnails.first
        }
        
        /// When the badge was defined
        public var createdAt: Date {
            Date(timeIntervalSince1970: TimeInterval(event.createdAt))
        }
    }
    
    /// Parses a badge award from an event.
    ///
    /// A badge is awarded by whoever defined it, and by nobody else: an event that
    /// "awards" a badge of another key's making is no award and is not returned.
    ///
    /// - Returns: The award; nil unless the event is a kind 8 event that names a badge
    ///   definition of its own author and at least one public key
    public static func parseBadgeAward(from event: NostrEvent) -> BadgeAward? {
        guard event.kind == badgeAwardKind else {
            return nil
        }
        
        guard let reference = event.tags.first(where: { $0.count >= 2 && $0[0] == "a" })?[1],
              issuer(ofBadgeAt: reference) == event.pubkey else {
            return nil
        }
        
        let awardedTo = event.tags
            .filter { $0.count >= 2 && $0[0] == "p" }
            .map { $0[1] }
        
        guard !awardedTo.isEmpty else {
            return nil
        }
        
        return BadgeAward(
            event: event,
            badgeReference: reference,
            awardedTo: awardedTo,
            message: event.content.isEmpty ? nil : event.content
        )
    }
    
    /// The key that defined the badge at an address `30009:<pubkey>:<identifier>`; nil
    /// for text that is not the address of a badge definition.
    public static func issuer(ofBadgeAt coordinate: String) -> PublicKey? {
        let parts = coordinate.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == String(badgeDefinitionKind), Validation.isValidPublicKey(String(parts[1])) else {
            return nil
        }
        return String(parts[1])
    }
    
    /// Whether `award` is what a profile's badge claims it is: the award the profile
    /// names, of the badge the profile names, by that badge's issuer, to `recipient`.
    ///
    /// A profile lists badges by naming events. Anyone can name any event; a badge is
    /// only to be shown once the award has been fetched and holds up.
    ///
    /// - Parameters:
    ///   - display: The pair a profile badges event lists
    ///   - award: The event with the id the pair names (verify its signature first)
    ///   - recipient: The author of the profile badges event
    public static func isAwarded(_ display: BadgeDisplay, by award: NostrEvent, to recipient: PublicKey) -> Bool {
        guard award.id == display.badgeAwardEventId, let parsed = parseBadgeAward(from: award) else {
            return false
        }
        return parsed.badgeReference == display.badgeDefinitionTag && parsed.awardedTo.contains(recipient)
    }
    
    /// Parsed badge award
    public struct BadgeAward: Sendable {
        public let event: NostrEvent
        public let badgeReference: String
        public let awardedTo: [PublicKey]
        public let message: String?
        
        /// The awarder's public key
        public var awarder: PublicKey {
            event.pubkey
        }
        
        /// When the badge was awarded
        public var awardedAt: Date {
            Date(timeIntervalSince1970: TimeInterval(event.createdAt))
        }
    }
    
    /// Parses profile badges from an event.
    ///
    /// The badges are the consecutive pairs of an `a` tag and an `e` tag, in order; an
    /// `a` without its `e`, or an `e` without its `a`, is ignored, as NIP-58 has it.
    ///
    /// What a profile lists is a claim. Check each pair with
    /// ``isAwarded(_:by:to:)`` before showing it.
    ///
    /// - Returns: The badges the profile lists — none for a profile that shows none;
    ///   nil only if the event is not a profile badges event
    public static func parseProfileBadges(from event: NostrEvent) -> [BadgeDisplay]? {
        guard event.kind == profileBadgesKind else {
            return nil
        }
        
        guard event.tags.contains(where: { $0.count >= 2 && $0[0] == "d" && $0[1] == "profile_badges" }) else {
            return nil
        }
        
        var badges: [BadgeDisplay] = []
        var definition: String?
        
        for tag in event.tags {
            switch (tag.first, tag.count >= 2) {
            case ("a", true):
                definition = tag[1]
            case ("e", true):
                if let definition {
                    badges.append(BadgeDisplay(
                        badgeDefinitionTag: definition,
                        badgeAwardEventId: tag[1],
                        relayHint: tag.count > 2 && !tag[2].isEmpty ? tag[2] : nil
                    ))
                }
                definition = nil
            default:
                // Only an `e` tag right behind its `a` tag makes a pair.
                definition = nil
            }
        }
        
        return badges
    }
}

// MARK: - Filter Extensions

extension Filter {
    /// Creates a filter for badge definition events.
    ///
    /// - Parameters:
    ///   - issuers: Only include badges from these issuers
    ///   - identifiers: Specific badge identifiers to fetch
    /// - Returns: A filter for badge definitions
    public static func badgeDefinitions(
        issuers: [PublicKey]? = nil,
        identifiers: [String]? = nil
    ) -> Filter {
        Filter(
            authors: issuers,
            kinds: [NIP58.badgeDefinitionKind],
            tags: identifiers.map { ["d": $0] }
        )
    }
    
    /// Creates a filter for badge award events.
    ///
    /// - Parameters:
    ///   - awarders: Only include awards from these awarders
    ///   - recipients: Only include awards to these recipients
    ///   - limit: Maximum number of awards
    /// - Returns: A filter for badge awards
    public static func badgeAwards(
        awarders: [PublicKey]? = nil,
        recipients: [PublicKey]? = nil,
        limit: Int? = 100
    ) -> Filter {
        return Filter(
            authors: awarders,
            kinds: [NIP58.badgeAwardKind],
            limit: limit,
            p: recipients
        )
    }
    
    /// Creates a filter for profile badges events.
    ///
    /// - Parameters:
    ///   - pubkeys: Users whose profile badges to fetch
    /// - Returns: A filter for profile badges
    public static func profileBadges(
        pubkeys: [PublicKey]
    ) -> Filter {
        return Filter(
            authors: pubkeys,
            kinds: [NIP58.profileBadgesKind]
        )
    }
}

// MARK: - EventKind Constants

extension EventKind {
    /// NIP-58: badge award
    public static let badgeAward = 8

    /// NIP-58: the badges an account shows on its profile
    public static let profileBadges = 30008

    /// NIP-58: badge definition
    public static let badgeDefinition = 30009
}
