//
//  NIP58Tests.swift
//  CoreNostrTests
//
//  Tests for NIP-58: Badges
//

import Testing
@testable import CoreNostr
import Foundation

@Suite("NIP-58: Badges")
struct NIP58Tests {
    let issuerKeyPair: KeyPair
    let userKeyPair1: KeyPair
    let userKeyPair2: KeyPair
    
    init() throws {
        issuerKeyPair = try KeyPair.generate()
        userKeyPair1 = try KeyPair.generate()
        userKeyPair2 = try KeyPair.generate()
    }
    
    @Test("Event kinds")
    func eventKinds() throws {
        #expect(NIP58.badgeDefinitionKind == 30009)
        #expect(NIP58.badgeAwardKind == 8)
        #expect(NIP58.profileBadgesKind == 30008)
    }
    
    @Test("Thumbnail sizes")
    func thumbnailSizes() throws {
        #expect(NIP58.ThumbnailSize.tiny.pixels == 16)
        #expect(NIP58.ThumbnailSize.small.pixels == 32)
        #expect(NIP58.ThumbnailSize.medium.pixels == 64)
        #expect(NIP58.ThumbnailSize.large.pixels == 128)
        #expect(NIP58.ThumbnailSize.xlarge.pixels == 256)
        #expect(NIP58.ThumbnailSize.xxlarge.pixels == 512)
    }
    
    @Test("Create badge definition")
    func createBadgeDefinition() throws {
        let definition = try NIP58.createBadgeDefinition(
            identifier: "contributor-2024",
            name: "2024 Contributor",
            description: "Contributed to the project in 2024",
            image: "https://example.com/badge.png",
            keyPair: issuerKeyPair
        )
        
        #expect(definition.kind == 30009)
        #expect(definition.pubkey == issuerKeyPair.publicKey)
        
        // Check tags
        let dTag = definition.tags.first { $0[0] == "d" }
        #expect(dTag?[1] == "contributor-2024")
        
        let nameTag = definition.tags.first { $0[0] == "name" }
        #expect(nameTag?[1] == "2024 Contributor")
        
        let descTag = definition.tags.first { $0[0] == "description" }
        #expect(descTag?[1] == "Contributed to the project in 2024")
        
        let imageTag = definition.tags.first { $0[0] == "image" }
        #expect(imageTag?[1] == "https://example.com/badge.png")
        
        #expect(try CoreNostr.verifyEvent(definition))
    }
    
