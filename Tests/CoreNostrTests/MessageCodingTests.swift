//
//  MessageCodingTests.swift
//  CoreNostrTests
//
//  `ClientMessage` and `RelayMessage` through the standard coders: what
//  `JSONEncoder` writes and `JSONDecoder` reads has to be the array NIP-01
//  puts on the wire, the same one `encode()` and `decode(from:)` handle as text.
//

import Testing
@testable import CoreNostr
import Foundation

@Suite("Client and relay messages through the standard coders")
struct MessageCodingTests {
    private static let eventID = String(repeating: "ab", count: 32)

    /// A JSON text as a value that can be compared: key order and spacing do not count.
    private func value(of json: Data) throws -> NSObject {
        try #require(try JSONSerialization.jsonObject(with: json) as? NSObject)
    }

    private func value(of json: String) throws -> NSObject {
        try value(of: Data(json.utf8))
    }

    private func signedNote() throws -> NostrEvent {
        try CoreNostr.createTextNote(keyPair: KeyPair.generate(), content: "a note / with a slash")
    }

    // MARK: - Client messages

    @Test("JSONEncoder writes a client message as the array its text form is")
    func clientMessageIsEncodedAsItsWireForm() throws {
        let filters = [
            Filter(authors: [String(repeating: "c", count: 64)], kinds: [1, 6], limit: 20),
            Filter(kinds: [0], e: [Self.eventID])
        ]
        let messages: [ClientMessage] = [
            .event(try signedNote()),
            .req(subscriptionId: "notes", filters: filters),
            .req(subscriptionId: "nothing asked", filters: []),
            .close(subscriptionId: "notes")
        ]

        for message in messages {
            let coded = try value(of: JSONEncoder().encode(message))
            #expect(coded == (try value(of: message.encode())))
            #expect(coded is NSArray)
        }
    }

    @Test("A request is the word REQ, the subscription, then each filter")
    func requestShape() throws {
        let request = ClientMessage.req(subscriptionId: "notes", filters: [Filter(kinds: [1]), Filter(kinds: [7])])

        let coded = try value(of: JSONEncoder().encode(request))

        #expect(coded == (try value(of: #"["REQ","notes",{"kinds":[1]},{"kinds":[7]}]"#)))
    }

