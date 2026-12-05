//
//  Filter.swift
//  CoreNostr
//
//  Created by Thomas Rademaker on 7/11/25.
//

import Foundation

/// A filter for requesting specific events from relays.
///
/// Filters allow clients to request only events that match certain criteria,
/// such as specific authors, event kinds, or time ranges.
///
/// ## Example
/// ```swift
/// let filter = Filter(
///     authors: ["user-pubkey"],
///     kinds: [1], // Text notes only
///     limit: 20
/// )
/// ```
public struct Filter: Codable, Sendable {
    /// Filter by specific event IDs
    public var ids: [EventID]?
    
    /// Filter by author public keys
    public var authors: [PublicKey]?
    
    /// Filter by event kinds
    public var kinds: [Int]?
    
    /// Filter events created after this timestamp
    public var since: Int64?
    
    /// Filter events created before this timestamp
    public var until: Int64?
    
    /// Maximum number of events to return
    public var limit: Int?
    
    /// Filter by referenced event IDs ("e" tags)
    public var e: [String]?
    
    /// Filter by referenced public keys ("p" tags)
    public var p: [String]?
    
    /// Search filter for full-text search across event content (NIP-50)
    public var search: String?
    
    /// Filter by any other tag, keyed by the tag's name without the `#`.
    ///
    /// NIP-01 lets a filter carry one `#<single letter>` condition per indexed tag:
    /// `["t": ["nostr"]]` asks for events with a `t` tag whose value is `nostr`,
    /// `["d": ["my-article"]]` for an addressable event's identifier, `["E": [id]]` for
    /// the comments of a root (NIP-22). An event matches a condition when at least one of
    /// its tags of that name has one of the listed values.
    ///
    /// `e` and `p` have properties of their own (``e``, ``p``). An `"e"` or `"p"` entry here
    /// is merged with them when the filter is encoded, so both spellings work.
    public var tags: [String: [String]]?
    
    /// Creates a filter with the specified criteria.
    ///
    /// - Parameters:
    ///   - ids: Specific event IDs to match
    ///   - authors: Author public keys to match
    ///   - kinds: Event kinds to match
    ///   - since: Minimum creation time
    ///   - until: Maximum creation time
    ///   - limit: Maximum number of events to return
    ///   - e: Referenced event IDs to match
    ///   - p: Referenced public keys to match
    ///   - search: Full-text search query (NIP-50)
    ///   - tags: Conditions on other tags, keyed by tag name without the `#` (see ``tags``)
    public init(
        ids: [EventID]? = nil,
        authors: [PublicKey]? = nil,
        kinds: [Int]? = nil,
        since: Date? = nil,
        until: Date? = nil,
        limit: Int? = nil,
        e: [String]? = nil,
        p: [String]? = nil,
        search: String? = nil,
        tags: [String: [String]]? = nil
    ) {
        self.ids = ids
        self.authors = authors
        self.kinds = kinds
        self.since = since.map { Int64($0.timeIntervalSince1970) }
        self.until = until.map { Int64($0.timeIntervalSince1970) }
        self.limit = limit
        self.e = e
        self.p = p
        self.search = search
        self.tags = tags
    }
}

// MARK: - Tag conditions

extension Filter {
    /// Every tag condition of this filter by tag name: ``e``, ``p`` and ``tags`` as one dictionary.
    ///
    /// Where a name appears both as a property and in ``tags`` the values are joined, the
    /// property's first, without duplicates.
    public var tagConditions: [String: [String]] {
        var conditions = tags ?? [:]
        for (name, values) in [("e", e), ("p", p)] {
            guard let values else { continue }
            guard let listed = conditions[name] else {
                conditions[name] = values
                continue
            }
            var seen = Set(values)
            conditions[name] = values + listed.filter { seen.insert($0).inserted }
        }
        return conditions
    }
    
    /// Whether `event` satisfies this filter, as a relay would decide it (NIP-01).
    ///
    /// Every condition that is present has to hold; a list condition holds when the event
    /// matches one of its values. ``limit`` is not a property of a single event and
    /// ``search`` cannot be judged without the relay's index — both are ignored here.
    public func matches(_ event: NostrEvent) -> Bool {
        if let ids, !ids.contains(event.id) { return false }
        if let authors, !authors.contains(event.pubkey) { return false }
        if let kinds, !kinds.contains(event.kind) { return false }
        if let since, event.createdAt < since { return false }
        if let until, event.createdAt > until { return false }
        
        for (name, values) in tagConditions {
            let wanted = Set(values)
            let carriesOne = event.tags.contains { tag in
                tag.count >= 2 && tag[0] == name && wanted.contains(tag[1])
            }
            guard carriesOne else { return false }
        }
        return true
    }
}

// MARK: - Codable

extension Filter {
    /// A coding key for the fixed members and for `#<tag name>` members alike.
    private struct Key: CodingKey {
        static let ids = Key("ids")
        static let authors = Key("authors")
        static let kinds = Key("kinds")
        static let since = Key("since")
        static let until = Key("until")
        static let limit = Key("limit")
        static let search = Key("search")
        
