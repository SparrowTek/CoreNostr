//
//  Timestamp.swift
//  CoreNostr
//
//  Dates as Nostr writes them: whole seconds since 1970.
//

import Foundation

extension Date {
    /// The date in whole seconds since 1970, as events, filters and tags carry time.
    ///
    /// A fraction of a second is dropped. A date no `Int64` can hold — nothing a
    /// calendar produces, but adding an infinite interval to a date does — becomes the
    /// nearest value there is rather than a trap.
    var unixSeconds: Int64 {
        let seconds = timeIntervalSince1970.rounded(.towardZero)
        if let exact = Int64(exactly: seconds) {
            return exact
        }
        if seconds.isNaN {
            return 0
        }
        return seconds < 0 ? .min : .max
    }
}
