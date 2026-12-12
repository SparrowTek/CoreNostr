import Testing
@testable import CoreNostr
import Foundation

@Suite("NIP-11: Relay Information Document Tests")
struct NIP11Tests {
    
    @Test("RelayInformation JSON encoding/decoding")
    func testRelayInformationCoding() throws {
        let relayInfo = RelayInformation(
            name: "Test Relay",
            description: "A test relay for Nostr",
            pubkey: "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d",
            contact: "admin@testrelay.com",
            supportedNips: [1, 2, 4, 9, 11, 12, 15, 16, 20, 22],
            software: "test-relay",
            version: "1.0.0",
            limitation: RelayLimitation(
                maxMessageLength: 16384,
                maxSubscriptions: 20,
                maxFilters: 100,
                maxLimit: 5000,
                authRequired: false,
                paymentRequired: false
            ),
            retentionPolicy: [
                RetentionPolicy(time: 3600, kinds: [0, 3]),
                RetentionPolicy(count: 1000, kinds: [1])
            ],
            relayCountries: ["US", "CA"],
            languageTags: ["en", "es"],
            tags: ["bitcoin", "lightning"],
            postingPolicy: "https://testrelay.com/policy",
            paymentsUrl: "https://testrelay.com/payments",
            fees: RelayFees(
                admission: [RelayFee(amount: 1000, unit: "msats")],
                publication: [RelayFee(amount: 100, unit: "msats", kinds: [4])]
            ),
            icon: "https://testrelay.com/icon.png"
        )
        
        // Encode to JSON
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonData = try encoder.encode(relayInfo)
        let jsonString = String(decoding: jsonData, as: UTF8.self)
        
        // Verify JSON structure
        #expect(jsonString.contains("\"name\":\"Test Relay\""))
        #expect(jsonString.contains("\"supported_nips\":[1,2,4,9,11,12,15,16,20,22]"))
        #expect(jsonString.contains("\"max_message_length\":16384"))
        #expect(jsonString.contains("\"relay_countries\":[\"US\",\"CA\"]"))
        
        // Decode back
        let decoder = JSONDecoder()
        let decodedInfo = try decoder.decode(RelayInformation.self, from: jsonData)
        
        #expect(decodedInfo.name == relayInfo.name)
        #expect(decodedInfo.supportedNips == relayInfo.supportedNips)
        #expect(decodedInfo.limitation?.maxMessageLength == 16384)
        #expect(decodedInfo.fees?.publication?.first?.amount == 100)
    }
    
