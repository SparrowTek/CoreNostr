# CoreNostr

The NOSTR protocol in Swift: events, keys, signatures, encryption and the models of the NIPs.

## Overview

CoreNostr is the half of the stack that every platform can share: the protocol, without the connections. What talks to relays and to the system (the relay pool, the Keychain, caching, remote signers, wallets) is [NostrKit](https://github.com/SparrowTek/NostrKit), which is built on this package and re-exports it: an app that imports NostrKit needs no `import CoreNostr`.

- 🔑 **Keys**: generated, derived from a seed phrase (NIP-06), written as `npub` and `nsec` (NIP-19)
- 📝 **Events**: built, signed and verified (NIP-01), with builders for notes, replies, reactions, reposts, comments, articles, lists and zaps
- ✍️ **Signers**: a `NostrSigner` protocol and unsigned event templates, so that a key held by another app signs like one held here
- 🔐 **Encryption**: NIP-44, gift wraps (NIP-59) and private direct messages (NIP-17)
- 🔎 **Filters**: what a relay is asked for, and whether an event answers it
- ⚡ **Lightning**: zap requests and receipts (NIP-57), BOLT11 invoices, LNURL, and the messages of Nostr Wallet Connect (NIP-47)
- 🤝 **Remote signing**: the messages and connection URIs of NIP-46

## Installation

Add CoreNostr to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/SparrowTek/CoreNostr.git", from: "5.0.0")
]
```

## Usage

### Keys

```swift
import CoreNostr

let keyPair = try KeyPair.generate()

let npub = try keyPair.publicKey.npub    // "npub1…": what people share
let nsec = try keyPair.privateKey.nsec   // "nsec1…": the secret. Keep it out of logs.

// The same key pair again, from the secret that was saved
let restored = try KeyPair(privateKey: keyPair.privateKey)
```

A key pair can also come from a seed phrase (NIP-06):

```swift
let (mnemonic, keyPair) = try NIP06.generateKeyPair()

// Later, or on another device: the same words give the same key pair
let recovered = try NIP06.deriveKeyPair(from: mnemonic)
```

### Events

```swift
let note = try CoreNostr.createTextNote(keyPair: keyPair, content: "Hello, Nostr!")

// The id is recomputed and the signature checked against it
let isAuthentic = try CoreNostr.verifyEvent(note)

// What is sent to a relay
let json = try JSONEncoder().encode(note)
```

`createEvent` takes the kind and the tags as they are:

```swift
let tagged = try CoreNostr.createEvent(
    keyPair: keyPair,
    kind: .textNote,
    content: "A note with a hashtag",
    tags: [["t", "nostr"]]
)
```

### Signers

Code that builds events should not need the private key. Write it against `NostrSigner` and it works the same for a key held in the app and for one held by a signer somewhere else (NIP-46; NostrKit's `RemoteSignerManager` is such a signer).

```swift
let signer: any NostrSigner = KeyPairSigner(keyPair)

let template = UnsignedEvent(kind: EventKind.textNote.rawValue, content: "Signed by whoever holds the key")

// Signs, then checks that what came back is the template, with an id and signature that verify
let event = try await signer.signChecked(template)
```

### Filters

```swift
let filter = Filter(
    authors: [keyPair.publicKey],
    kinds: [EventKind.textNote.rawValue],
    limit: 20
)

// The request for a relay, and the text that goes over the socket
let request = ClientMessage.req(subscriptionId: "notes", filters: [filter])
let frame = try request.encode()   // ["REQ","notes",{…}]

// The test the relay makes, for checking what it sends back
let belongs = filter.matches(note)
```

### Private messages (NIP-17)

A private message is sealed and gift-wrapped (NIP-59), so that a relay sees neither who wrote it nor when. There is one wrap for each recipient and one for the sender, each to be published to its receiver's inbox relays.

```swift
let alice = try KeyPair.generate()
let bob = try KeyPair.generate()

let wraps = try NIP17.createDirectMessage(
    content: "Only Bob reads this",
    senderKeyPair: alice,
    recipientPublicKeys: [bob.publicKey]
)