    @Test("JSONDecoder reads the client messages NIP-01 defines")
    func clientMessageIsDecodedFromItsWireForm() throws {
        let note = try signedNote()
        let decoder = JSONDecoder()

        let published = try decoder.decode(ClientMessage.self, from: Data(ClientMessage.event(note).encode().utf8))
        guard case .event(let event) = published else {
            Issue.record("Expected an EVENT, got \(published)")
            return
        }
        #expect(event.id == note.id)
        #expect(event.sig == note.sig)
        #expect(try CoreNostr.verifyEvent(event))

        let requested = try decoder.decode(
            ClientMessage.self,
            from: Data(##"["REQ","notes",{"kinds":[1],"limit":5},{"#e":["\##(Self.eventID)"]}]"##.utf8)
        )
        guard case .req(let subscriptionId, let filters) = requested else {
            Issue.record("Expected a REQ, got \(requested)")
            return
        }
        #expect(subscriptionId == "notes")
        #expect(filters.count == 2)
        #expect(filters.first?.kinds == [1])
        #expect(filters.first?.limit == 5)
        #expect(filters.last?.e == [Self.eventID])

        let closed = try decoder.decode(ClientMessage.self, from: Data(#"["CLOSE","notes"]"#.utf8))
        guard case .close(subscriptionId: "notes") = closed else {
            Issue.record("Expected a CLOSE of notes, got \(closed)")
            return
        }
    }

    @Test(
        "What is not a client message is refused",
        arguments: [
            // The shape the compiler used to derive for these types.
            #"{"req":{"subscriptionId":"notes","filters":[]}}"#,
            #"["COUNT","notes",{"kinds":[1]}]"#,
            #"["req","notes"]"#,
            #"["REQ"]"#,
            #"["REQ","notes","not a filter"]"#,
            #"["EVENT"]"#,
            #"["CLOSE",7]"#,
            #"[]"#,
            #""REQ""#
        ]
    )
    func clientMessageRefused(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ClientMessage.self, from: Data(json.utf8))
        }
    }

    // MARK: - Relay messages

    @Test(
        "JSONDecoder reads a relay message, and JSONEncoder writes it back as NIP-01 has it",
        arguments: [
            (#"["OK","\#(eventID)",true,""]"#, #"["OK","\#(eventID)",true,""]"#),
            (#"["OK","\#(eventID)",false,"blocked: not on the list"]"#, #"["OK","\#(eventID)",false,"blocked: not on the list"]"#),
            // A relay that leaves the text out is read; written, the text NIP-01 asks for is there.
            (#"["OK","\#(eventID)",true]"#, #"["OK","\#(eventID)",true,""]"#),
            (#"["EOSE","notes"]"#, #"["EOSE","notes"]"#),
            (#"["CLOSED","notes","auth-required: sign in first"]"#, #"["CLOSED","notes","auth-required: sign in first"]"#),
            (#"["CLOSED","notes"]"#, #"["CLOSED","notes",""]"#),
            (#"["NOTICE","slow down"]"#, #"["NOTICE","slow down"]"#),
            (#"["AUTH","challenge-123"]"#, #"["AUTH","challenge-123"]"#)
        ]
    )
    func relayMessageRoundTrip(received: String, written: String) throws {
        let message = try JSONDecoder().decode(RelayMessage.self, from: Data(received.utf8))

        #expect(try value(of: JSONEncoder().encode(message)) == (try value(of: written)))
    }

    @Test("The coder and decode(from:) read the same message from the same text")
    func relayMessageAgreesWithItsTextReader() throws {
        let note = try signedNote()
        let noteJSON = try #require(String(data: JSONEncoder().encode(note), encoding: .utf8))
        let frames = [
            #"["EVENT","notes",\#(noteJSON)]"#,
            #"["OK","\#(Self.eventID)",false,"invalid: bad signature"]"#,
            #"["OK","\#(Self.eventID)",true]"#,
            #"["EOSE","notes"]"#,
            #"["CLOSED","notes","error: shutting down"]"#,
            #"["CLOSED","notes"]"#,
            #"["NOTICE","slow down"]"#,
            #"["AUTH","challenge-123"]"#
        ]

        for frame in frames {
            let fromCoder = try JSONDecoder().decode(RelayMessage.self, from: Data(frame.utf8))
            let fromText = try RelayMessage.decode(from: frame)

            #expect(
                try value(of: JSONEncoder().encode(fromCoder)) == (try value(of: JSONEncoder().encode(fromText))),
                "\(frame) was read differently"
            )
        }
    }

    @Test("An event a relay sends keeps its id and signature through the coder")
    func relayEventKeepsItsEvent() throws {
        let note = try signedNote()
        let frame = try JSONEncoder().encode(RelayMessage.event(subscriptionId: "notes", event: note))

        let message = try JSONDecoder().decode(RelayMessage.self, from: frame)

        guard case .event(subscriptionId: "notes", event: let event) = message else {
            Issue.record("Expected an EVENT for notes, got \(message)")
            return
        }
        #expect(event.id == note.id)
        #expect(event.content == note.content)
        #expect(try CoreNostr.verifyEvent(event))
        // And the text reader takes what the coder wrote.
        let text = try #require(String(data: frame, encoding: .utf8))
        guard case .event(subscriptionId: "notes", event: let read) = try RelayMessage.decode(from: text) else {
            Issue.record("decode(from:) did not read the coder's EVENT")
            return
        }
        #expect(read.id == note.id)
    }

    @Test(
        "What is not a relay message is refused",
        arguments: [
            #"{"eose":{"subscriptionId":"notes"}}"#,
            #"["REQ","notes"]"#,
            #"["OK","id"]"#,
            #"["OK","id","yes",""]"#,
            #"["EVENT","notes"]"#,
            #"["EOSE"]"#,
            #"[]"#
        ]
    )
    func relayMessageRefused(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RelayMessage.self, from: Data(json.utf8))
        }
    }

    @Test("Messages are coded as themselves inside other values")
    func messagesInsideAnArray() throws {
        let messages: [ClientMessage] = [.close(subscriptionId: "a"), .req(subscriptionId: "b", filters: [Filter(kinds: [1])])]

        let coded = try JSONEncoder().encode(messages)

        #expect(try value(of: coded) == (try value(of: #"[["CLOSE","a"],["REQ","b",{"kinds":[1]}]]"#)))
        #expect(try JSONDecoder().decode([ClientMessage].self, from: coded).count == 2)
    }
}