    @Test("RelayInformation minimal JSON")
    func testMinimalRelayInformation() throws {
        // Test with minimal required fields
        let json = """
        {
            "name": "Minimal Relay",
            "description": "A minimal relay"
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.name == "Minimal Relay")
        #expect(relayInfo.description == "A minimal relay")
        #expect(relayInfo.supportedNips == nil)
        #expect(relayInfo.limitation == nil)
    }
    
    @Test("RelayLimitation functionality")
    func testRelayLimitation() {
        let limitation = RelayLimitation(
            maxMessageLength: 65536,
            maxSubscriptions: 10,
            maxFilters: 50,
            minPowDifficulty: 20,
            authRequired: true,
            paymentRequired: false,
            restrictedWrites: true,
            createdAtLowerLimit: 1600000000,
            createdAtUpperLimit: 2000000000
        )
        
        #expect(limitation.maxMessageLength == 65536)
        #expect(limitation.authRequired == true)
        #expect(limitation.minPowDifficulty == 20)
        #expect(limitation.restrictedWrites == true)
    }
    
    @Test("RetentionPolicy functionality")
    func testRetentionPolicy() {
        let timePolicy = RetentionPolicy(time: 86400) // 24 hours
        let countPolicy = RetentionPolicy(count: 10000)
        let kindsPolicy = RetentionPolicy(time: 3600, kinds: [0, 1, 2])
        
        #expect(timePolicy.time == 86400)
        #expect(timePolicy.count == nil)
        #expect(timePolicy.kinds == nil)
        
        #expect(countPolicy.count == 10000)
        #expect(countPolicy.time == nil)
        
        #expect(kindsPolicy.time == 3600)
        #expect(kindsPolicy.kinds == [0, 1, 2])
    }
    
    @Test("RelayFees structure")
    func testRelayFees() {
        let fees = RelayFees(
            admission: [
                RelayFee(amount: 5000, unit: "msats"),
                RelayFee(amount: 1, unit: "USD")
            ],
            subscription: [
                RelayFee(amount: 1000, unit: "msats", period: 86400)
            ],
            publication: [
                RelayFee(amount: 100, unit: "msats", kinds: [1]),
                RelayFee(amount: 500, unit: "msats", kinds: [4])
            ]
        )
        
        #expect(fees.admission?.count == 2)
        #expect(fees.admission?[0].amount == 5000)
        #expect(fees.admission?[0].unit == "msats")
        #expect(fees.subscription?[0].period == 86400)
        #expect(fees.publication?[1].kinds == [4])
    }
    
    @Test("Helper methods")
    func testHelperMethods() {
        let relayInfo = RelayInformation(
            name: "Test Relay",
            supportedNips: [1, 2, 9, 11],
            limitation: RelayLimitation(
                minPowDifficulty: 15,
                authRequired: true,
                paymentRequired: false
            ),
            fees: RelayFees(
                admission: [RelayFee(amount: 1000, unit: "msats")]
            )
        )
        
        // Test NIP support checking
        #expect(relayInfo.supports(nip: 1))
        #expect(relayInfo.supports(nip: 11))
        #expect(!relayInfo.supports(nip: 99))
        
        // Test limitation checks
        #expect(relayInfo.hasLimitations)
        #expect(relayInfo.requiresAuth)
        #expect(relayInfo.requiresPayment) // Has fees
        #expect(relayInfo.minimumPoWDifficulty == 15)
        
        // Test without limitations
        let unlimitedRelay = RelayInformation(name: "Unlimited")
        #expect(!unlimitedRelay.hasLimitations)
        #expect(!unlimitedRelay.requiresAuth)
        #expect(!unlimitedRelay.requiresPayment)
        #expect(unlimitedRelay.minimumPoWDifficulty == nil)
    }
    
    @Test("Common NIP support checking")
    func testCommonNIPSupport() {
        let relayInfo = RelayInformation(
            name: "Test Relay",
            supportedNips: [1, 2, 5, 9, 10, 11, 13]
        )
        
        #expect(relayInfo.supports(.basicProtocol))
        #expect(relayInfo.supports(.followLists))
        #expect(relayInfo.supports(.dns))
        #expect(relayInfo.supports(.eventDeletion))
        #expect(relayInfo.supports(.replyThreading))
        #expect(relayInfo.supports(.relayInfo))
        #expect(relayInfo.supports(.proofOfWork))
        
        #expect(!relayInfo.supports(.openTimestamps))
        #expect(!relayInfo.supports(.encryptedDM))
        #expect(!relayInfo.supports(.webAuth))
    }
    
    @Test("JSON with snake_case fields")
    func testSnakeCaseJSON() throws {
        let json = """
        {
            "name": "Snake Case Relay",
            "supported_nips": [1, 2, 3],
            "limitation": {
                "max_message_length": 32768,
                "max_subscriptions": 50,
                "auth_required": true,
                "payment_required": false,
                "min_pow_difficulty": 10,
                "created_at_lower_limit": 1600000000
            },
            "retention": [
                {"time": 3600, "kinds": [0]}
            ],
            "relay_countries": ["US"],
            "language_tags": ["en"],
            "posting_policy": "https://example.com/policy",
            "payments_url": "https://example.com/pay"
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.name == "Snake Case Relay")
        #expect(relayInfo.supportedNips == [1, 2, 3])
        #expect(relayInfo.limitation?.maxMessageLength == 32768)
        #expect(relayInfo.limitation?.authRequired == true)
        #expect(relayInfo.limitation?.minPowDifficulty == 10)
        #expect(relayInfo.retentionPolicy?.first?.time == 3600)
        #expect(relayInfo.relayCountries == ["US"])
        #expect(relayInfo.languageTags == ["en"])
        #expect(relayInfo.postingPolicy == "https://example.com/policy")
        #expect(relayInfo.paymentsUrl == "https://example.com/pay")
    }
    
