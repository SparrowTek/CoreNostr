import Foundation

// Documents that servers publish about themselves — a relay's information document, a
// domain's NIP-05 names — are written by many hands. They are read for what is usable in
// them: a member of another shape than expected counts as missing, and an odd element
// of a list is passed over, rather than either making the whole document unreadable.

/// Stands in for a JSON value of any shape, to step over it in a list.
struct UnreadValue: Decodable {
    init(from decoder: any Decoder) throws {}
}

extension KeyedDecodingContainer {
    /// A member as `T`: nil if it is missing, null, or of another shape.
    func lenient<T: Decodable>(_ key: Key, as type: T.Type = T.self) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }

    /// A whole number, whether it is written as a number or as text.
    func lenientInteger(_ key: Key) -> Int? {
        if let number = lenient(key, as: Int.self) {
            return number
        }
        if let number = lenient(key, as: Double.self) {
            return Int(exactly: number)
        }
        return lenient(key, as: String.self).flatMap { Int($0) }
    }

    /// A list without the elements that are of another shape: nil if the member is
    /// missing or is no list.
    func lenientList<T: Decodable>(_ key: Key, of type: T.Type = T.self) -> [T]? {
        guard var list = try? nestedUnkeyedContainer(forKey: key) else { return nil }

        var elements: [T] = []
        while !list.isAtEnd {
            if let element = try? list.decode(T.self) {
                elements.append(element)
            } else if (try? list.decode(UnreadValue.self)) == nil {
                // Neither readable nor possible to step over: the rest is out of reach.
                break
            }
        }
        return elements
    }
}
