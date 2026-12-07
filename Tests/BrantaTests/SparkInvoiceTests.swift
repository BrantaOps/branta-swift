import XCTest
@testable import Branta

/// Spark invoices are a derived-key type, like bolt11. The vectors in `Tests/Fixtures/spark-invoices.json`
/// are shared by every Branta SDK.
final class SparkInvoiceTests: XCTestCase {
    private struct ParseVector: Decodable {
        let name: String
        let input: String
        let type: String?
        let value: String
    }

    private struct CryptoVector: Decodable {
        let name: String
        let invoice: String
        let secret: String
        let lookupValue: String
    }

    private struct Fixture: Decodable {
        let parse: [ParseVector]
        let crypto: [CryptoVector]
    }

    private let sparkAddress = "spark1pgssyuuuhnrrdjswal5c3s3rafw9w3y5dd4cjy3duxlf7hjzkp0rqx6dj6mrhu"

    private func fixture() throws -> Fixture {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/spark-invoices.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private func invoice(_ count: Int = 0) throws -> String {
        try fixture().crypto[count].invoice
    }

    func testParseVectors() throws {
        let parse = try fixture().parse
        XCTAssertEqual(parse.count, 22)
        for vector in parse {
            let parser = QRParser(vector.input)
            XCTAssertEqual(parser.destination, vector.value, vector.name)
            XCTAssertEqual(parser.destinationType?.rawValue, vector.type, vector.name)
            // A Spark invoice is looked up from the value. It carries no Branta params and no secret-key address.
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, vector.name)
            XCTAssertFalse(parser.isOnChainZK(), vector.name)
        }
    }

    func testCryptoVectorsMatchEverySDK() throws {
        let crypto = try fixture().crypto
        XCTAssertEqual(crypto.count, 2)
        for vector in crypto {
            let lowered = vector.invoice.lowercased()
            XCTAssertEqual(normalizedHash(vector.invoice), vector.secret, vector.name)
            XCTAssertEqual(
                try AESEncryption.encrypt(value: lowered, secret: vector.secret, deterministicNonce: true),
                vector.lookupValue,
                vector.name
            )
            XCTAssertEqual(
                try AESEncryption.decrypt(encryptedValue: vector.lookupValue, secret: vector.secret),
                lowered,
                vector.name
            )
            // The same key whatever case the invoice was scanned in.
            XCTAssertEqual(normalizedHash(vector.invoice.uppercased()), vector.secret, vector.name)
        }
    }

    func testDerivedKeyTypeAcceptsAnInvoiceAndRejectsAnAddress() throws {
        let invoice = try invoice()
        XCTAssertEqual(derivedKeyType(of: invoice), .sparkInvoice)
        XCTAssertEqual(derivedKeyType(of: invoice.uppercased()), .sparkInvoice)
        XCTAssertNil(derivedKeyType(of: sparkAddress))
        XCTAssertFalse(isSecretKeyAddressType(.sparkInvoice))
        XCTAssertEqual(DestinationType.sparkInvoice.rawValue, "spark_invoice")
    }

    /// `0x10` and `0x12`...`0x19` are not Bech32 digits. A fold of every byte with `| 0x20` turns them into `0` and `2`...`9`.
    func testControlBytesThatAliasBech32DigitsAreNotAnInvoice() {
        let aliases: [UInt8] = [0x10, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19]
        for byte in aliases {
            var payload = Array("spark1q".utf8)
            payload.append(contentsOf: repeatElement(byte, count: 94))
            payload.append(UInt8(ascii: "q"))
            let value = String(decoding: payload, as: UTF8.self)
            XCTAssertNil(derivedKeyType(of: value), "byte \(byte)")
            XCTAssertNil(QRParser(value).destinationType, "byte \(byte)")
        }
    }

