//
//  TimestampTests.swift
//  CoreNostrTests
//
//  Dates as whole seconds since 1970, for every date there is.
//

import Testing
import Foundation
@testable import CoreNostr

@Suite("Timestamps")
struct TimestampTests {
    @Test("A date is its whole seconds since 1970, the fraction dropped", arguments: [
        (0.0, Int64(0)),
        (1_700_000_000.0, 1_700_000_000),
        (1_700_000_000.999, 1_700_000_000),
        (-1.5, -1),
        (-62_135_769_600.0, -62_135_769_600)
    ])
    func wholeSeconds(interval: TimeInterval, seconds: Int64) {
        #expect(Date(timeIntervalSince1970: interval).unixSeconds == seconds)
    }

    @Test("The far ends of Date are still numbers")
    func distantDates() {
        #expect(Date.distantPast.unixSeconds < 0)
        #expect(Date.distantFuture.unixSeconds > 4_000_000_000)
    }

    @Test("A date no Int64 holds becomes the nearest there is")
    func unrepresentableDates() {
        #expect(Date(timeIntervalSince1970: .infinity).unixSeconds == .max)
        #expect(Date(timeIntervalSince1970: -.infinity).unixSeconds == .min)
        #expect(Date(timeIntervalSince1970: 1e300).unixSeconds == .max)
        #expect(Date(timeIntervalSince1970: -1e300).unixSeconds == .min)
        #expect(Date(timeIntervalSince1970: .nan).unixSeconds == 0)
    }

    @Test("Events, filters and templates take any date without trapping")
    func noTraps() {
        let never = Date(timeIntervalSince1970: .infinity)

        #expect(NostrEvent(pubkey: "", createdAt: never, kind: 1, content: "").createdAt == .max)
        #expect(Filter(since: never, until: never).since == .max)
        #expect(UnsignedEvent(kind: 1, content: "", tags: [], createdAt: never).created_at == .max)
        #expect(NIP40.expirationTag(at: never) == ["expiration", String(Int64.max)])
        #expect(NIP40.expirationTag(after: .custom(.infinity)) == ["expiration", String(Int64.max)])
    }

    @Test("A builder writes any expiration date as a number")
    func builderExpiration() throws {
        let never = Date(timeIntervalSince1970: .infinity)

        #expect(try EventBuilder.text("gm").expiration(never).template().tags == [["expiration", String(Int64.max)]])
    }
}
