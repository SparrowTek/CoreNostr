//
//  EventClassification.swift
//  CoreNostr
//
//  What NIP-01 says about an event from its kind and tags alone.
//

import Foundation

extension NostrEvent {
    /// Whether relays keep only the newest event of this kind per author (kinds 0, 3 and 10000–19999).
    public var isReplaceable: Bool {
        kind == 0 || kind == 3 || (10_000..<20_000).contains(kind)
    }

    /// Whether relays keep only the newest event of this kind per author **and** `d` tag (kinds 30000–39999).
    public var isAddressable: Bool {
        (30_000..<40_000).contains(kind)
    }

    /// Whether relays are not expected to store the event at all (kinds 20000–29999).
    public var isEphemeral: Bool {
        (20_000..<30_000).contains(kind)
    }

    /// The value of the first `d` tag: what tells apart an author's addressable events of one kind.
    public var identifier: String? {
        tags.first { $0.count >= 2 && $0[0] == "d" }?[1]
    }

    /// The address `<kind>:<pubkey>:<d>` under which the newest version of this event can be
    /// found, for replaceable and addressable events; nil for every other kind.
    ///
    /// A replaceable event's address ends in a colon with nothing after it.
    public var coordinate: String? {
        if isAddressable {
            return "\(kind):\(pubkey):\(identifier ?? "")"
        }
        if isReplaceable {
            return "\(kind):\(pubkey):"
        }
        return nil
    }

    /// Whether the author marked the event with NIP-70's `["-"]` tag: only the author may
    /// publish it, and nobody should republish it.
    public var isProtected: Bool {
        tags.contains { $0 == ["-"] }
    }

    /// The event as the JSON object relays exchange; nil only if it cannot be encoded.
    ///
    /// The same event always gives the same string: its members are written in
    /// alphabetical order.
    public var jsonString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