// Bob's side, with the wrap that is addressed to him
if let forBob = wraps.first {
    let received = try NIP17.receiveDirectMessage(forBob, recipientKeyPair: bob)
    print(received.message.content)   // "Only Bob reads this"
    print(received.senderPubkey == alice.publicKey)   // true
}
```

`NIP17.createDirectMessage(content:signer:recipientPublicKeys:)` and `NIP17.receiveDirectMessage(_:signer:)` do the same with a `NostrSigner`.

### Encryption (NIP-44)

```swift
let payload = try alice.encryptNIP44(message: "For Bob", to: bob.publicKey)
let plaintext = try bob.decryptNIP44(payload: payload, from: alice.publicKey)
```

NIP-44 is the encryption, not a kind of message: private messages are NIP-17, above. The NIP-04 functions (kind 4) are deprecated and kept for reading old messages.

### Relay lists (NIP-65)

```swift
let mine = RelayListMetadata(
    readWrite: ["wss://relay.example.com"],
    readOnly: ["wss://inbox.example.com"]
)
let listEvent = try CoreNostr.createRelayListMetadata(mine, keyPair: keyPair)

// Someone else's list, as it comes from a relay
if let theirs = listEvent.parseRelayListMetadata() {
    // A note that mentions them goes to my write relays and to their read relays
    let targets = NIP65.getRelaysForPublishing(authorMetadata: mine, taggedUsersMetadata: [theirs])
    print(targets)
}
```

### Identifiers (NIP-19, NIP-21)

```swift
let pointer = try NEvent(eventId: note.id, relays: ["wss://relay.example.com"], author: note.pubkey)
let nevent = try Bech32Entity.nevent(pointer).encoded   // "nevent1…"

if case .nevent(let decoded) = try Bech32Entity(from: nevent) {
    print(decoded.eventId == note.id)   // true
}

// The form a reference takes inside the text of a note
let reference = NostrURI(from: "nostr:" + nevent)
```

## Supported NIPs

| NIP | |
|---|---|
| 01 | Events, filters and the messages between client and relay |
| 02 | Follow list |
| 03 | OpenTimestamps attestations |
| 04 | Encrypted direct messages (deprecated; kept for reading old messages) |
| 05 | DNS-based identifiers |
| 06 | Key derivation from a seed phrase |
| 09 | Event deletion requests |
| 10 | Reply threading |
| 11 | Relay information document |
| 13 | Proof of work |
| 17 | Private direct messages |
| 18 | Reposts |
| 19 | bech32-encoded entities |
| 21 | `nostr:` URIs |
| 22 | Comments |
| 23 | Long-form content |
| 25 | Reactions |
| 27 | References in the text of a note |
| 30, 36 | Custom emoji, sensitive content |
| 40 | Expiration |
| 42 | Authentication of clients to relays |
| 44 | Encrypted payloads |
| 46 | Remote signing |
| 47 | Nostr Wallet Connect |
| 50 | Search |
| 51 | Lists |
| 56 | Reporting |
| 57 | Lightning zaps |
| 58 | Badges |
| 59 | Gift wrap |
| 65 | Relay list metadata |
| 92 | Media attachments, with the fields of NIP-94 |
| 98 | HTTP auth, and the authorization events of Blossom |

## Networking

The only requests CoreNostr needs to make are NIP-05 lookups (`NostrNIP05Verifier`), over `URLSession` or a transport of your own.

It also still ships an older relay client (`RelayConnection`, `RelayPool`), which does not take its subscriptions up again after a reconnect. Use NostrKit's `RelayPool`, which does, and which answers a relay's NIP-42 challenge.

## Requirements

- iOS 17.0+ / macOS 15.0+ / Mac Catalyst 17.0+ / tvOS 17.0+ / watchOS 10.0+
- Swift 6.0+

## Dependencies

- [swift-secp256k1](https://github.com/21-DOT-DEV/swift-secp256k1): keys and Schnorr signatures
- [swift-crypto](https://github.com/apple/swift-crypto): hashing

See [Package.swift](Package.swift).

## License

MIT License - see [LICENSE](LICENSE) file for details.