    @Test("Create badge definition with thumbnails")
    func createBadgeDefinitionWithThumbnails() throws {
        let thumbnails: [NIP58.ThumbnailSize: String] = [
            .small: "https://example.com/badge-32.png",
            .medium: "https://example.com/badge-64.png",
            .large: "https://example.com/badge-128.png"
        ]
        
        let definition = try NIP58.createBadgeDefinition(
            identifier: "special-badge",
            name: "Special Badge",
            thumbnails: thumbnails,
            keyPair: issuerKeyPair
        )
        
        let thumbTags = definition.tags.filter { $0[0] == "thumb" }
        #expect(thumbTags.count == 3)
        
        // Sorted by size, and written as NIP-58 has it: the address, then the dimensions
        #expect(thumbTags == [
            ["thumb", "https://example.com/badge-32.png", "32x32"],
            ["thumb", "https://example.com/badge-64.png", "64x64"],
            ["thumb", "https://example.com/badge-128.png", "128x128"]
        ])
    }
    
    @Test("Create badge award")
    func createBadgeAward() throws {
        let definition = try NIP58.createBadgeDefinition(
            identifier: "test-badge",
            name: "Test Badge",
            keyPair: issuerKeyPair
        )
        
        let award = try NIP58.createBadgeAward(
            badgeDefinition: definition,
            awardedTo: [userKeyPair1.publicKey, userKeyPair2.publicKey],
            content: "Congratulations!",
            keyPair: issuerKeyPair
        )
        
        #expect(award.kind == 8)
        #expect(award.content == "Congratulations!")
        #expect(award.pubkey == issuerKeyPair.publicKey)
        
        // Check a tag
        let aTag = award.tags.first { $0[0] == "a" }
        #expect(aTag != nil)
        #expect(aTag?[1] == "30009:\(issuerKeyPair.publicKey):test-badge")
        
        // Check p tags
        let pTags = award.tags.filter { $0[0] == "p" }
        #expect(pTags.count == 2)
        #expect(pTags.contains { $0[1] == userKeyPair1.publicKey })
        #expect(pTags.contains { $0[1] == userKeyPair2.publicKey })
        
        #expect(try CoreNostr.verifyEvent(award))
    }
    
    @Test("Create badge award - invalid definition")
    func createBadgeAwardInvalidDefinition() throws {
        let notABadge = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 1, // Wrong kind
            tags: [],
            content: "Not a badge"
        )
        
        #expect(throws: NostrError.self) {
            _ = try NIP58.createBadgeAward(
                badgeDefinition: notABadge,
                awardedTo: [userKeyPair1.publicKey],
                keyPair: issuerKeyPair
            )
        }
    }
    
    @Test("Create profile badges")
    func createProfileBadges() throws {
        let definition1 = try NIP58.createBadgeDefinition(
            identifier: "badge1",
            keyPair: issuerKeyPair
        )
        
        let award1 = try NIP58.createBadgeAward(
            badgeDefinition: definition1,
            awardedTo: [userKeyPair1.publicKey],
            keyPair: issuerKeyPair
        )
        
        let definition2 = try NIP58.createBadgeDefinition(
            identifier: "badge2",
            keyPair: issuerKeyPair
        )
        
        let award2 = try NIP58.createBadgeAward(
            badgeDefinition: definition2,
            awardedTo: [userKeyPair1.publicKey],
            keyPair: issuerKeyPair
        )
        
        let badgeDisplay1 = try NIP58.BadgeDisplay(definition: definition1, award: award1)
        let badgeDisplay2 = try NIP58.BadgeDisplay(definition: definition2, award: award2)
        
        let profileBadges = try NIP58.createProfileBadges(
            badges: [badgeDisplay1, badgeDisplay2],
            keyPair: userKeyPair1
        )
        
        #expect(profileBadges.kind == 30008)
        #expect(profileBadges.pubkey == userKeyPair1.publicKey)
        
        // Check d tag
        let dTag = profileBadges.tags.first { $0[0] == "d" }
        #expect(dTag?[1] == "profile_badges")
        
        // Check alternating a and e tags
        let aTags = profileBadges.tags.filter { $0[0] == "a" }
        let eTags = profileBadges.tags.filter { $0[0] == "e" }
        #expect(aTags.count == 2)
        #expect(eTags.count == 2)
        
        #expect(try CoreNostr.verifyEvent(profileBadges))
    }
    
    @Test("Badge display creation")
    func badgeDisplayCreation() throws {
        let definition = try NIP58.createBadgeDefinition(
            identifier: "test-badge",
            keyPair: issuerKeyPair
        )
        
        let award = try NIP58.createBadgeAward(
            badgeDefinition: definition,
            awardedTo: [userKeyPair1.publicKey],
            keyPair: issuerKeyPair
        )
        
        let display = try NIP58.BadgeDisplay(definition: definition, award: award)
        #expect(display.badgeDefinitionTag == "30009:\(issuerKeyPair.publicKey):test-badge")
        #expect(display.badgeAwardEventId == award.id)
    }
    
    @Test("Parse badge definition")
    func parseBadgeDefinition() throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [
                ["d", "my-badge"],
                ["name", "My Badge"],
                ["description", "A test badge"],
                ["image", "https://example.com/badge.png"],
                ["thumb", "https://example.com/badge-32.png", "32x32"],
                ["thumb", "https://example.com/badge-64.png", "64x64"],
                ["thumb", "https://example.com/badge-unsized.png"]
            ],
            content: ""
        )
        
        let definition = try #require(NIP58.parseBadgeDefinition(from: event))
        #expect(definition.identifier == "my-badge")
        #expect(definition.name == "My Badge")
        #expect(definition.description == "A test badge")
        #expect(definition.image == "https://example.com/badge.png")
        #expect(definition.thumbnails == [
            NIP58.BadgeImage(url: "https://example.com/badge-32.png", width: 32, height: 32),
            NIP58.BadgeImage(url: "https://example.com/badge-64.png", width: 64, height: 64),
            NIP58.BadgeImage(url: "https://example.com/badge-unsized.png")
        ])
        #expect(definition.issuer == issuerKeyPair.publicKey)
        #expect(definition.coordinate == "30009:\(issuerKeyPair.publicKey):my-badge")
    }
    
    @Test("Parse badge award")
    func parseBadgeAward() throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 8,
            tags: [
                ["a", "30009:\(issuerKeyPair.publicKey):badge-id"],
                ["p", userKeyPair1.publicKey],
                ["p", userKeyPair2.publicKey]
            ],
            content: "Well done!"
        )
        
        let award = NIP58.parseBadgeAward(from: event)
        #expect(award != nil)
        #expect(award?.badgeReference == "30009:\(issuerKeyPair.publicKey):badge-id")
        #expect(award?.awardedTo.count == 2)
        #expect(award?.awardedTo.contains(userKeyPair1.publicKey) == true)
        #expect(award?.awardedTo.contains(userKeyPair2.publicKey) == true)
        #expect(award?.message == "Well done!")
        #expect(award?.awarder == issuerKeyPair.publicKey)
    }
    
    @Test("Parse profile badges")
    func parseProfileBadges() throws {
        let event = NostrEvent(
            pubkey: userKeyPair1.publicKey,
            kind: 30008,
            tags: [
                ["d", "profile_badges"],
                ["a", "30009:issuer1:badge1"],
                ["e", "award-event-id-1"],
                ["a", "30009:issuer2:badge2"],
                ["e", "award-event-id-2"]
            ],
            content: ""
        )
        
        let badges = NIP58.parseProfileBadges(from: event)
        #expect(badges?.count == 2)
        #expect(badges?[0].badgeDefinitionTag == "30009:issuer1:badge1")
        #expect(badges?[0].badgeAwardEventId == "award-event-id-1")
        #expect(badges?[1].badgeDefinitionTag == "30009:issuer2:badge2")
        #expect(badges?[1].badgeAwardEventId == "award-event-id-2")
    }
    
    @Test("Invalid badge parsing")
    func invalidBadgeParsing() throws {
        // Wrong kind
        let wrongKind = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 1,
            tags: [["d", "badge"]],
            content: ""
        )
        #expect(NIP58.parseBadgeDefinition(from: wrongKind) == nil)
        
        // Missing d tag
        let missingD = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [],
            content: ""
        )
        #expect(NIP58.parseBadgeDefinition(from: missingD) == nil)
        
        // Award without p tags
        let noPTags = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 8,
            tags: [["a", "30009:\(issuerKeyPair.publicKey):badge"]],
            content: ""
        )
        #expect(NIP58.parseBadgeAward(from: noPTags) == nil)
    }
    
    @Test("Badge filters")
    func badgeFilters() throws {
        let defFilter = Filter.badgeDefinitions(
            issuers: [issuerKeyPair.publicKey]
        )
        #expect(defFilter.kinds == [30009])
        #expect(defFilter.authors == [issuerKeyPair.publicKey])
        
        let awardFilter = Filter.badgeAwards(
            awarders: [issuerKeyPair.publicKey],
            recipients: [userKeyPair1.publicKey],
            limit: 50
        )
        #expect(awardFilter.kinds == [8])
        #expect(awardFilter.authors == [issuerKeyPair.publicKey])
        #expect(awardFilter.p == [userKeyPair1.publicKey])
        #expect(awardFilter.limit == 50)
        
        let profileFilter = Filter.profileBadges(
            pubkeys: [userKeyPair1.publicKey, userKeyPair2.publicKey]
        )
        #expect(profileFilter.kinds == [30008])
        #expect(profileFilter.authors?.count == 2)
    }
    
    @Test("Complete badge flow")
    func completeBadgeFlow() throws {
        // 1. Create badge definition
        let definition = try NIP58.createBadgeDefinition(
            identifier: "early-adopter",
            name: "Early Adopter",
            description: "One of the first users",
            image: "https://example.com/early-adopter.png",
            keyPair: issuerKeyPair
        )
        
        // 2. Award badge to users
        let award = try NIP58.createBadgeAward(
            badgeDefinition: definition,
            awardedTo: [userKeyPair1.publicKey],
            content: "Thanks for being an early adopter!",
            keyPair: issuerKeyPair
        )
        
        // 3. User displays badge on profile
        let display = try NIP58.BadgeDisplay(definition: definition, award: award)
        let profileBadges = try NIP58.createProfileBadges(
            badges: [display],
            keyPair: userKeyPair1
        )
        
        // Verify all events
        #expect(try CoreNostr.verifyEvent(definition))
        #expect(try CoreNostr.verifyEvent(award))
        #expect(try CoreNostr.verifyEvent(profileBadges))
        
        // Parse them back
        let parsedDef = NIP58.parseBadgeDefinition(from: definition)
        #expect(parsedDef?.name == "Early Adopter")
        
        let parsedAward = NIP58.parseBadgeAward(from: award)
        #expect(parsedAward?.awardedTo.contains(userKeyPair1.publicKey) == true)
        
        let parsedProfile = NIP58.parseProfileBadges(from: profileBadges)
        #expect(parsedProfile?.count == 1)
    }

    // MARK: - Thumbnails

    @Test("NIP-58's own badge definition")
    func specExampleDefinition() throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [
                ["d", "bravery"],
                ["name", "Medal of Bravery"],
                ["description", "Awarded to users demonstrating bravery"],
                ["image", "https://nostr.academy/awards/bravery.png", "1024x1024"],
                ["thumb", "https://nostr.academy/awards/bravery_256x256.png", "256x256"]
            ],
            content: ""
        )

        let definition = try #require(NIP58.parseBadgeDefinition(from: event))
        #expect(definition.name == "Medal of Bravery")
        #expect(definition.image == "https://nostr.academy/awards/bravery.png")
        #expect(definition.thumbnails == [NIP58.BadgeImage(url: "https://nostr.academy/awards/bravery_256x256.png", width: 256, height: 256)])
    }

    @Test("A definition written by this library reads back with its thumbnails")
    func thumbnailRoundTrip() throws {
        let event = try NIP58.createBadgeDefinition(
            identifier: "sizes",
            thumbnails: [.xlarge: "https://example.com/256.png", .tiny: "https://example.com/16.png"],
            keyPair: issuerKeyPair
        )

        #expect(NIP58.parseBadgeDefinition(from: event)?.thumbnails == [
            NIP58.BadgeImage(url: "https://example.com/16.png", width: 16, height: 16),
            NIP58.BadgeImage(url: "https://example.com/256.png", width: 256, height: 256)
        ])
    }

    @Test("Thumbnails written dimensions-first, as this library used to, are still read")
    func legacyThumbnailOrder() throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [["d", "old"], ["thumb", "32x32", "https://example.com/badge-32.png"]],
            content: ""
        )

        #expect(NIP58.parseBadgeDefinition(from: event)?.thumbnails == [NIP58.BadgeImage(url: "https://example.com/badge-32.png", width: 32, height: 32)])
    }

    @Test("Dimensions that are no dimensions leave a thumbnail without them", arguments: ["", "big", "32", "32x", "x32", "0x0", "-1x5", "32x32x32"])
    func unusableDimensions(dimensions: String) throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [["d", "odd"], ["thumb", "https://example.com/badge.png", dimensions]],
            content: ""
        )

        #expect(NIP58.parseBadgeDefinition(from: event)?.thumbnails == [NIP58.BadgeImage(url: "https://example.com/badge.png")])
    }

    @Test("The thumbnail for a space is the smallest that fills it, else the largest")
    func thumbnailForWidth() throws {
        let event = NostrEvent(
            pubkey: issuerKeyPair.publicKey,
            kind: 30009,
            tags: [
                ["d", "sizes"],
                ["thumb", "https://example.com/unsized.png"],
                ["thumb", "https://example.com/256.png", "256x256"],
                ["thumb", "https://example.com/32.png", "32x32"],
                ["thumb", "https://example.com/64.png", "64x64"]
            ],
            content: ""
        )
        let definition = try #require(NIP58.parseBadgeDefinition(from: event))

        #expect(definition.thumbnail(forWidth: 16)?.url == "https://example.com/32.png")
        #expect(definition.thumbnail(forWidth: 32)?.url == "https://example.com/32.png")
        #expect(definition.thumbnail(forWidth: 33)?.url == "https://example.com/64.png")
        #expect(definition.thumbnail(forWidth: 200)?.url == "https://example.com/256.png")
        #expect(definition.thumbnail(forWidth: 1000)?.url == "https://example.com/256.png")

        let unsizedOnly = NostrEvent(pubkey: issuerKeyPair.publicKey, kind: 30009, tags: [["d", "x"], ["thumb", "https://example.com/unsized.png"]], content: "")
        #expect(NIP58.parseBadgeDefinition(from: unsizedOnly)?.thumbnail(forWidth: 64)?.url == "https://example.com/unsized.png")

        let none = NostrEvent(pubkey: issuerKeyPair.publicKey, kind: 30009, tags: [["d", "x"]], content: "")
        #expect(NIP58.parseBadgeDefinition(from: none)?.thumbnail(forWidth: 64) == nil)
        #expect(NIP58.parseBadgeDefinition(from: none)?.thumbnails.isEmpty == true)
    }

    // MARK: - Who may award

    @Test("Only the key that defined a badge awards it")
    func onlyTheIssuerAwards() throws {
        let definition = try NIP58.createBadgeDefinition(identifier: "bravery", keyPair: issuerKeyPair)

        #expect(throws: NostrError.self) {
            try NIP58.createBadgeAward(badgeDefinition: definition, awardedTo: [userKeyPair1.publicKey], keyPair: userKeyPair1)
        }

        // What someone else publishes as an "award" of the issuer's badge to themselves:
        let forged = try userKeyPair1.signEvent(NostrEvent(
            pubkey: userKeyPair1.publicKey,
            kind: 8,
            tags: [["a", "30009:\(issuerKeyPair.publicKey):bravery"], ["p", userKeyPair1.publicKey]],
            content: ""
        ))
        #expect(NIP58.parseBadgeAward(from: forged) == nil)
        #expect(throws: NostrError.self) {
            try NIP58.BadgeDisplay(definition: definition, award: forged)
        }
    }

    @Test("An award names somebody")
    func awardNeedsRecipients() throws {
        let definition = try NIP58.createBadgeDefinition(identifier: "bravery", keyPair: issuerKeyPair)

        #expect(throws: NostrError.self) {
            try NIP58.createBadgeAward(badgeDefinition: definition, awardedTo: [], keyPair: issuerKeyPair)
        }
    }

    @Test("What is not the address of a badge definition has no issuer", arguments: [
        "", "30009", "30009:", "30009:abc:bravery", "1:b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9:bravery",
        "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9"
    ])
    func notABadgeAddress(coordinate: String) {
        #expect(NIP58.issuer(ofBadgeAt: coordinate) == nil)
    }

    @Test("The issuer is read from a badge's address, whatever its identifier holds")
    func issuerOfAddress() {
        let issuer = "b0635d6a9851d3aed0cd6c495b282167acf761729078d975fc341b22650b07b9"
        #expect(NIP58.issuer(ofBadgeAt: "30009:\(issuer):bravery") == issuer)
        #expect(NIP58.issuer(ofBadgeAt: "30009:\(issuer):with:colons") == issuer)
        #expect(NIP58.issuer(ofBadgeAt: "30009:\(issuer):") == issuer)
    }

    @Test("A display pairs a badge with an award of that badge, not of another")
    func displayNeedsMatchingAward() throws {
        let bravery = try NIP58.createBadgeDefinition(identifier: "bravery", keyPair: issuerKeyPair)
        let honor = try NIP58.createBadgeDefinition(identifier: "honor", keyPair: issuerKeyPair)
        let honorAward = try NIP58.createBadgeAward(badgeDefinition: honor, awardedTo: [userKeyPair1.publicKey], keyPair: issuerKeyPair)

        #expect(throws: NostrError.self) {
            try NIP58.BadgeDisplay(definition: bravery, award: honorAward)
        }
        #expect(throws: Never.self) {
            try NIP58.BadgeDisplay(definition: honor, award: honorAward)
        }
    }

    // MARK: - Profile badges

    @Test("A profile that shows no badges has an empty list, not no list")
    func emptyProfileBadges() throws {
        let event = try NIP58.createProfileBadges(badges: [], keyPair: userKeyPair1)

        #expect(event.tags == [["d", "profile_badges"]])
        #expect(NIP58.parseProfileBadges(from: event) == [])
    }

    @Test("What is not a profile badges event has no list")
    func notProfileBadges() {
        let otherIdentifier = NostrEvent(pubkey: userKeyPair1.publicKey, kind: 30008, tags: [["d", "something-else"]], content: "")
        let otherKind = NostrEvent(pubkey: userKeyPair1.publicKey, kind: 30009, tags: [["d", "profile_badges"]], content: "")

        #expect(NIP58.parseProfileBadges(from: otherIdentifier) == nil)
        #expect(NIP58.parseProfileBadges(from: otherKind) == nil)
    }

    @Test("Only an e tag right behind its a tag makes a badge")
    func unpairedTagsAreIgnored() {
        let event = NostrEvent(
            pubkey: userKeyPair1.publicKey,
            kind: 30008,
            tags: [
                ["d", "profile_badges"],
                ["e", "award-without-definition"],
                ["a", "30009:issuer:lonely"],
                ["a", "30009:issuer:first"],
                ["e", "award-1", "wss://nostr.academy"],
                ["e", "award-without-definition-2"],
                ["a", "30009:issuer:interrupted"],
                ["client", "something"],
                ["e", "award-after-interruption"],
                ["a", "30009:issuer:second"],
                ["e", "award-2", ""],
                ["a", "30009:issuer:trailing"]
            ],
            content: ""
        )

        #expect(NIP58.parseProfileBadges(from: event) == [
            NIP58.BadgeDisplay(badgeDefinitionTag: "30009:issuer:first", badgeAwardEventId: "award-1", relayHint: "wss://nostr.academy"),
            NIP58.BadgeDisplay(badgeDefinitionTag: "30009:issuer:second", badgeAwardEventId: "award-2")
        ])
    }

    @Test("A relay hint is written with the award, and read back")
    func relayHintRoundTrip() throws {
        let definition = try NIP58.createBadgeDefinition(identifier: "bravery", keyPair: issuerKeyPair)
        let award = try NIP58.createBadgeAward(badgeDefinition: definition, awardedTo: [userKeyPair1.publicKey], keyPair: issuerKeyPair)
        let display = try NIP58.BadgeDisplay(definition: definition, award: award, relayHint: "wss://nostr.academy")

        let event = try NIP58.createProfileBadges(badges: [display], keyPair: userKeyPair1)

        #expect(event.tags == [
            ["d", "profile_badges"],
            ["a", "30009:\(issuerKeyPair.publicKey):bravery"],
            ["e", award.id, "wss://nostr.academy"]
        ])
        #expect(NIP58.parseProfileBadges(from: event) == [display])
    }

    @Test("A badge on a profile holds up only with the award it names, to that profile's owner")
    func profileBadgeHoldsUp() throws {
        let definition = try NIP58.createBadgeDefinition(identifier: "bravery", keyPair: issuerKeyPair)
        let award = try NIP58.createBadgeAward(badgeDefinition: definition, awardedTo: [userKeyPair1.publicKey], keyPair: issuerKeyPair)
        let display = try NIP58.BadgeDisplay(definition: definition, award: award)

        #expect(NIP58.isAwarded(display, by: award, to: userKeyPair1.publicKey))

        // Somebody the badge was not awarded to lists it on their profile.
        #expect(!NIP58.isAwarded(display, by: award, to: userKeyPair2.publicKey))

        // A profile names a real award next to another badge's address.
        let other = NIP58.BadgeDisplay(badgeDefinitionTag: "30009:\(issuerKeyPair.publicKey):honor", badgeAwardEventId: award.id)
        #expect(!NIP58.isAwarded(other, by: award, to: userKeyPair1.publicKey))

        // Another event than the one the profile names.
        let secondAward = try NIP58.createBadgeAward(badgeDefinition: definition, awardedTo: [userKeyPair1.publicKey], content: "again", keyPair: issuerKeyPair)
        #expect(!NIP58.isAwarded(display, by: secondAward, to: userKeyPair1.publicKey))

        // An "award" the recipient signed for themselves.
        let forged = try userKeyPair1.signEvent(NostrEvent(
            pubkey: userKeyPair1.publicKey,
            kind: 8,
            tags: [["a", definition.coordinate ?? ""], ["p", userKeyPair1.publicKey]],
            content: ""
        ))
        let forgedDisplay = NIP58.BadgeDisplay(badgeDefinitionTag: "30009:\(issuerKeyPair.publicKey):bravery", badgeAwardEventId: forged.id)
        #expect(!NIP58.isAwarded(forgedDisplay, by: forged, to: userKeyPair1.publicKey))
    }

    // MARK: - Filters

    @Test("The definitions filter asks for the identifiers it is given")
    func definitionFilterIdentifiers() {
        let filter = Filter.badgeDefinitions(issuers: [issuerKeyPair.publicKey], identifiers: ["bravery", "honor"])

        #expect(filter.kinds == [30009])
        #expect(filter.authors == [issuerKeyPair.publicKey])
        #expect(filter.tags == ["d": ["bravery", "honor"]])
        #expect(Filter.badgeDefinitions(issuers: [issuerKeyPair.publicKey]).tags == nil)
    }
}
