//
//  NIP30.swift
//  CoreNostr
//
//  NIP-30: Custom Emoji, and NIP-36: Sensitive Content
//  https://github.com/nostr-protocol/nips/blob/master/30.md
//  https://github.com/nostr-protocol/nips/blob/master/36.md
//

import Foundation

extension NostrEvent {
    /// The custom emoji the event defines with `emoji` tags, by shortcode.
    ///
    /// `:shortcode:` in the content (or, for a kind 0 event, in the name and about fields;
    /// for a reaction, as the whole content) stands for the image at the URL. Shortcodes
    /// are letters, digits and underscores; a tag with any other shortcode, or with a URL
    /// that is not `http(s)`, is ignored. Where a shortcode is defined twice the first
    /// definition holds.
    public var customEmoji: [String: URL] {
        var emoji: [String: URL] = [:]
        for tag in tags where tag.count >= 3 && tag[0] == "emoji" {
            let shortcode = tag[1]
            guard emoji[shortcode] == nil,
                  NIP30.isValidShortcode(shortcode),
                  let url = URL(string: tag[2]),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { continue }
            emoji[shortcode] = url
        }
        return emoji
    }

    /// What the author warns readers about before they see the content (NIP-36).
    ///
    /// - `nil`: the event carries no warning.
    /// - `""`: it carries one without a reason.
    /// - anything else: the reason, in the author's words.
    public var contentWarning: String? {
        guard let tag = tags.first(where: { $0.first == "content-warning" }) else { return nil }
        return tag.count >= 2 ? tag[1] : ""
    }
}

/// NIP-30: custom emoji.
public enum NIP30 {
    /// Whether `shortcode` is one NIP-30 allows: at least one character, all of them ASCII
    /// letters, digits or underscores.
    public static func isValidShortcode(_ shortcode: String) -> Bool {
        !shortcode.isEmpty && shortcode.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
        }
    }

    /// The `emoji` tag that defines `shortcode`.
    public static func emojiTag(shortcode: String, url: URL) -> [String] {
        ["emoji", shortcode, url.absoluteString]
    }
}