        static func tag(_ name: String) -> Key { Key("#" + name) }
        
        let stringValue: String
        var intValue: Int? { nil }
        
        init(_ stringValue: String) { self.stringValue = stringValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
        
        /// The tag name of a `#<name>` key; nil for the fixed members.
        var tagName: String? {
            guard stringValue.hasPrefix("#"), stringValue.count > 1 else { return nil }
            return String(stringValue.dropFirst())
        }
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        ids = try container.decodeIfPresent([EventID].self, forKey: .ids)
        authors = try container.decodeIfPresent([PublicKey].self, forKey: .authors)
        kinds = try container.decodeIfPresent([Int].self, forKey: .kinds)
        since = try container.decodeIfPresent(Int64.self, forKey: .since)
        until = try container.decodeIfPresent(Int64.self, forKey: .until)
        limit = try container.decodeIfPresent(Int.self, forKey: .limit)
        search = try container.decodeIfPresent(String.self, forKey: .search)
        
        var others: [String: [String]] = [:]
        for key in container.allKeys {
            guard let name = key.tagName,
                  let values = try container.decodeIfPresent([String].self, forKey: key) else { continue }
            switch name {
            case "e": e = values
            case "p": p = values
            default: others[name] = values
            }
        }
        tags = others.isEmpty ? nil : others
    }
    
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encodeIfPresent(ids, forKey: .ids)
        try container.encodeIfPresent(authors, forKey: .authors)
        try container.encodeIfPresent(kinds, forKey: .kinds)
        try container.encodeIfPresent(since, forKey: .since)
        try container.encodeIfPresent(until, forKey: .until)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(search, forKey: .search)
        for (name, values) in tagConditions where !name.isEmpty {
            try container.encode(values, forKey: .tag(name))
        }
    }
}

// MARK: - NIP-50 Search Extensions

extension Filter {
    /// Creates a search filter for full-text search.
    ///
    /// This implements NIP-50 search capability specification.
    /// Relays that support NIP-50 will search the content field of events.
    ///
    /// - Parameters:
    ///   - query: The search query string
    ///   - kinds: Optional event kinds to restrict search to
    ///   - authors: Optional authors to restrict search to
    ///   - limit: Maximum number of results
    /// - Returns: A filter configured for search
    public static func search(
        query: String,
        kinds: [Int]? = nil,
        authors: [PublicKey]? = nil,
        limit: Int? = 100
    ) -> Filter {
        return Filter(
            authors: authors,
            kinds: kinds,
            limit: limit,
            search: query
        )
    }
    
    /// Creates a search filter for text notes (kind 1).
    ///
    /// - Parameters:
    ///   - query: The search query string
    ///   - authors: Optional authors to restrict search to
    ///   - limit: Maximum number of results
    /// - Returns: A filter for searching text notes
    public static func searchTextNotes(
        query: String,
        authors: [PublicKey]? = nil,
        limit: Int? = 100
    ) -> Filter {
        return search(
            query: query,
            kinds: [EventKind.textNote.rawValue],
            authors: authors,
            limit: limit
        )
    }
    
    /// Creates a search filter for long-form content (kind 30023).
    ///
    /// - Parameters:
    ///   - query: The search query string
    ///   - authors: Optional authors to restrict search to
    ///   - limit: Maximum number of results
    /// - Returns: A filter for searching articles
    public static func searchArticles(
        query: String,
        authors: [PublicKey]? = nil,
        limit: Int? = 50
    ) -> Filter {
        return search(
            query: query,
            kinds: [EventKind.longFormContent.rawValue],
            authors: authors,
            limit: limit
        )
    }
}

// MARK: - Search Query Helpers

extension Filter {
    /// Helper struct for building complex search queries with NIP-50 extensions.
    public struct SearchQuery {
        private var components: [String] = []
        
        /// Creates a new search query builder.
        public init() {}
        
        /// Adds a search term to the query.
        public mutating func add(term: String) {
            components.append(term)
        }
        
        /// Includes spam results in search (default is to exclude).
        public mutating func includeSpam() {
            components.append("include:spam")
        }
        
        /// Filters results by domain.
        public mutating func domain(_ domain: String) {
            components.append("domain:\(domain)")
        }
        
        /// Filters results by language code.
        public mutating func language(_ code: String) {
            components.append("language:\(code)")
        }
        
        /// Filters results by sentiment.
        public mutating func sentiment(_ sentiment: Sentiment) {
            components.append("sentiment:\(sentiment.rawValue)")
        }
        
        /// Filters NSFW content.
        public mutating func nsfw(_ include: Bool) {
            components.append("nsfw:\(include)")
        }
        
        /// Builds the final search query string.
        public func build() -> String {
            return components.joined(separator: " ")
        }
        
        /// Sentiment options for search filtering.
        public enum Sentiment: String, Sendable {
            case negative
            case neutral
            case positive
        }
    }
}