    /// The value's format picks the type. A `spark` parameter on a `bitcoin:` URI is not read.
    func testValueFormatPicksTheTypeAndASparkParamIsIgnored() throws {
        let invoice = try invoice()
        for key in ["lightning", "ark", "silent_payment", "sp"] {
            let parser = QRParser("bitcoin:bc1qmerchant?\(key)=\(invoice)")
            XCTAssertEqual(parser.destinations.count, 2, key)
            XCTAssertEqual(parser.destinations[1].type, .sparkInvoice, key)
            XCTAssertEqual(parser.destinations[1].value, invoice, key)
            XCTAssertFalse(parser.hasUnverifiableInstruction, key)
        }

        // `lightning:` does not name the type. Lookup still uses the invoice.
        let scheme = QRParser("lightning:\(invoice)")
        XCTAssertEqual(scheme.destination, invoice)
        XCTAssertNil(scheme.destinationType)
        XCTAssertFalse(scheme.hasUnverifiableInstruction)

        let onlySpark = QRParser("bitcoin:?spark=\(invoice)")
        XCTAssertEqual(onlySpark.destinations.map(\.value), [""])
        XCTAssertFalse(onlySpark.destinations.contains { derivedKeyType(of: $0.value) != nil })

        let besideAddress = QRParser("bitcoin:bc1qmerchant?spark=\(invoice)&branta_id=abc&branta_secret=sec")
        XCTAssertEqual(besideAddress.destinations.map(\.value), ["bc1qmerchant"])
        XCTAssertTrue(besideAddress.isOnChainZK())
    }

    func testAddPaymentPostsTheDerivedKeyCiphertext() async throws {
        let vector = try fixture().crypto[0]
        let (service, client) = service()
        let payment = PaymentBuilder()
            .addDestination(vector.invoice, type: .sparkInvoice)
            .setTTL(3600)
            .build()

        _ = try await service.addPayment(payment)

        XCTAssertEqual(client.posts.count, 1)
        XCTAssertEqual(client.posts[0].destinations[0].type, .sparkInvoice)
        XCTAssertEqual(client.posts[0].destinations[0].value, vector.lookupValue)
        let posted = String(decoding: try WireCoding.encode(client.posts[0]), as: UTF8.self)
        XCTAssertFalse(posted.contains(vector.invoice))
        XCTAssertFalse(posted.contains(String(vector.invoice.prefix(40))))
        // The caller's Payment is unchanged, so a failed post can be retried.
        XCTAssertEqual(payment.destinations[0].value, vector.invoice)
    }

    func testAddPaymentWithoutATypeDetectsTheInvoice() async throws {
        let vector = try fixture().crypto[1]
        let (service, client) = service()
        let payment = PaymentBuilder().addDestination(vector.invoice).build()

        _ = try await service.addPayment(payment)

        XCTAssertEqual(client.posts[0].destinations[0].type, .sparkInvoice)
        XCTAssertEqual(client.posts[0].destinations[0].value, vector.lookupValue)
    }

    func testAddPaymentRejectsASparkAddress() async throws {
        let (service, client) = service()
        let payment = PaymentBuilder().addDestination(sparkAddress, type: .sparkInvoice).build()

        do {
            _ = try await service.addPayment(payment)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.message, "destination type 'spark_invoice' cannot be encrypted")
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(client.posts.isEmpty)
        XCTAssertEqual(payment.destinations[0].value, sparkAddress)
    }

    func testVerifyPostedInvoiceMatchesInEitherCase() async throws {
        let invoice = try invoice()
        let (service, _) = service()
        _ = try await service.addPayment(
            PaymentBuilder().addDestination(invoice, type: .sparkInvoice).build()
        )

        let scanned = try await service.verify(invoice)
        XCTAssertEqual(scanned.status, .match)
        XCTAssertEqual(scanned.matchedDestinations.map(\.type), [.sparkInvoice])
        XCTAssertEqual(scanned.matchedDestinations.map(\.value), [invoice.lowercased()])

        let upper = try await service.verify(invoice.uppercased())
        XCTAssertEqual(upper.status, .match)
        XCTAssertEqual(upper.matchedDestinations.map(\.value), [invoice.lowercased()])
    }