    @Test("Empty relay information")
    func testEmptyRelayInformation() throws {
        let json = "{}"
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.name == nil)
        #expect(relayInfo.description == nil)
        #expect(relayInfo.supportedNips == nil)
        #expect(!relayInfo.hasLimitations)
        #expect(!relayInfo.requiresAuth)
        #expect(!relayInfo.requiresPayment)
    }
    
    // MARK: - Extended Encoding/Decoding Tests
    
    @Test("Complete round-trip encoding/decoding")
    func testCompleteRoundTripEncoding() throws {
        // Create a fully populated relay information
        let original = RelayInformation(
            name: "Complete Test Relay",
            description: "A relay with all fields populated",
            pubkey: "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d",
            contact: "mailto:admin@relay.example.com",
            supportedNips: [1, 2, 4, 5, 9, 11, 12, 13, 15, 16, 20, 22, 26, 28, 33, 40],
            software: "custom-relay",
            version: "2.5.3",
            limitation: RelayLimitation(
                maxMessageLength: 32768,
                maxSubscriptions: 50,
                maxFilters: 200,
                maxLimit: 10000,
                minPowDifficulty: 16,
                authRequired: false,
                paymentRequired: true,
                restrictedWrites: false,
                createdAtLowerLimit: 1609459200,
                createdAtUpperLimit: nil
            ),
            retentionPolicy: [
                RetentionPolicy(time: 86400, kinds: [0, 3]),
                RetentionPolicy(count: 5000, kinds: [1, 2]),
                RetentionPolicy(time: 3600)
            ],
            relayCountries: ["US", "CA", "EU", "JP"],
            languageTags: ["en", "es", "fr", "ja"],
            tags: ["bitcoin", "lightning", "nostr", "verified"],
            postingPolicy: "https://relay.example.com/policy.html",
            paymentsUrl: "https://relay.example.com/payments",
            fees: RelayFees(
                admission: [
                    RelayFee(amount: 5000, unit: "msats"),
                    RelayFee(amount: 5, unit: "USD")
                ],
                subscription: [
                    RelayFee(amount: 1000, unit: "msats", period: 86400),
                    RelayFee(amount: 10000, unit: "msats", period: 2592000)
                ],
                publication: [
                    RelayFee(amount: 100, unit: "msats", kinds: [1, 2]),
                    RelayFee(amount: 500, unit: "msats", kinds: [4]),
                    RelayFee(amount: 1000, unit: "msats", kinds: [7])
                ]
            ),
            icon: "https://relay.example.com/icon.svg"
        )
        
        // Encode to JSON
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let jsonData = try encoder.encode(original)
        
        // Decode back
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(RelayInformation.self, from: jsonData)
        
        // Verify all fields match
        #expect(decoded.name == original.name)
        #expect(decoded.description == original.description)
        #expect(decoded.pubkey == original.pubkey)
        #expect(decoded.contact == original.contact)
        #expect(decoded.supportedNips == original.supportedNips)
        #expect(decoded.software == original.software)
        #expect(decoded.version == original.version)
        
        // Verify limitation
        #expect(decoded.limitation?.maxMessageLength == original.limitation?.maxMessageLength)
        #expect(decoded.limitation?.maxSubscriptions == original.limitation?.maxSubscriptions)
        #expect(decoded.limitation?.maxFilters == original.limitation?.maxFilters)
        #expect(decoded.limitation?.maxLimit == original.limitation?.maxLimit)
        #expect(decoded.limitation?.minPowDifficulty == original.limitation?.minPowDifficulty)
        #expect(decoded.limitation?.authRequired == original.limitation?.authRequired)
        #expect(decoded.limitation?.paymentRequired == original.limitation?.paymentRequired)
        #expect(decoded.limitation?.restrictedWrites == original.limitation?.restrictedWrites)
        #expect(decoded.limitation?.createdAtLowerLimit == original.limitation?.createdAtLowerLimit)
        
        // Verify retention policies
        #expect(decoded.retentionPolicy?.count == 3)
        #expect(decoded.retentionPolicy?[0].time == 86400)
        #expect(decoded.retentionPolicy?[0].kinds == [0, 3])
        #expect(decoded.retentionPolicy?[1].count == 5000)
        #expect(decoded.retentionPolicy?[1].kinds == [1, 2])
        
        // Verify arrays
        #expect(decoded.relayCountries == original.relayCountries)
        #expect(decoded.languageTags == original.languageTags)
        #expect(decoded.tags == original.tags)
        
        // Verify URLs
        #expect(decoded.postingPolicy == original.postingPolicy)
        #expect(decoded.paymentsUrl == original.paymentsUrl)
        #expect(decoded.icon == original.icon)
        
        // Verify fees
        #expect(decoded.fees?.admission?.count == 2)
        #expect(decoded.fees?.subscription?.count == 2)
        #expect(decoded.fees?.publication?.count == 3)
    }
    
    @Test("Real-world relay JSON examples")
    func testRealWorldRelayJSON() throws {
        // Example from a Damus-style relay
        let damusStyleJSON = """
        {
            "name": "damus.io",
            "description": "A fast and reliable nostr relay",
            "supported_nips": [1, 2, 4, 9, 11, 12, 15, 16, 20, 22, 26, 28, 33, 40],
            "software": "git+https://github.com/damus-io/strfry.git",
            "version": "0.9.6",
            "limitation": {
                "max_message_length": 1048576,
                "max_subscriptions": 20,
                "max_filters": 100,
                "max_limit": 5000,
                "payment_required": false,
                "auth_required": false
            },
            "relay_countries": ["US"],
            "payments_url": "https://damus.io/purple",
            "fees": {
                "admission": [{"amount": 0, "unit": "msats"}]
            }
        }
        """
        
        let decoder = JSONDecoder()
        let damusRelay = try decoder.decode(RelayInformation.self, from: Data(damusStyleJSON.utf8))
        
        #expect(damusRelay.name == "damus.io")
        #expect(damusRelay.supportedNips?.contains(1) == true)
        #expect(damusRelay.limitation?.maxMessageLength == 1048576)
        #expect(damusRelay.limitation?.paymentRequired == false)
        
        // Example from a paid relay
        let paidRelayJSON = """
        {
            "name": "premium.nostr.wine",
            "description": "Premium paid relay with spam protection",
            "supported_nips": [1, 2, 4, 9, 11, 12, 13, 15, 16, 20, 22, 26, 28, 33, 40, 42],
            "limitation": {
                "max_message_length": 65536,
                "max_subscriptions": 100,
                "payment_required": true,
                "min_pow_difficulty": 0,
                "auth_required": true
            },
            "fees": {
                "admission": [
                    {"amount": 21000, "unit": "sats"}
                ],
                "publication": [
                    {"amount": 0, "unit": "msats"}
                ]
            },
            "payments_url": "https://nostr.wine/invoices"
        }
        """
        
        let paidRelay = try decoder.decode(RelayInformation.self, from: Data(paidRelayJSON.utf8))
        
        #expect(paidRelay.limitation?.paymentRequired == true)
        #expect(paidRelay.limitation?.authRequired == true)
        #expect(paidRelay.fees?.admission?.first?.amount == 21000)
        #expect(paidRelay.fees?.admission?.first?.unit == "sats")
    }
    
    @Test("What is no JSON object is no relay information document", arguments: [
        "{name: \"Invalid\"}",
        "{\"name\": \"Test\"",
        "[]",
        "\"relay\"",
        "null",
        "",
        "<html><body>502 Bad Gateway</body></html>"
    ])
    func testNotADocument(json: String) {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8))
        }
    }

    @Test("A member of another shape counts as missing, and the rest is still read")
    func testMembersOfAnotherShape() throws {
        let json = #"""
        {
          "name": "Odd Relay",
          "description": 42,
          "pubkey": null,
          "contact": ["not", "text"],
          "supported_nips": "not an array",
          "software": {"name": "relay"},
          "limitation": "not an object",
          "retention": {"time": 3600},
          "relay_countries": "US",
          "tags": 7,
          "fees": [],
          "icon": false,
          "version": "1.2.3"
        }
        """#

        let info = try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8))

        #expect(info.name == "Odd Relay")
        #expect(info.version == "1.2.3")
        #expect(info.description == nil)
        #expect(info.pubkey == nil)
        #expect(info.contact == nil)
        #expect(info.supportedNips == nil)
        #expect(info.software == nil)
        #expect(info.limitation == nil)
        #expect(info.retentionPolicy == nil)
        #expect(info.relayCountries == nil)
        #expect(info.tags == nil)
        #expect(info.fees == nil)
        #expect(info.icon == nil)
        #expect(!info.requiresAuth)
    }

    @Test("An odd entry in a list is passed over")
    func testListsWithOddEntries() throws {
        let json = #"""
        {
          "supported_nips": [1, "11", "NIP-42", 50.5, null, 65, {"nip": 9}, [2]],
          "relay_countries": ["US", 7, null, "CA"],
          "language_tags": ["en", ["nested"], "en-419"],
          "tags": [true, "sfw-only"],
          "retention": [{"kinds": [0, 1], "time": 3600}, "forever", {"count": 10}],
          "fees": {
            "admission": [{"amount": 1000, "unit": "msats"}, {"unit": "msats"}, {"amount": "2000", "unit": "sats"}, "free"],
            "subscription": "none",
            "publication": [{"kinds": [4, "x"], "amount": 100, "unit": "msats", "period": "60"}]
          }
        }
        """#

        let info = try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8))

        #expect(info.supportedNips == [1, 11, 65])
        #expect(info.relayCountries == ["US", "CA"])
        #expect(info.languageTags == ["en", "en-419"])
        #expect(info.tags == ["sfw-only"])
        #expect(info.retentionPolicy?.count == 2)
        #expect(info.retentionPolicy?.first?.kinds == [0, 1])
        #expect(info.retentionPolicy?.last?.count == 10)

        let fees = try #require(info.fees)
        #expect(fees.admission?.map(\.amount) == [1000, 2000])
        #expect(fees.admission?.map(\.unit) == ["msats", "sats"])
        #expect(fees.subscription == nil)
        #expect(fees.publication?.first?.kinds == [4])
        #expect(fees.publication?.first?.period == 60)
        #expect(info.requiresPayment)
    }

    @Test("A limit written as text, or of another shape, does not cost the other limits")
    func testLimitationsOfAnotherShape() throws {
        let json = #"""
        {"limitation": {
          "max_message_length": "16384",
          "max_subscriptions": 300.0,
          "max_limit": "not a number",
          "max_subid_length": 100.5,
          "max_event_tags": null,
          "min_pow_difficulty": 30,
          "auth_required": "yes",
          "payment_required": true,
          "default_limit": 500
        }}
        """#

        let limitation = try #require(try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8)).limitation)

        #expect(limitation.maxMessageLength == 16384)
        #expect(limitation.maxSubscriptions == 300)
        #expect(limitation.maxLimit == nil)
        #expect(limitation.maxSubidLength == nil)
        #expect(limitation.maxEventTags == nil)
        #expect(limitation.minPowDifficulty == 30)
        #expect(limitation.authRequired == nil)
        #expect(limitation.paymentRequired == true)
        #expect(limitation.defaultLimit == 500)
    }

    @Test("NIP-11's own example document")
    func testSpecExample() throws {
        let json = #"""
        {
          "name": "JellyFish",
          "description": "Stay Immortal!",
          "banner": "https://image.nostr.build/7fdefea2dec1f1ec25b8ce69362566c13b2b7f13f1726c2e4584f05f64f62496.jpg",
          "pubkey": "bf2bee5281149c7c350f5d12ae32f514c7864ff10805182f4178538c2c421007",
          "contact": "hi@dezh.tech",
          "software": "https://github.com/dezh-tech/immortal",
          "supported_nips": [1, 9, 11, 13, 17, 40, 42, 59, 62, 70],
          "version": "immortal - 0.0.9",
          "relay_countries": ["*"],
          "language_tags": ["*"],
          "tags": [],
          "posting_policy": "https://jellyfish.land/tos.txt",
          "payments_url": "https://jellyfish.land/relay",
          "icon": "https://image.nostr.build/2547e9ec4b23589e09bc7071e0806c3d4293f76284c58ff331a64bce978aaee8.jpg",
          "retention": [],
          "fees": {
            "subscription": [
              {"amount": 3000, "period": 2628003, "unit": "sats"},
              {"amount": 8000, "period": 7884009, "unit": "sats"},
              {"amount": 15000, "period": 15768018, "unit": "sats"},
              {"amount": 28000, "period": 31536036, "unit": "sats"}
            ]
          },
          "limitation": {
            "auth_required": false,
            "max_message_length": 70000,
            "max_subid_length": 256,
            "max_subscriptions": 350,
            "min_pow_difficulty": 0,
            "payment_required": true,
            "restricted_writes": true,
            "max_event_tags": 2000,
            "max_content_length": 70000,
            "created_at_lower_limit": 0,
            "created_at_upper_limit": 2147483647,
            "default_limit": 500,
            "max_limit": 5000
          },
          "privacy_policy": "https://jellyfish.land/privacy.txt",
          "terms_of_service": "https://jellyfish.land/tos.txt"
        }
        """#

        let info = try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8))

        #expect(info.name == "JellyFish")
        #expect(info.banner == "https://image.nostr.build/7fdefea2dec1f1ec25b8ce69362566c13b2b7f13f1726c2e4584f05f64f62496.jpg")
        #expect(info.privacyPolicy == "https://jellyfish.land/privacy.txt")
        #expect(info.termsOfService == "https://jellyfish.land/tos.txt")
        #expect(info.supportedNips == [1, 9, 11, 13, 17, 40, 42, 59, 62, 70])
        #expect(info.retentionPolicy?.isEmpty == true)
        #expect(info.fees?.subscription?.map(\.amount) == [3000, 8000, 15000, 28000])
        #expect(info.limitation?.defaultLimit == 500)
        #expect(info.limitation?.maxLimit == 5000)
        #expect(info.limitation?.createdAtUpperLimit == 2_147_483_647)
        #expect(info.requiresPayment)
        #expect(!info.requiresAuth)
        #expect(info.supports(nip: 42))
    }

    @Test("The banner, the policies and the default limit are written the way they are read")
    func testNewMembersRoundTrip() throws {
        let info = RelayInformation(
            name: "Relay",
            limitation: RelayLimitation(maxLimit: 5000, defaultLimit: 500),
            banner: "https://example.com/banner.jpg",
            privacyPolicy: "https://example.com/privacy.txt",
            termsOfService: "https://example.com/tos.txt"
        )

        let encoded = try JSONEncoder().encode(info)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["banner"] as? String == "https://example.com/banner.jpg")
        #expect(object["privacy_policy"] as? String == "https://example.com/privacy.txt")
        #expect(object["terms_of_service"] as? String == "https://example.com/tos.txt")
        #expect((object["limitation"] as? [String: Any])?["default_limit"] as? Int == 500)

        let decoded = try JSONDecoder().decode(RelayInformation.self, from: encoded)
        #expect(decoded.banner == info.banner)
        #expect(decoded.privacyPolicy == info.privacyPolicy)
        #expect(decoded.termsOfService == info.termsOfService)
        #expect(decoded.limitation?.defaultLimit == 500)
    }
    
    @Test("Special characters in strings")
    func testSpecialCharactersInStrings() throws {
        let json = """
        {
            "name": "Test \\\"Relay\\\" with 'quotes'",
            "description": "Line 1\\nLine 2\\tTabbed\\r\\nWindows line",
            "contact": "admin@relay.com\\u0020(spaces)",
            "tags": ["emoji-🚀", "unicode-你好", "special-<>&"],
            "posting_policy": "https://example.com/policy?param=value&other=true"
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.name == "Test \"Relay\" with 'quotes'")
        #expect(relayInfo.description?.contains("\n") == true)
        #expect(relayInfo.tags?.contains("emoji-🚀") == true)
        #expect(relayInfo.tags?.contains("unicode-你好") == true)
        #expect(relayInfo.postingPolicy?.contains("param=value") == true)
    }
    
    @Test("Large numbers and edge cases")
    func testLargeNumbersAndEdgeCases() throws {
        let json = """
        {
            "limitation": {
                "max_message_length": 2147483647,
                "max_subscriptions": 0,
                "max_filters": 999999,
                "max_limit": 1,
                "min_pow_difficulty": 255,
                "created_at_lower_limit": 0,
                "created_at_upper_limit": 9999999999
            },
            "fees": {
                "admission": [
                    {"amount": 9223372036854775807, "unit": "msats"}
                ],
                "subscription": [
                    {"amount": 0, "unit": "sats", "period": 1}
                ]
            }
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.limitation?.maxMessageLength == 2147483647)
        #expect(relayInfo.limitation?.maxSubscriptions == 0)
        #expect(relayInfo.limitation?.minPowDifficulty == 255)
        #expect(relayInfo.fees?.admission?.first?.amount == 9223372036854775807)
        #expect(relayInfo.fees?.subscription?.first?.period == 1)
    }
    
    @Test("Retention policy variations")
    func testRetentionPolicyVariations() throws {
        let json = """
        {
            "retention": [
                {"time": 3600},
                {"count": 1000},
                {"kinds": [0, 3]},
                {"time": 86400, "kinds": [1, 2]},
                {"count": 5000, "kinds": [4, 5, 6]},
                {"time": 7200, "count": 2000},
                {"time": 604800, "count": 10000, "kinds": [30000, 30001]}
            ]
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.retentionPolicy?.count == 7)
        
        // Verify different retention policy types
        let policies = try #require(relayInfo.retentionPolicy)
        #expect(policies[0].time == 3600)
        #expect(policies[0].count == nil)
        #expect(policies[0].kinds == nil)
        
        #expect(policies[1].time == nil)
        #expect(policies[1].count == 1000)
        
        #expect(policies[2].kinds == [0, 3])
        
        #expect(policies[5].time == 7200)
        #expect(policies[5].count == 2000)
        
        #expect(policies[6].time == 604800)
        #expect(policies[6].count == 10000)
        #expect(policies[6].kinds == [30000, 30001])
    }
    
    @Test("NIP support array edge cases")
    func testNIPSupportArrayEdgeCases() throws {
        let testCases = [
            // Empty array
            ("{\"supported_nips\": []}", []),
            // Single NIP
            ("{\"supported_nips\": [1]}", [1]),
            // Duplicates (should preserve)
            ("{\"supported_nips\": [1, 1, 2, 2]}", [1, 1, 2, 2]),
            // Out of order
            ("{\"supported_nips\": [99, 1, 50, 2]}", [99, 1, 50, 2]),
            // Large NIP numbers
            ("{\"supported_nips\": [1000, 9999, 65535]}", [1000, 9999, 65535])
        ]
        
        let decoder = JSONDecoder()
        
        for (json, expected) in testCases {
            let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
            #expect(relayInfo.supportedNips == expected)
        }
    }
    
    @Test("URL validation in fields")
    func testURLValidationInFields() throws {
        let json = """
        {
            "contact": "nostr:npub1806cg07tjyx350rljetuhejyl2yr5g8a72c53evya2e44h052wws5z4dze",
            "posting_policy": "http://example.com/policy",
            "payments_url": "https://example.com:8080/pay?user=test",
            "icon": "data:image/svg+xml;base64,PHN2ZyB..."
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        #expect(relayInfo.contact?.hasPrefix("nostr:") == true)
        #expect(relayInfo.postingPolicy?.hasPrefix("http://") == true)
        #expect(relayInfo.paymentsUrl?.contains(":8080") == true)
        #expect(relayInfo.icon?.hasPrefix("data:") == true)
    }
    
    @Test("Fee structure completeness")
    func testFeeStructureCompleteness() throws {
        let json = """
        {
            "fees": {
                "admission": [
                    {"amount": 1000, "unit": "msats"},
                    {"amount": 1, "unit": "USD"},
                    {"amount": 1, "unit": "sats"}
                ],
                "subscription": [
                    {"amount": 100, "unit": "msats", "period": 3600},
                    {"amount": 1000, "unit": "msats", "period": 86400},
                    {"amount": 5000, "unit": "msats", "period": 604800}
                ],
                "publication": [
                    {"amount": 10, "unit": "msats"},
                    {"amount": 50, "unit": "msats", "kinds": [1]},
                    {"amount": 100, "unit": "msats", "kinds": [4, 5]},
                    {"amount": 500, "unit": "msats", "kinds": [30000, 30001, 30002]}
                ]
            }
        }
        """
        
        let decoder = JSONDecoder()
        let relayInfo = try decoder.decode(RelayInformation.self, from: Data(json.utf8))
        
        let fees = try #require(relayInfo.fees)
        
        // Verify admission fees
        #expect(fees.admission?.count == 3)
        #expect(fees.admission?[2].unit == "sats")
        
        // Verify subscription fees with periods
        #expect(fees.subscription?.count == 3)
        #expect(fees.subscription?[0].period == 3600)
        #expect(fees.subscription?[2].period == 604800)
        
        // Verify publication fees with kinds
        #expect(fees.publication?.count == 4)
        #expect(fees.publication?[0].kinds == nil)
        #expect(fees.publication?[1].kinds == [1])
        #expect(fees.publication?[3].kinds == [30000, 30001, 30002])
    }

    @Test("A retention policy that names ranges of kinds does not make the whole document unreadable")
    func testRetentionPolicyWithKindRanges() throws {
        // The example in NIP-11.
        let json = """
        {
            "name": "Relay with a retention policy",
            "supported_nips": [1, 11],
            "retention": [
                {"kinds": [0, 1, [5, 7], [40, 49]], "time": 3600},
                {"kinds": [[40000, 49999]], "time": 100},
                {"kinds": [[30000, 39999]], "count": 1000},
                {"time": 3600, "count": 10000},
                {"kinds": [4], "time": null},
                {"kinds": [1, "all the others", [9, 3], [1, 2, 3]], "time": "a while"}
            ]
        }
        """
        
        let information = try JSONDecoder().decode(RelayInformation.self, from: Data(json.utf8))
        let policies = try #require(information.retentionPolicy)
        
        #expect(information.name == "Relay with a retention policy")
        #expect(policies.count == 6)
        #expect(policies[0].kinds == [0, 1])
        #expect(policies[0].kindRanges == [5...7, 40...49])
        #expect(policies[0].time == 3600)
        #expect(policies[1].kinds == [])
        #expect(policies[1].kindRanges == [40000...49999])
        #expect(policies[2].count == 1000)
        #expect(policies[3].kinds == nil)
        #expect(policies[3].kindRanges == nil)
        #expect(policies[4].time == nil)
        // What cannot be read is passed over, and the rest is kept.
        #expect(policies[5].kinds == [1])
        #expect(policies[5].kindRanges == nil)
        #expect(policies[5].time == nil)
        
        #expect(policies[0].applies(toKind: 6))
        #expect(policies[0].applies(toKind: 1))
        #expect(!policies[0].applies(toKind: 8))
        #expect(policies[3].applies(toKind: 12345))
    }
    
    @Test("A retention policy is written the way it is read")
    func testRetentionPolicyRoundTrip() throws {
        let policy = RetentionPolicy(time: 3600, kinds: [0, 1], kindRanges: [5...7])
        
        let data = try JSONEncoder().encode(policy)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        #expect(object == ["time": 3600, "kinds": [0, 1, [5, 7]]] as NSDictionary)
        
        let decoded = try JSONDecoder().decode(RetentionPolicy.self, from: data)
        #expect(decoded.kinds == [0, 1])
        #expect(decoded.kindRanges == [5...7])
        #expect(decoded.time == 3600)
        
        // A policy for every kind names none.
        let everything = try JSONEncoder().encode(RetentionPolicy(count: 10))
        #expect(try JSONSerialization.jsonObject(with: everything) as? NSDictionary == ["count": 10] as NSDictionary)
    }
}