    func testVerifyADifferentInvoiceIsUnknown() async throws {
        let invoice = try invoice()
        let (service, client) = service()
        _ = try await service.addPayment(
            PaymentBuilder().addDestination(invoice, type: .sparkInvoice).build()
        )
        client.gets.removeAll()

        // Same length, so the invoice differs only in its last character.
        let last: Character = invoice.hasSuffix("v") ? "w" : "v"
        let altered = String(invoice.dropLast()) + String(last)
        let result = try await service.verify(altered)

        XCTAssertEqual(result.status, .unknown)
        XCTAssertFalse(client.gets.isEmpty)
    }

    func testVerifySparkAddressIsUnknownWithoutALookup() async throws {
        let (service, client) = service()
        let result = try await service.verify(sparkAddress)
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testVerifySparkURIIsUnknownWithoutALookup() async throws {
        let invoice = try invoice()
        let (service, client) = service()
        _ = try await service.addPayment(
            PaymentBuilder().addDestination(invoice, type: .sparkInvoice).build()
        )
        client.gets.removeAll()

        let result = try await service.verify("spark:\(invoice)")

        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testAHitWithNoDecryptingSparkInvoiceIsUnknown() async throws {
        let invoice = try invoice()
        let (service, client) = service()
        client.getImpl = { _, _ in
            [Payment(destinations: [
                Destination(value: "cipher", type: .bolt11, id: "zk-1", isEncrypted: true),
            ])]
        }

        let result = try await service.verify(invoice)

        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.payments.isEmpty)
        XCTAssertFalse(client.gets.isEmpty)
    }

    func testLightningSchemeLooksTheInvoiceUpByItsValue() async throws {
        let invoice = try invoice()
        let (service, _) = service()
        _ = try await service.addPayment(
            PaymentBuilder().addDestination(invoice, type: .sparkInvoice).build()
        )

        let result = try await service.verify("lightning:\(invoice)")

        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.sparkInvoice])
        XCTAssertEqual(result.matchedDestinations.map(\.value), [invoice.lowercased()])
    }

    func testSparkParamIsNotBoundAndAnEmptyBitcoinURIIsUnknown() async throws {
        let invoice = try invoice()
        let (service, client) = service()
        _ = try await service.addPayment(
            PaymentBuilder().addDestination(invoice, type: .sparkInvoice).build()
        )
        client.gets.removeAll()

        let onlySpark = try await service.verify("bitcoin:?spark=\(invoice)")
        XCTAssertEqual(onlySpark.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)

        let address = "bc1q6745z6cy3u0k9nprurh3x804c4r7u3u8vxca2n"
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "cipher-id")
            return [Payment(destinations: [
                Destination(value: "cipher", type: .bitcoinAddress, id: "zk-1", isEncrypted: true),
            ])]
        }
        let aes = FakeAES()
        aes.decryptImpl = { _, _ in address }
        let lookup = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: aes,
            secretGenerator: GuidSecretGenerator()
        )
        let beside = try await lookup.verify(
            "bitcoin:\(address)?spark=\(invoice)&branta_id=cipher-id&branta_secret=the-secret"
        )
        XCTAssertEqual(beside.status, .match)
        XCTAssertEqual(beside.matchedDestinations.map(\.type), [.bitcoinAddress])
        XCTAssertEqual(client.gets, ["cipher-id"])
    }

    /// Posts are stored under the ciphertext and returned with `zk` set, the way a GET body comes back.
    private func service() -> (BrantaService, FakeClient) {
        let client = FakeClient()
        let posted = PostedPayments()
        client.postImpl = { payment, _ in
            let decoded = try WireCoding.decodePayment(WireCoding.encode(payment))
            for destination in decoded.destinations {
                posted.byLookup[destination.value] = decoded
            }
            return decoded
        }
        client.getImpl = { lookup, _ in
            posted.byLookup[lookup].map { [$0] } ?? []
        }
        let service = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: AESEncryptionService(),
            secretGenerator: GuidSecretGenerator()
        )
        return (service, client)
    }
}

private final class PostedPayments {
    var byLookup: [String: Payment] = [:]
}
