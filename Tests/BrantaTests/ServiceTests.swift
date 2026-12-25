import XCTest
@testable import Branta

final class FakeClient: BrantaClienting {
    var getImpl: (String, BrantaApiOptions?) async throws -> [Payment] = { _, _ in [] }
    var postImpl: (Payment, BrantaApiOptions?) async throws -> Payment? = { payment, _ in payment }
    var keyImpl: (BrantaApiOptions?) async throws -> Bool = { _ in false }
    var gets: [String] = []
    var posts: [Payment] = []
    var keyCalls: [BrantaApiOptions?] = []

    func getPayments(destinationValue: String, options: BrantaApiOptions?) async throws -> [Payment] {
        gets.append(destinationValue)
        return try await getImpl(destinationValue, options)
    }

    func postPayment(_ payment: Payment, options: BrantaApiOptions?) async throws -> Payment? {
        posts.append(payment)
        return try await postImpl(payment, options)
    }

    func isAPIKeyValid(options: BrantaApiOptions?) async throws -> Bool {
        keyCalls.append(options)
        return try await keyImpl(options)
    }
}

final class FakeAES: AESEncrypting {
    struct EncryptCall: Hashable {
        var value: String
        var secret: String
        var deterministic: Bool
    }

    struct DecryptCall: Hashable {
        var value: String
        var secret: String
    }

    var encryptMap: [EncryptCall: String] = [:]
    var decryptMap: [DecryptCall: String] = [:]
    var encryptCalls: [EncryptCall] = []
    var decryptCalls: [DecryptCall] = []
    var encryptImpl: ((String, String, Bool) throws -> String)?
    var decryptImpl: ((String, String) throws -> String)?

    func encrypt(value: String, secret: String, deterministicNonce: Bool) throws -> String {
        let call = EncryptCall(value: value, secret: secret, deterministic: deterministicNonce)
        encryptCalls.append(call)
        if let encryptImpl { return try encryptImpl(value, secret, deterministicNonce) }
        if let result = encryptMap[call] { return result }
        return "enc:" + value
    }

    func decrypt(encryptedValue: String, secret: String) throws -> String {
        let call = DecryptCall(value: encryptedValue, secret: secret)
        decryptCalls.append(call)
        if let decryptImpl { return try decryptImpl(encryptedValue, secret) }
        if let result = decryptMap[call] { return result }
        throw AESError(message: "Decryption failed: auth tag mismatch")
    }
}

final class FakeSecrets: SecretGenerating {
    var values: [String]
    var index = 0
    var deterministicNonce: Bool
    init(_ values: [String], deterministicNonce: Bool = false) {
        self.values = values
        self.deterministicNonce = deterministicNonce
    }

    func generate() -> String {
        let value = values.isEmpty ? "secret" : values[min(index, values.count - 1)]
        index += 1
        return value
    }
}

final class ServiceTests: XCTestCase {
    private let addr = "bc1q6745z6cy3u0k9nprurh3x804c4r7u3u8vxca2n"
    private let invoice = "lnbc10u1p4w23tzpp5example"
    private let bitcoin = "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa"
    private let swapped = "1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2"

    private var client: FakeClient!
    private var aes: FakeAES!
    private var service: BrantaService!

    override func setUp() {
        super.setUp()
        client = FakeClient()
        aes = FakeAES()
        service = BrantaService(
            options: BrantaApiOptions(environment: .localhost, apiKey: "test-api-key"),
            client: client,
            aes: aes,
            secretGenerator: FakeSecrets(["bitcoin-secret"])
        )
    }

    private func encrypted(_ value: String, id: String, type: DestinationType) -> Destination {
        Destination(value: value, type: type, id: id, isEncrypted: true)
    }

    func testBareAddressIsUnknownWithoutLookup() async throws {
        let result = try await service.verify("bitcoin:\(addr)")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.payments.isEmpty)
        XCTAssertTrue(client.gets.isEmpty)
        XCTAssertEqual(result.verifyURL, "")
    }

    func testTestnetAddressIsUnknownWithoutLookup() async throws {
        let result = try await service.verify("tb1qshra2mlujc9wfscvn4d8aqpyqgxzl55853xg7s")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testBolt11MatchDecryptsToTheScannedInvoice() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bolt11)])] }
        aes.decryptMap[.init(value: "cipher", secret: normalizedHash(invoice))] = invoice
        let result = try await service.verify("lightning:\(invoice)")
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].destinations[0].value, invoice)
        XCTAssertTrue(result.verifyURL.contains("#k-zk-1="))
        XCTAssertEqual(client.gets, ["enc:\(invoice)"])
    }

    func testBolt11DifferentPlaintextIsTampered() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bolt11)])] }
        aes.decryptImpl = { _, _ in "lnbc1other" }
        let result = try await service.verify(invoice)
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.payments.isEmpty)
        XCTAssertEqual(result.verifyURL, "http://localhost:3000/v2/verify/enc%3A\(invoice)")
    }

    func testBolt11MatchIsCaseInsensitive() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bolt11)])] }
        aes.decryptImpl = { _, _ in self.invoice }
        let result = try await service.verify(invoice.uppercased())
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].destinations[0].value, invoice)
    }

    func testOnChainMatch() async throws {
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "cipher-id")
            return [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bitcoinAddress)])]
        }
        aes.decryptImpl = { _, _ in self.addr }
        let qr = "bitcoin:\(addr)?branta_id=cipher-id&branta_secret=the-secret"
        let result = try await service.verify(qr)
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].destinations[0].value, addr)
        XCTAssertEqual(result.matchedDestinations.count, 1)
        XCTAssertEqual(result.matchedDestinations[0].value, addr)
        XCTAssertTrue(result.verifyURL.hasSuffix("/v2/verify/cipher-id#k-zk-1=the-secret"))
    }

    func testSwappedAddressIsTampered() async throws {
        let other = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bitcoinAddress)])] }
        aes.decryptImpl = { _, _ in self.addr }
        let qr = "bitcoin:\(other)?branta_id=cipher-id&branta_secret=the-secret"
        let result = try await service.verify(qr)
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.payments.isEmpty)
        XCTAssertFalse(result.verifyURL.contains("#"))
    }

    func testBrantaParamsWithoutPayableDestinationAreUnknown() async throws {
        let result = try await service.verify("bitcoin:?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testUnverifiableInstructionIsUnknownWithoutLookup() async throws {
        let result = try await service.verify("bitcoin:\(addr)?lno=lno1qqexample")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testServerErrorIsIncomplete() async throws {
        client.getImpl = { _, _ in throw LookupFailure.incomplete }
        let result = try await service.verify(invoice)
        XCTAssertEqual(result.status, .incomplete)
        XCTAssertEqual(result.verifyURL, "http://localhost:3000/v2/verify/enc%3A\(invoice)")
    }

    func testUnresolvedScansWithNothingEncryptedHaveNoVerifyURL() async throws {
        let inputs = [addr, "bitcoin:\(addr)", "0x1111111111111111111111111111111111111111", "not a payment"]
        for input in inputs {
            let result = try await service.verify(input)
            XCTAssertEqual(result.status, .unknown, input)
            XCTAssertEqual(result.verifyURL, "", input)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testUnresolvedScanWithABrantaIDLinksIt() async throws {
        let withoutSecret = try await service.verify("bitcoin:\(addr)?branta_id=cipher-id")
        XCTAssertEqual(withoutSecret.status, .unknown)
        XCTAssertEqual(withoutSecret.verifyURL, "http://localhost:3000/v2/verify/cipher-id")

        client.getImpl = { _, _ in throw LookupFailure.incomplete }
        let incomplete = try await service.verify("bitcoin:\(addr)?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(incomplete.status, .incomplete)
        XCTAssertEqual(incomplete.verifyURL, "http://localhost:3000/v2/verify/cipher-id")
    }

    func testIncompleteDerivedKeyLookupLinksTheEncryptedValue() async throws {
        client.getImpl = { _, _ in throw LookupFailure.incomplete }
        let real = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: AESEncryptionService(),
            secretGenerator: FakeSecrets([])
        )
        let destinations = [
            invoice,
            "ark1qexample",
            "sp1qqexample",
            "spark1" + String(repeating: "q", count: 100),
        ]
        for destination in destinations {
            client.gets.removeAll()
            let result = try await real.verify(destination.uppercased())
            XCTAssertEqual(result.status, .incomplete, destination)
            let lookup = try AESEncryption.encrypt(
                value: destination,
                secret: normalizedHash(destination),
                deterministicNonce: true
            )
            XCTAssertEqual(client.gets, [lookup], destination)
            XCTAssertEqual(result.verifyURL, "http://localhost:3000/v2/verify/\(pathEscape(lookup))", destination)
        }
    }

    func testUnverifiableInstructionWithAnInvoiceLinksTheEncryptedValue() async throws {
        let result = try await service.verify("lightning:\(invoice.uppercased())?lno=lno1qqq")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
        XCTAssertEqual(result.verifyURL, "http://localhost:3000/v2/verify/enc%3A\(invoice)")
    }

    func testEncryptionFailureLeavesNoVerifyURLAndKeepsTheStatus() async throws {
        aes.encryptImpl = { _, _, _ in throw AESError(message: "Encryption failed") }
        let unknown = try await service.verify("lightning:\(invoice)?lno=lno1qqq")
        XCTAssertEqual(unknown.status, .unknown)
        XCTAssertEqual(unknown.verifyURL, "")

        // The lookup encrypts once, then encrypting for the link fails.
        var calls = 0
        aes.encryptImpl = { _, _, _ in
            calls += 1
            if calls > 1 { throw AESError(message: "Encryption failed") }
            return "lookup"
        }
        client.getImpl = { _, _ in throw LookupFailure.incomplete }
        let incomplete = try await service.verify(invoice)
        XCTAssertEqual(incomplete.status, .incomplete)
        XCTAssertEqual(incomplete.verifyURL, "")
        XCTAssertEqual(calls, 2)
    }

    func testMalformedLookupIsIncomplete() async throws {
        // Client maps decode failures to LookupFailure.incomplete; verify must surface status, not throw.
        client.getImpl = { _, _ in throw LookupFailure.incomplete }
        let result = try await service.verify(invoice)
        XCTAssertEqual(result.status, .incomplete)
        XCTAssertTrue(result.payments.isEmpty)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testLogoMismatchStillErrors() async {
        client.getImpl = { _, _ in throw BrantaPaymentError(message: "platformLogoURL domain does not match the configured environment") }
        do {
            _ = try await service.verify(invoice)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertTrue(error.message.contains("platformLogoURL"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testNotFoundIsUnknown() async throws {
        client.getImpl = { _, _ in [] }
        let result = try await service.verify(invoice)
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.payments.isEmpty)
    }

    func testAddPaymentLeavesCallerPlaintext() async throws {
        var payment = PaymentBuilder()
            .addDestination(addr, type: .bitcoinAddress)
            .setDescription("Invoice")
            .build()
        payment.destinations[0].id = "zk-1"
        let posting = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: aes,
            secretGenerator: FakeSecrets(["dek", "bitcoin-secret"])
        )
        let result = try await posting.addPayment(payment)
        XCTAssertEqual(payment.destinations[0].value, addr)
        XCTAssertEqual(payment.description, "Invoice")
        XCTAssertNil(payment.metadata)
        XCTAssertEqual(client.posts[0].destinations[0].value, "enc:\(addr)")
        XCTAssertNil(client.posts[0].description)
        let folded = aes.encryptCalls.first { $0.secret == "dek" }
        XCTAssertEqual(folded?.value.contains("Invoice"), true)
        XCTAssertEqual(client.posts[0].metadata, "enc:\(folded?.value ?? "")")
        XCTAssertEqual(result.secret, "bitcoin-secret")
    }

    func testAddPaymentRetryEncryptsTheOriginalAddress() async throws {
        var calls = 0
        client.postImpl = { payment, _ in
            calls += 1
            if calls == 1 { throw BrantaPaymentError(message: "request failed with status 500") }
            return payment
        }
        aes.encryptImpl = { value, secret, _ in "enc-\(secret):\(value)" }
        let payment = Payment(destinations: [Destination(value: addr, type: .bitcoinAddress, id: "zk-1")])
        let posting = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: aes,
            secretGenerator: FakeSecrets(["first", "retry"])
        )
        do {
            _ = try await posting.addPayment(payment)
            XCTFail("expected post failure")
        } catch is BrantaPaymentError {}
        XCTAssertEqual(payment.destinations[0].value, addr)
        let result = try await posting.addPayment(payment)
        XCTAssertTrue(result.payment.destinations[0].value.contains("retry:\(addr)"))
        XCTAssertFalse(client.posts[1].destinations[0].value.contains("enc-first"))
    }

    func testAddPaymentBolt11UsesDerivedKey() async throws {
        aes.encryptImpl = { value, secret, deterministic in
            XCTAssertTrue(deterministic)
            XCTAssertEqual(secret, normalizedHash(self.invoice))
            XCTAssertEqual(value, self.invoice)
            return "cipher"
        }
        let payment = Payment(destinations: [Destination(value: invoice.uppercased(), type: .bolt11, id: "zk-1")])
        _ = try await service.addPayment(payment)
        XCTAssertEqual(payment.destinations[0].value, invoice.uppercased())
        XCTAssertEqual(client.posts[0].destinations[0].value, "cipher")
    }

    func testAddPaymentUnsupportedTypeLeavesCallerUnchanged() async {
        let payment = Payment(destinations: [Destination(value: "user@example.com", id: "zk-1")])
        do {
            _ = try await service.addPayment(payment)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.message, "destination type '' cannot be encrypted")
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(payment.destinations[0].value, "user@example.com")
        XCTAssertTrue(client.posts.isEmpty)
    }

    func testAddPaymentEmptyResponseErrors() async {
        client.postImpl = { _, _ in nil }
        let payment = Payment(destinations: [Destination(value: addr, type: .bitcoinAddress)])
        do {
            _ = try await service.addPayment(payment)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.message, "No payment returned from server.")
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(payment.destinations[0].value, addr)
    }

    func testFragmentEncodesReservedCharacters() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "a b", type: .bolt11)])] }
        aes.encryptImpl = { _, _, _ in "lookup" }
        aes.decryptImpl = { _, _ in self.invoice }
        let result = try await service.verify(invoice)
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.verifyURL.contains("#k-a%20b="))
    }

    func testMetadataDecryptLiftsDescription() async throws {
        let meta = #"{"description":"Invoice"}"#
        var destination = encrypted("cipher", id: "zk-1", type: .bitcoinAddress)
        destination.encryptedDek = "enc-dek"
        client.getImpl = { _, _ in [Payment(destinations: [destination], metadata: "enc-meta")] }
        aes.decryptImpl = { value, _ in
            switch value {
            case "cipher": return self.addr
            case "enc-dek": return "dek"
            case "enc-meta": return meta
            default: throw AESError(message: value)
            }
        }
        let result = try await service.verify("bitcoin:\(addr)?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].description, "Invoice")
        XCTAssertEqual(result.payments[0].metadata, meta)
    }

    func testConflictingOnChainAddressesAreTamperedBeforeLookup() async throws {
        let qr = "bitcoin:\(addr)?bc=\(bitcoin)&branta_id=cipher-id&branta_secret=the-secret"
        let result = try await service.verify(qr)
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testAttackerLegsAndWrongSecretAreUnknown() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bitcoinAddress)])] }
        aes.decryptMap[.init(value: "cipher", secret: "the-secret")] = bitcoin
        let legs = [
            "bitcoin:\(bitcoin)?branta_id=cipher&branta_secret=the-secret&lightning=lnbc1attacker",
            "bitcoin:\(bitcoin)?branta_id=cipher&branta_secret=the-secret&ark=ark1attacker",
            "bitcoin:\(bitcoin)?branta_id=cipher&branta_secret=the-secret&sp=sp1attacker",
            "bitcoin:\(bitcoin)?branta_id=cipher&branta_secret=wrong-secret",
        ]
        for qr in legs {
            let result = try await service.verify(qr)
            XCTAssertEqual(result.status, .unknown, qr)
            XCTAssertTrue(result.payments.isEmpty, qr)
        }
    }

    func testBech32CaseMatchesAndBase58DoesNot() async throws {
        let bech32 = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bitcoinAddress)])] }
        aes.decryptImpl = { _, _ in bech32 }
        let upper = try await service.verify("bitcoin:\(bech32.uppercased())?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(upper.status, .match)
        XCTAssertEqual(upper.payments[0].destinations[0].value, bech32)

        aes.decryptImpl = { _, _ in self.bitcoin }
        let lowered = try await service.verify("bitcoin:\(bitcoin.lowercased())?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(lowered.status, .tampered)
    }

    func testBip321BcMatchResolves() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk-1", type: .bitcoinAddress)])] }
        aes.decryptImpl = { _, _ in self.bitcoin }
        let result = try await service.verify("bitcoin:?bc=\(bitcoin)&branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].destinations[0].value, bitcoin)
        XCTAssertFalse(result.payments[0].destinations[0].isEncrypted)
    }

    func testBolt12AndLNURLAreUnknownWithoutLookup() async throws {
        let bolt12 = try await service.verify("lightning:lno1qqexample")
        let lnurl = try await service.verify("lightning:lnurl1qqexample")
        let pay = try await service.verify("bitcoin:\(bitcoin)?pay=bitcoin:\(swapped)&branta_id=cipher&branta_secret=the-secret")
        XCTAssertEqual(bolt12.status, .unknown)
        XCTAssertEqual(lnurl.status, .unknown)
        XCTAssertEqual(pay.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testZkFalseSkipsDecrypt() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [Destination(value: "cipher", type: .bitcoinAddress, id: "zk-1", isEncrypted: false)])]
        }
        let result = try await service.verify("bitcoin:\(addr)?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testIsAPIKeyValidPassesThrough() async throws {
        client.keyImpl = { _ in true }
        let options = BrantaApiOptions(apiKey: "child")
        let valid = try await service.isAPIKeyValid(options: options)
        XCTAssertTrue(valid)
        XCTAssertEqual(client.keyCalls.last ?? nil, options)
    }

    private let usdtPolygonAddr = "0x278297528c32eCa01295B0d2135984d3442ec963"
    private let usdcPolygonAddr = "0xAb5801a7D398351b8bE11C439e05C5B3259aeC9B"
    private let siblingUsdtAddr = "0x2222222222222222222222222222222222222222"
    private let swappedEvmAddr = "0x" + String(repeating: "f", count: 40)
    private let usdtEthereumAddr = "0xBF5550253939187432Ef4dccE8089765d3DCb47f"
    private let usdcEthereumAddr = "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48"
    private let usdtTronAddr = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
    private let usdtTonAddr = "EQDtFpEwcFAEcRe5mLVh2N6C0y-_tur3BYOM93pEZPw390by"
    private let usdtSolanaAddr = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    private let usdcSolanaAddr = "7EqQdEULxWcraVx3mXKFjc84LhCkMGZCkRuDofycyinf"

    private func rail(for type: DestinationType) -> EVMTokenRail {
        evmTokenRails.first { $0.type == type }!
    }

    /// ERC-681 transfer URI for one EVM rail, with the Branta params.
    private func transferURI(
        _ type: DestinationType,
        _ address: String,
        encrypted: String,
        secret: String = "the-secret",
        amount: String = "1000000"
    ) -> String {
        let rail = rail(for: type)
        return "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(address)&uint256=\(amount)&branta_id=\(encrypted)&branta_secret=\(secret)"
    }

    /// One mixed-case deposit per rail, so a payment holding two rails never shares an address
    /// and a lowercase scan still differs from the stored text.
    private func deposit(for type: DestinationType) -> String {
        let index = evmTokenRails.firstIndex { $0.type == type }! + 1
        let hex = String(index, radix: 16)
        return "0xAb" + String(repeating: "1", count: 38 - hex.count) + hex
    }

    // MARK: Polygon

    func testPolygonUSDTMatchIgnoresAmount() async throws {
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "enc-usdt")
            return [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])]
        }
        aes.decryptImpl = { value, secret in
            XCTAssertEqual(value, "cipher-usdt")
            XCTAssertEqual(secret, "the-secret")
            return self.usdtPolygonAddr
        }
        let result = try await service.verify(transferURI(.usdtPolygon, usdtPolygonAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.payments[0].destinations[0].type, .usdtPolygon)
        XCTAssertEqual(result.payments[0].destinations[0].value, usdtPolygonAddr)
        XCTAssertEqual(result.matchedDestinations.count, 1)
        XCTAssertEqual(result.matchedDestinations[0].type, .usdtPolygon)
    }

    func testAmountIsNotPartOfTheMatch() async throws {
        for amount in ["1", "50000000", "999999999999"] {
            client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
            aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
            let result = try await service.verify(
                transferURI(.usdtPolygon, usdtPolygonAddr, encrypted: "enc-usdt", amount: amount)
            )
            XCTAssertEqual(result.status, .match, amount)
        }
    }

    func testPolygonUSDTCaseInsensitiveMatch() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
        aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
        let result = try await service.verify(
            transferURI(.usdtPolygon, usdtPolygonAddr.lowercased(), encrypted: "enc-usdt")
        )
        XCTAssertEqual(result.status, .match)
    }

    func testPolygonUSDT0xPrefixCaseInsensitiveMatch() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
        aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
        let mixed = "0X" + String(usdtPolygonAddr.dropFirst(2))
        let result = try await service.verify(transferURI(.usdtPolygon, mixed, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .match)
    }

    func testPolygonUSDTSwappedIsTampered() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
        aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
        let result = try await service.verify(transferURI(.usdtPolygon, swappedEvmAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .tampered)
    }

    func testPolygonIgnoresSiblingBitcoinRail() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtPolygonAddr : self.addr
        }
        let result = try await service.verify(transferURI(.usdtPolygon, usdtPolygonAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[0].type, .bitcoinAddress)
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[1].value, usdtPolygonAddr)
    }

    func testBitcoinIgnoresSiblingUsdtRail() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-btc" ? self.addr : self.usdtPolygonAddr
        }
        let result = try await service.verify("bitcoin:\(addr)?branta_id=cipher-id&branta_secret=the-secret")
        XCTAssertEqual(result.status, .match)
        XCTAssertFalse(result.payments[0].destinations[0].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[0].value, addr)
        XCTAssertTrue(result.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[1].type, .usdtPolygon)
    }

    func testPolygonSwappedStillTamperedWithSiblingBitcoin() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtPolygonAddr : self.addr
        }
        let result = try await service.verify(transferURI(.usdtPolygon, swappedEvmAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .tampered)
    }

    func testSecondUSDTDestinationWithAnotherAddressStaysEncrypted() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-sib", id: "zk-sib", type: .usdtPolygon),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-sib" ? self.siblingUsdtAddr : self.usdtPolygonAddr
        }
        let result = try await service.verify(transferURI(.usdtPolygon, usdtPolygonAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[0].value, "cipher-sib")
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(result.payments[0].destinations[1].value, usdtPolygonAddr)
    }

    func testSwappedIsTamperedWhenNoDestinationOfTheTypeMatches() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-sib", id: "zk-sib", type: .usdtPolygon),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-sib" ? self.siblingUsdtAddr : self.usdtPolygonAddr
        }
        let result = try await service.verify(transferURI(.usdtPolygon, swappedEvmAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .tampered)
    }

    func testPolygonUSDCMatchAndSwapped() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdc", id: "zk-usdc", type: .usdcPolygon)])] }
        aes.decryptImpl = { _, _ in self.usdcPolygonAddr }
        let match = try await service.verify(transferURI(.usdcPolygon, usdcPolygonAddr, encrypted: "enc-usdc"))
        XCTAssertEqual(match.status, .match)
        XCTAssertEqual(match.matchedDestinations[0].type, .usdcPolygon)
        let swapped = try await service.verify(transferURI(.usdcPolygon, swappedEvmAddr, encrypted: "enc-usdc"))
        XCTAssertEqual(swapped.status, .tampered)
    }

    func testScanBindsTheScannedTokenAndLeavesTheOtherEncrypted() async throws {
        let cases: [(scan: DestinationType, address: String, boundIndex: Int)] = [
            (.usdtPolygon, usdtPolygonAddr, 0),
            (.usdcPolygon, usdcPolygonAddr, 1),
        ]
        for testCase in cases {
            client.getImpl = { _, _ in
                [Payment(destinations: [
                    self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
                    self.encrypted("cipher-usdc", id: "zk-usdc", type: .usdcPolygon),
                ])]
            }
            aes.decryptImpl = { value, _ in
                value == "cipher-usdt" ? self.usdtPolygonAddr : self.usdcPolygonAddr
            }
            let result = try await service.verify(transferURI(testCase.scan, testCase.address, encrypted: "enc-scan"))
            XCTAssertEqual(result.status, .match, testCase.scan.rawValue)
            for (index, destination) in result.payments[0].destinations.enumerated() {
                XCTAssertEqual(destination.isEncrypted, index != testCase.boundIndex, testCase.scan.rawValue)
            }
        }
    }

    func testPolygonWrongSecretIsUnknown() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
        aes.decryptImpl = { _, _ in throw AESError(message: "wrong key") }
        let result = try await service.verify(
            transferURI(.usdtPolygon, usdtPolygonAddr, encrypted: "enc-usdt", secret: "wrong-secret")
        )
        XCTAssertEqual(result.status, .unknown)
    }

    func testSameAddressUnderTwoTokensBindsOnlyTheScannedToken() async throws {
        for scan in [DestinationType.usdtPolygon, .usdcPolygon] {
            client.getImpl = { _, _ in
                [Payment(destinations: [
                    self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon),
                    self.encrypted("cipher-usdc", id: "zk-usdc", type: .usdcPolygon),
                ])]
            }
            aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
            let result = try await service.verify(transferURI(scan, usdtPolygonAddr, encrypted: "enc-both"))
            XCTAssertEqual(result.status, .match, scan.rawValue)
            XCTAssertEqual(result.matchedDestinations.map(\.type), [scan], scan.rawValue)
        }
    }

    // MARK: Every EVM rail

    func testEveryEVMRailMatchesAndReturnsTheScannedType() async throws {
        for rail in evmTokenRails {
            let type = rail.type
            let address = deposit(for: type)
            client.gets.removeAll()
            client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: type)])] }
            aes.decryptImpl = { _, _ in address }

            let result = try await service.verify(transferURI(type, address, encrypted: "enc-\(type.rawValue)"))
            XCTAssertEqual(result.status, .match, type.rawValue)
            XCTAssertEqual(client.gets, ["enc-\(type.rawValue)"], type.rawValue)
            XCTAssertEqual(result.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(result.matchedDestinations.map(\.value), [address], type.rawValue)

            let lower = try await service.verify(transferURI(type, address.lowercased(), encrypted: "enc"))
            XCTAssertEqual(lower.status, .match, type.rawValue)

            let tampered = try await service.verify(transferURI(type, swappedEvmAddr, encrypted: "enc"))
            XCTAssertEqual(tampered.status, .tampered, type.rawValue)
            XCTAssertTrue(tampered.matchedDestinations.isEmpty, type.rawValue)
        }
    }

    func testEveryEVMRailOnTheWrongChainOrWithoutBrantaParamsIsUnknownWithoutAGet() async throws {
        for rail in evmTokenRails {
            let address = deposit(for: rail.type)
            let wrongChain = try await service.verify(
                "ethereum:\(rail.contract)@999999/transfer?address=\(address)&branta_id=enc&branta_secret=the-secret"
            )
            XCTAssertEqual(wrongChain.status, .unknown, rail.type.rawValue)

            let noParams = try await service.verify(
                "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(address)&uint256=1000000"
            )
            XCTAssertEqual(noParams.status, .unknown, rail.type.rawValue)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testEthereumScanIgnoresASiblingBitcoinRail() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtEthereum),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtEthereumAddr : self.addr
        }
        let result = try await service.verify(transferURI(.usdtEthereum, usdtEthereumAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertEqual(result.matchedDestinations[0].type, .usdtEthereum)

        let swapped = try await service.verify(transferURI(.usdtEthereum, swappedEvmAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(swapped.status, .tampered)
    }

    func testADualTokenPaymentBindsOnlyTheScannedToken() async throws {
        let dualToken = {
            Payment(destinations: [
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtEthereum),
                self.encrypted("cipher-usdc", id: "zk-usdc", type: .usdcEthereum),
            ])
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtEthereumAddr : self.usdcEthereumAddr
        }
        // Both scans send the USDT ciphertext as branta_id. Only the token named in the URI binds.
        client.getImpl = { _, _ in [dualToken()] }
        let usdt = try await service.verify(transferURI(.usdtEthereum, usdtEthereumAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(usdt.status, .match)
        XCTAssertEqual(usdt.matchedDestinations.map(\.type), [.usdtEthereum])
        XCTAssertFalse(usdt.payments[0].destinations[0].isEncrypted)
        XCTAssertTrue(usdt.payments[0].destinations[1].isEncrypted)

        client.getImpl = { _, _ in [dualToken()] }
        let usdc = try await service.verify(transferURI(.usdcEthereum, usdcEthereumAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(usdc.status, .match)
        XCTAssertEqual(usdc.matchedDestinations.map(\.type), [.usdcEthereum])
        XCTAssertTrue(usdc.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(usdc.payments[0].destinations[1].isEncrypted)

        client.getImpl = { _, _ in [dualToken()] }
        let swapped = try await service.verify(transferURI(.usdtEthereum, swappedEvmAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(swapped.status, .tampered)
    }

    func testAUSDCScanAgainstAUSDTOnlyPaymentIsUnknown() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtEthereum)])] }
        aes.decryptImpl = { _, _ in self.usdtEthereumAddr }
        let result = try await service.verify(transferURI(.usdcEthereum, usdcEthereumAddr, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testAnEthereumScanDoesNotMatchAPolygonOnlyPayment() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [self.encrypted("cipher-pol", id: "zk-pol", type: .usdtPolygon)])]
        }
        aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
        let result = try await service.verify(transferURI(.usdtEthereum, usdtEthereumAddr, encrypted: "enc-chain"))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testAnEthereumScanLeavesAPolygonRailInTheSamePaymentEncrypted() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-pol", id: "zk-pol", type: .usdtPolygon),
                self.encrypted("cipher-eth", id: "zk-eth", type: .usdtEthereum),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-pol" ? self.usdtPolygonAddr : self.usdtEthereumAddr
        }
        let result = try await service.verify(transferURI(.usdtEthereum, usdtEthereumAddr, encrypted: "enc-eth"))
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(result.matchedDestinations.count, 1)
    }

    // MARK: Forms that do not verify

    func testOtherFunctionsAreUnknownWithoutAGet() async throws {
        let rail = rail(for: .usdtBase)
        for function in ["approve", "transferFrom", "transfer;x=1"] {
            let result = try await service.verify(
                "ethereum:\(rail.contract)@\(rail.chainID)/\(function)?address=\(swappedEvmAddr)&uint256=1&branta_id=abc&branta_secret=the-secret"
            )
            XCTAssertEqual(result.status, .unknown, function)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testTheAuthorityFormIsUnknownWithoutAGet() async throws {
        let rail = rail(for: .usdtBase)
        let result = try await service.verify(
            "ethereum://\(rail.contract)@\(rail.chainID)/transfer?address=\(swappedEvmAddr)&branta_id=abc&branta_secret=the-secret"
        )
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testUnparseableInputIsUnknownAndDoesNotThrow() async throws {
        let inputs = [
            "ethereum://[bad/transfer",
            "bitcoin://[bad",
            "ethereum:0xc2132d05d31c914a87c6611c10748aeb04b58e8f@" + String(repeating: "9", count: 5000)
                + "/transfer?address=" + swappedEvmAddr,
        ]
        for input in inputs {
            let result = try await service.verify(input)
            XCTAssertEqual(result.status, .unknown, String(input.prefix(40)))
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testRemovedSchemesAreUnknownWithoutAGetEvenWithValidParams() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtPolygon)])] }
        aes.decryptImpl = { _, _ in self.usdtPolygonAddr }
        for scheme in ["pol", "eth", "bsc", "tron", "ton", "sol"] {
            let result = try await service.verify(
                "\(scheme):\(usdtPolygonAddr)?value=50&branta_id=enc-usdt&branta_secret=the-secret"
            )
            XCTAssertEqual(result.status, .unknown, scheme)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testBareChainAddressesAreUnknownWithoutAGet() async throws {
        for address in [usdtPolygonAddr, usdtEthereumAddr, usdtTronAddr, usdtTonAddr, usdcSolanaAddr] {
            let result = try await service.verify(address)
            XCTAssertEqual(result.status, .unknown, address)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    // MARK: Solana Pay

    private let solanaUSDCMint = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    private let solanaUSDTMint = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    private let usdcSolanaRecipient = "H7yyW3Sf7DMRwpovc3DaAsJrkrZ7qxthwdxi45V1EgvA"
    private let usdtSolanaRecipient = "DcMXDhhFJnoutz8oisA9XKUZRAarDVDqtpGjAcjxcQYL"
    private let bc1LookingSolanaRecipient = "bc1Q7xqzJ8nVdh2YtqkRw3PfLmTs6BaUe9GcXz"

    private func solanaMint(for type: DestinationType) -> String {
        solanaTokenRails.first { $0.type == type }!.mint
    }

    /// Solana Pay transfer URI for one Solana rail, with the Branta params.
    private func solanaURI(
        _ type: DestinationType,
        _ recipient: String,
        encrypted: String,
        secret: String = "the-secret",
        amount: String = "1"
    ) -> String {
        "solana:\(recipient)?spl-token=\(solanaMint(for: type))&amount=\(amount)&branta_id=\(encrypted)&branta_secret=\(secret)"
    }

    func testEverySolanaRailMatchesAndReturnsTheScannedType() async throws {
        for (type, recipient) in [(DestinationType.usdcSolana, usdcSolanaRecipient), (.usdtSolana, usdtSolanaRecipient)] {
            client.gets.removeAll()
            client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: type)])] }
            aes.decryptImpl = { value, secret in
                XCTAssertEqual(value, "cipher")
                XCTAssertEqual(secret, "the-secret")
                return recipient
            }
            let result = try await service.verify(solanaURI(type, recipient, encrypted: "enc-\(type.rawValue)"))
            XCTAssertEqual(result.status, .match, type.rawValue)
            XCTAssertEqual(client.gets, ["enc-\(type.rawValue)"], type.rawValue)
            XCTAssertEqual(result.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(result.matchedDestinations.map(\.value), [recipient], type.rawValue)
        }
    }

    func testSolanaAmountIsNotPartOfTheMatch() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdcSolana)])] }
        aes.decryptImpl = { _, _ in self.usdcSolanaRecipient }
        for amount in ["1", "0.000001", "999999999999"] {
            let result = try await service.verify(
                solanaURI(.usdcSolana, usdcSolanaRecipient, encrypted: "enc", amount: amount)
            )
            XCTAssertEqual(result.status, .match, amount)
        }
    }

    func testSolanaSwappedRecipientIsTampered() async throws {
        for (type, recipient, other) in [
            (DestinationType.usdcSolana, usdcSolanaRecipient, usdtSolanaRecipient),
            (.usdtSolana, usdtSolanaRecipient, usdcSolanaRecipient),
        ] {
            client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: type)])] }
            aes.decryptImpl = { _, _ in recipient }
            let result = try await service.verify(solanaURI(type, other, encrypted: "enc"))
            XCTAssertEqual(result.status, .tampered, type.rawValue)
            XCTAssertTrue(result.matchedDestinations.isEmpty, type.rawValue)
        }
    }

    func testSolanaRecipientIsCaseSensitive() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdcSolana)])] }
        aes.decryptImpl = { _, _ in self.usdcSolanaRecipient }
        // Fold one letter, so the result is still valid base58 and still binds.
        let lowerFirst = "h" + usdcSolanaRecipient.dropFirst()
        let upperThird = String(usdcSolanaRecipient.prefix(2)) + "Y" + String(usdcSolanaRecipient.dropFirst(3))
        for changed in [lowerFirst, upperThird] {
            XCTAssertNotEqual(changed, usdcSolanaRecipient)
            XCTAssertEqual(QRParser(solanaURI(.usdcSolana, changed, encrypted: "e")).destination, changed)
            let result = try await service.verify(solanaURI(.usdcSolana, changed, encrypted: "enc"))
            XCTAssertEqual(result.status, .tampered, changed)
            XCTAssertTrue(result.matchedDestinations.isEmpty, changed)
        }
    }

    func testASolanaRecipientThatStartsWithBc1IsComparedExactly() async throws {
        let recipient = bc1LookingSolanaRecipient
        XCTAssertEqual(QRParser(solanaURI(.usdtSolana, recipient, encrypted: "e")).destination, recipient)
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtSolana)])] }
        aes.decryptImpl = { _, _ in recipient }

        let exact = try await service.verify(solanaURI(.usdtSolana, recipient, encrypted: "enc"))
        XCTAssertEqual(exact.status, .match)
        XCTAssertEqual(exact.matchedDestinations.map(\.value), [recipient])

        let folded = recipient.replacingOccurrences(of: "Q", with: "q")
        XCTAssertNotEqual(folded, recipient)
        let tampered = try await service.verify(solanaURI(.usdtSolana, folded, encrypted: "enc"))
        XCTAssertEqual(tampered.status, .tampered)
        XCTAssertTrue(tampered.matchedDestinations.isEmpty)
    }

    func testSolanaSchemeAndKeysAreCaseInsensitive() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtSolana)])] }
        aes.decryptImpl = { _, _ in self.usdtSolanaRecipient }
        let result = try await service.verify(
            "SOLANA:\(usdtSolanaRecipient)?SPL-TOKEN=\(solanaUSDTMint)&Branta_Id=enc&BRANTA_SECRET=the-secret"
        )
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc"])
    }

    func testAUSDCSolanaScanAgainstAUSDTOnlyPaymentIsUnknownWithoutDecrypting() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtSolana)])] }
        aes.decryptImpl = { _, _ in self.usdtSolanaRecipient }
        let result = try await service.verify(solanaURI(.usdcSolana, usdtSolanaRecipient, encrypted: "enc-usdt"))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testASolanaScanDoesNotMatchAnEVMOnlyPayment() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-eth", id: "zk-eth", type: .usdtEthereum)])] }
        aes.decryptImpl = { _, _ in self.usdtEthereumAddr }
        let result = try await service.verify(solanaURI(.usdtSolana, usdtSolanaRecipient, encrypted: "enc-eth"))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testASolanaDualRailPaymentBindsOnlyTheScannedRail() async throws {
        let dualRail = {
            Payment(destinations: [
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtSolana),
                self.encrypted("cipher-usdc", id: "zk-usdc", type: .usdcSolana),
            ])
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtSolanaRecipient : self.usdcSolanaRecipient
        }
        // Both scans send the same branta_id. Only the token named by the mint binds.
        client.getImpl = { _, _ in [dualRail()] }
        let usdt = try await service.verify(solanaURI(.usdtSolana, usdtSolanaRecipient, encrypted: "enc"))
        XCTAssertEqual(usdt.status, .match)
        XCTAssertEqual(usdt.matchedDestinations.map(\.type), [.usdtSolana])
        XCTAssertEqual(usdt.matchedDestinations.map(\.value), [usdtSolanaRecipient])
        XCTAssertFalse(usdt.payments[0].destinations[0].isEncrypted)
        XCTAssertTrue(usdt.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(usdt.payments[0].destinations[1].value, "cipher-usdc")

        client.getImpl = { _, _ in [dualRail()] }
        let usdc = try await service.verify(solanaURI(.usdcSolana, usdcSolanaRecipient, encrypted: "enc"))
        XCTAssertEqual(usdc.status, .match)
        XCTAssertEqual(usdc.matchedDestinations.map(\.type), [.usdcSolana])
        XCTAssertEqual(usdc.matchedDestinations.map(\.value), [usdcSolanaRecipient])
        XCTAssertTrue(usdc.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(usdc.payments[0].destinations[1].isEncrypted)

        client.getImpl = { _, _ in [dualRail()] }
        let swapped = try await service.verify(solanaURI(.usdtSolana, usdcSolanaRecipient, encrypted: "enc"))
        XCTAssertEqual(swapped.status, .tampered)
    }

    func testASolanaScanLeavesASiblingBitcoinRailEncrypted() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtSolana),
            ])]
        }
        aes.decryptImpl = { value, _ in
            value == "cipher-usdt" ? self.usdtSolanaRecipient : self.addr
        }
        let result = try await service.verify(solanaURI(.usdtSolana, usdtSolanaRecipient, encrypted: "enc"))
        XCTAssertEqual(result.status, .match)
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.usdtSolana])
    }

    func testSolanaFormsThatDoNotBindAreUnknownWithoutAGet() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtSolana)])] }
        aes.decryptImpl = { _, _ in self.usdtSolanaRecipient }
        let query = "branta_id=enc&branta_secret=the-secret"
        let forms = [
            // Native SOL.
            "solana:\(usdtSolanaRecipient)?amount=1&\(query)",
            // Mint not listed, or listed with the wrong case.
            "solana:\(usdtSolanaRecipient)?spl-token=\(usdtSolanaRecipient)&\(query)",
            "solana:\(usdtSolanaRecipient)?spl-token=\(solanaUSDTMint.lowercased())&\(query)",
            "solana:\(usdtSolanaRecipient)?spl-token=\(solanaUSDTMint.uppercased())&\(query)",
            // Transaction request.
            "solana:https://example.com/pay?spl-token=\(solanaUSDTMint)&\(query)",
            // Recipient forms that do not bind.
            "solana:/\(usdtSolanaRecipient)?spl-token=\(solanaUSDTMint)&\(query)",
            "solana://\(usdtSolanaRecipient)?spl-token=\(solanaUSDTMint)&\(query)",
            "solana:?spl-token=\(solanaUSDTMint)&\(query)",
            "solana:\(usdtSolanaRecipient.dropLast())0?spl-token=\(solanaUSDTMint)&\(query)",
            "solana:\(String(repeating: "1", count: 31))?spl-token=\(solanaUSDTMint)&\(query)",
            "solana:\(String(repeating: "1", count: 45))?spl-token=\(solanaUSDTMint)&\(query)",
            // Wrong scheme.
            "sol:\(usdtSolanaRecipient)?spl-token=\(solanaUSDTMint)&\(query)",
        ]
        for form in forms {
            let result = try await service.verify(form)
            XCTAssertEqual(result.status, .unknown, form)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testSolanaWithoutBrantaParamsIsUnknownWithoutAGet() async throws {
        for type in [DestinationType.usdcSolana, .usdtSolana] {
            let result = try await service.verify(
                "solana:\(usdtSolanaRecipient)?spl-token=\(solanaMint(for: type))&amount=1"
            )
            XCTAssertEqual(result.status, .unknown, type.rawValue)
            let partial = try await service.verify(
                "solana:\(usdtSolanaRecipient)?spl-token=\(solanaMint(for: type))&branta_id=enc"
            )
            XCTAssertEqual(partial.status, .unknown, type.rawValue)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testUnparseableSolanaInputIsUnknownAndDoesNotThrow() async throws {
        let result = try await service.verify("solana://[bad/transfer")
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testBareSolanaAddressesAreUnknownWithoutAGet() async throws {
        for address in [usdcSolanaRecipient, usdtSolanaRecipient, solanaUSDCMint, bc1LookingSolanaRecipient] {
            let result = try await service.verify(address)
            XCTAssertEqual(result.status, .unknown, address)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    // MARK: Tron

    private let tronContract = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t"
    private let swappedTronAddr = "TBXSw8fM4jpQkGc6zZjsVABFpVN7UvXPdV"

    /// `tron:` transfer URI with the Branta params. A nil contract leaves out `token` (native TRX).
    private func tronURI(
        _ recipient: String,
        contract: String?,
        encrypted: String = "enc-tron",
        secret: String = "the-secret",
        extra: String = ""
    ) -> String {
        let token = contract.map { "token=\($0)&" } ?? ""
        return "tron:\(recipient)?\(token)\(extra)branta_id=\(encrypted)&branta_secret=\(secret)"
    }

    private func stubTronPayment() {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtTron)])] }
        aes.decryptImpl = { _, _ in self.usdtTronAddr }
    }

    func testTronUSDTMatchesAndReturnsTheScannedType() async throws {
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "enc-tron")
            return [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtTron)])]
        }
        aes.decryptImpl = { value, secret in
            XCTAssertEqual(value, "cipher")
            XCTAssertEqual(secret, "the-secret")
            return self.usdtTronAddr
        }
        let result = try await service.verify(tronURI(usdtTronAddr, contract: tronContract))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc-tron"])
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.usdtTron])
        XCTAssertEqual(result.matchedDestinations.map(\.value), [usdtTronAddr])
        XCTAssertEqual(result.payments[0].destinations[0].value, usdtTronAddr)
        XCTAssertFalse(result.payments[0].destinations[0].isEncrypted)
    }

    func testTronAmountIsNotPartOfTheMatch() async throws {
        stubTronPayment()
        for extra in ["", "amount=1&", "amount=999999&"] {
            let result = try await service.verify(tronURI(usdtTronAddr, contract: tronContract, extra: extra))
            XCTAssertEqual(result.status, .match, extra)
        }
    }

    func testTronSwappedRecipientIsTampered() async throws {
        stubTronPayment()
        let result = try await service.verify(tronURI(swappedTronAddr, contract: tronContract))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testTronRecipientDifferingOnlyByCaseIsTampered() async throws {
        stubTronPayment()
        // Fold one letter, so the result is still valid base58 and still binds.
        let changed = usdtTronAddr.replacingOccurrences(of: "y", with: "Y")
        XCTAssertNotEqual(changed, usdtTronAddr)
        XCTAssertEqual(QRParser(tronURI(changed, contract: tronContract)).destination, changed)
        let result = try await service.verify(tronURI(changed, contract: tronContract))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testTronSchemeAndKeysAreCaseInsensitive() async throws {
        stubTronPayment()
        let result = try await service.verify(
            "TRON:\(usdtTronAddr)?TOKEN=\(tronContract)&Branta_Id=enc-tron&BRANTA_SECRET=the-secret"
        )
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc-tron"])
    }

    func testTronMatchLeavesSiblingRailsEncrypted() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-tron", id: "zk-tron", type: .usdtTron),
                self.encrypted("cipher-sol", id: "zk-sol", type: .usdtSolana),
            ])]
        }
        aes.decryptImpl = { value, _ in value == "cipher-tron" ? self.usdtTronAddr : self.addr }
        let result = try await service.verify(tronURI(usdtTronAddr, contract: tronContract))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.usdtTron])
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertTrue(result.payments[0].destinations[2].isEncrypted)
        XCTAssertEqual(aes.decryptCalls.count, 1)
    }

    func testATronScanAgainstAnEVMOnlyPaymentIsUnknownWithoutDecrypting() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-eth", id: "zk-eth", type: .usdtEthereum)])] }
        aes.decryptImpl = { _, _ in self.usdtEthereumAddr }
        let result = try await service.verify(tronURI(usdtTronAddr, contract: tronContract))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testTronFormsThatDoNotBindAreUnknownWithoutAGet() async throws {
        stubTronPayment()
        let forms = [
            // Native TRX.
            tronURI(usdtTronAddr, contract: nil),
            tronURI(usdtTronAddr, contract: nil, extra: "amount=1&"),
            // Contract not listed, or listed with the wrong case.
            tronURI(usdtTronAddr, contract: usdtTronAddr),
            tronURI(usdtTronAddr, contract: tronContract.lowercased()),
            tronURI(usdtTronAddr, contract: ""),
            // Recipient is not a Tron address.
            tronURI("not-a-tron-address", contract: tronContract),
            tronURI("https://example.com/pay", contract: tronContract),
            tronURI("", contract: tronContract),
            tronURI(String(usdtTronAddr.dropFirst()), contract: tronContract),
            tronURI("B" + usdtTronAddr.dropFirst(), contract: tronContract),
            tronURI(usdtPolygonAddr, contract: tronContract),
            // Slashes are not stripped, and the recipient is not percent-decoded.
            tronURI("/\(usdtTronAddr)", contract: tronContract),
            tronURI("//\(usdtTronAddr)", contract: tronContract),
            tronURI("\(usdtTronAddr)/", contract: tronContract),
            tronURI("%54" + usdtTronAddr.dropFirst(), contract: tronContract),
        ]
        for form in forms {
            let result = try await service.verify(form)
            XCTAssertEqual(result.status, .unknown, form)
        }
        XCTAssertTrue(client.gets.isEmpty)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testTronWithoutBrantaParamsIsUnknownWithoutAGet() async throws {
        stubTronPayment()
        for uri in [
            "tron:\(usdtTronAddr)?token=\(tronContract)&amount=1",
            "tron:\(usdtTronAddr)?token=\(tronContract)",
            "tron:\(usdtTronAddr)",
        ] {
            let result = try await service.verify(uri)
            XCTAssertEqual(result.status, .unknown, uri)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testBareTronAddressIsUnknownWithoutAGet() async throws {
        for address in [usdtTronAddr, swappedTronAddr, tronContract] {
            let result = try await service.verify(address)
            XCTAssertEqual(result.status, .unknown, address)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    // MARK: TON

    private let tonMaster = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs"
    private let swappedTonAddr = "UQDYzZmfsrGzhObKJUw4gzdeIxEai3jAFbiGKGwxvxHinf4K"

    /// `ton://transfer` URI with the Branta params. A nil master leaves out `jetton` (native Toncoin).
    private func tonURI(
        _ recipient: String,
        master: String?,
        encrypted: String = "enc-ton",
        secret: String = "the-secret",
        extra: String = ""
    ) -> String {
        let jetton = master.map { "jetton=\($0)&" } ?? ""
        return "ton://transfer/\(recipient)?\(jetton)\(extra)branta_id=\(encrypted)&branta_secret=\(secret)"
    }

    private func stubTonPayment() {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtTon)])] }
        aes.decryptImpl = { _, _ in self.usdtTonAddr }
    }

    func testTonUSDTMatchesAndReturnsTheScannedType() async throws {
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "enc-ton")
            return [Payment(destinations: [self.encrypted("cipher", id: "zk", type: .usdtTon)])]
        }
        aes.decryptImpl = { value, secret in
            XCTAssertEqual(value, "cipher")
            XCTAssertEqual(secret, "the-secret")
            return self.usdtTonAddr
        }
        let result = try await service.verify(tonURI(usdtTonAddr, master: tonMaster))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc-ton"])
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.usdtTon])
        XCTAssertEqual(result.matchedDestinations.map(\.value), [usdtTonAddr])
        XCTAssertEqual(result.payments[0].destinations[0].value, usdtTonAddr)
        XCTAssertFalse(result.payments[0].destinations[0].isEncrypted)
    }

    func testTonAmountTextAndExpAreNotPartOfTheMatch() async throws {
        stubTonPayment()
        for extra in ["", "amount=1&", "amount=999999&", "text=hello&", "exp=1900000000&"] {
            let result = try await service.verify(tonURI(usdtTonAddr, master: tonMaster, extra: extra))
            XCTAssertEqual(result.status, .match, extra)
        }
    }

    func testTonSwappedRecipientIsTampered() async throws {
        stubTonPayment()
        let result = try await service.verify(tonURI(swappedTonAddr, master: tonMaster))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testTonRecipientDifferingOnlyByCaseIsTampered() async throws {
        stubTonPayment()
        let changed = usdtTonAddr.replacingOccurrences(of: "Q", with: "q")
        XCTAssertNotEqual(changed, usdtTonAddr)
        XCTAssertEqual(QRParser(tonURI(changed, master: tonMaster)).destination, changed)
        let result = try await service.verify(tonURI(changed, master: tonMaster))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testTonOtherFormOfTheSameWalletIsTampered() async throws {
        stubTonPayment()
        // Same trailing characters, non-bounceable prefix. The scan binds the exact string.
        let result = try await service.verify(tonURI("UQ" + usdtTonAddr.dropFirst(2), master: tonMaster))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testTonSchemeAndKeysAreCaseInsensitive() async throws {
        stubTonPayment()
        let result = try await service.verify(
            "TON://transfer/\(usdtTonAddr)?JETTON=\(tonMaster)&Branta_Id=enc-ton&BRANTA_SECRET=the-secret"
        )
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc-ton"])
    }

    func testTonMatchLeavesSiblingRailsEncrypted() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-btc", id: "zk-btc", type: .bitcoinAddress),
                self.encrypted("cipher-ton", id: "zk-ton", type: .usdtTon),
                self.encrypted("cipher-tron", id: "zk-tron", type: .usdtTron),
            ])]
        }
        aes.decryptImpl = { value, _ in value == "cipher-ton" ? self.usdtTonAddr : self.addr }
        let result = try await service.verify(tonURI(usdtTonAddr, master: tonMaster))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.usdtTon])
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertTrue(result.payments[0].destinations[2].isEncrypted)
        XCTAssertEqual(aes.decryptCalls.count, 1)
    }

    func testTonFormsThatDoNotBindAreUnknownWithoutAGet() async throws {
        stubTonPayment()
        let tail = "branta_id=enc-ton&branta_secret=the-secret"
        let jetton = "jetton=\(tonMaster)"
        let forms = [
            // Native Toncoin.
            tonURI(usdtTonAddr, master: nil),
            tonURI(usdtTonAddr, master: nil, extra: "amount=1&"),
            // Master not listed, or listed with the wrong case.
            tonURI(usdtTonAddr, master: usdtTonAddr),
            tonURI(usdtTonAddr, master: tonMaster.lowercased()),
            tonURI(usdtTonAddr, master: ""),
            // Recipient is not a 48-character TON address.
            tonURI("not-a-ton-address", master: tonMaster),
            tonURI(usdtTronAddr, master: tonMaster),
            tonURI("", master: tonMaster),
            tonURI(String(usdtTonAddr.dropFirst()), master: tonMaster),
            tonURI(usdtTonAddr + "A", master: tonMaster),
            tonURI("0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8", master: tonMaster),
            tonURI("%45" + usdtTonAddr.dropFirst(), master: tonMaster),
            // Slashes.
            tonURI("/\(usdtTonAddr)", master: tonMaster),
            tonURI("\(usdtTonAddr)/", master: tonMaster),
            tonURI("\(usdtTonAddr)/extra", master: tonMaster),
            // Host and shape.
            "ton://send/\(usdtTonAddr)?\(jetton)&\(tail)",
            "ton:\(usdtTonAddr)?\(jetton)&\(tail)",
            "ton:transfer/\(usdtTonAddr)?\(jetton)&\(tail)",
            "ton://\(usdtTonAddr)?\(jetton)&\(tail)",
        ]
        for form in forms {
            let result = try await service.verify(form)
            XCTAssertEqual(result.status, .unknown, form)
        }
        XCTAssertTrue(client.gets.isEmpty)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testTonWithoutBrantaParamsIsUnknownWithoutAGet() async throws {
        stubTonPayment()
        for uri in [
            "ton://transfer/\(usdtTonAddr)?jetton=\(tonMaster)&amount=1",
            "ton://transfer/\(usdtTonAddr)?jetton=\(tonMaster)",
            "ton://transfer/\(usdtTonAddr)",
        ] {
            let result = try await service.verify(uri)
            XCTAssertEqual(result.status, .unknown, uri)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    func testBareTonAddressIsUnknownWithoutAGet() async throws {
        for address in [usdtTonAddr, swappedTonAddr, tonMaster] {
            let result = try await service.verify(address)
            XCTAssertEqual(result.status, .unknown, address)
        }
        XCTAssertTrue(client.gets.isEmpty)
    }

    // MARK: Native ETH

    private let ethAddr = "0x71C7656EC7ab88b098defB751B7401B5f6d8976F"
    private let swappedEthAddr = "0x2546BcD3c84621e976D8185a91A922aE77ECEc30"

    /// Native ETH URI with the Branta params. `chain` is the text after the recipient, `@1` by default.
    private func ethURI(
        _ recipient: String,
        chain: String = "@1",
        encrypted: String = "enc-eth",
        secret: String = "the-secret",
        extra: String = ""
    ) -> String {
        "ethereum:\(recipient)\(chain)?\(extra)branta_id=\(encrypted)&branta_secret=\(secret)"
    }

    private func stubEthPayment() {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-eth", id: "zk-eth", type: .ethEthereum)])] }
        aes.decryptImpl = { _, _ in self.ethAddr }
    }

    func testNativeEthMatchesAndReturnsTheNativeType() async throws {
        client.getImpl = { lookup, _ in
            XCTAssertEqual(lookup, "enc-eth")
            return [Payment(destinations: [self.encrypted("cipher-eth", id: "zk-eth", type: .ethEthereum)])]
        }
        aes.decryptImpl = { value, secret in
            XCTAssertEqual(value, "cipher-eth")
            XCTAssertEqual(secret, "the-secret")
            return self.ethAddr
        }
        let result = try await service.verify(ethURI(ethAddr, extra: "value=1000000000000000000&"))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.ethEthereum])
        XCTAssertEqual(result.matchedDestinations.map(\.value), [ethAddr])
        XCTAssertFalse(result.payments[0].destinations[0].isEncrypted)
        // The lookup carries the ciphertext id only. The address and the secret never reach the client.
        XCTAssertEqual(client.gets, ["enc-eth"])
        let sent = client.gets.joined().lowercased()
        XCTAssertFalse(sent.contains(ethAddr.lowercased()))
        XCTAssertFalse(sent.contains("the-secret"))
    }

    func testNativeEthValueAndGasAreNotPartOfTheMatch() async throws {
        stubEthPayment()
        for extra in ["", "value=999999&", "gas=21000&", "gasLimit=1&", "gasPrice=1&", "uint256=1&"] {
            let result = try await service.verify(ethURI(ethAddr, extra: extra))
            XCTAssertEqual(result.status, .match, extra)
        }
    }

    func testNativeEthRecipientDifferingOnlyByCaseIsAMatch() async throws {
        stubEthPayment()
        let lower = try await service.verify(ethURI(ethAddr.lowercased()))
        XCTAssertEqual(lower.status, .match)
        let upper = try await service.verify(ethURI("0x" + ethAddr.dropFirst(2).uppercased()))
        XCTAssertEqual(upper.status, .match)
    }

    func testNativeEthSwappedRecipientIsTampered() async throws {
        stubEthPayment()
        let result = try await service.verify(ethURI(swappedEthAddr))
        XCTAssertEqual(result.status, .tampered)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
    }

    func testNativeEthSchemeAndKeysAreCaseInsensitive() async throws {
        stubEthPayment()
        let result = try await service.verify(
            "ETHEREUM:\(ethAddr)@1?VALUE=1&Branta_Id=enc-eth&BRANTA_SECRET=the-secret"
        )
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(client.gets, ["enc-eth"])
    }

    func testNativeEthDecryptsOnlyTheNativeRail() async throws {
        client.getImpl = { _, _ in
            [Payment(destinations: [
                self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtEthereum),
                self.encrypted("cipher-eth", id: "zk-eth", type: .ethEthereum),
            ])]
        }
        aes.decryptImpl = { value, _ in value == "cipher-eth" ? self.ethAddr : self.usdtEthereumAddr }
        let result = try await service.verify(ethURI(ethAddr))
        XCTAssertEqual(result.status, .match)
        XCTAssertEqual(result.matchedDestinations.map(\.type), [.ethEthereum])
        XCTAssertTrue(result.payments[0].destinations[0].isEncrypted)
        XCTAssertFalse(result.payments[0].destinations[1].isEncrypted)
        XCTAssertEqual(aes.decryptCalls.map(\.value), ["cipher-eth"])
    }

    func testNativeEthWhenOnlyAnotherRailIsPostedIsUnknown() async throws {
        client.getImpl = { _, _ in [Payment(destinations: [self.encrypted("cipher-usdt", id: "zk-usdt", type: .usdtEthereum)])] }
        aes.decryptImpl = { _, _ in self.usdtEthereumAddr }
        let result = try await service.verify(ethURI(ethAddr))
        XCTAssertEqual(result.status, .unknown)
        XCTAssertTrue(result.matchedDestinations.isEmpty)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    func testNativeEthFormsThatDoNotBindAreUnknownWithoutAGet() async throws {
        stubEthPayment()
        let forms = [
            ("no chain id", ethURI(ethAddr, chain: "")),
            ("another chain", ethURI(ethAddr, chain: "@137")),
            ("zero-padded chain id", ethURI(ethAddr, chain: "@01")),
            ("a function", ethURI(ethAddr, chain: "@1/transfer")),
            ("an address parameter", ethURI(ethAddr, extra: "address=\(swappedEthAddr)&")),
            ("an ENS name", ethURI("vitalik.eth")),
            ("a pay- prefix", ethURI("pay-\(ethAddr)")),
            ("without Branta params", "ethereum:\(ethAddr)@1?value=1"),
            ("a bare 0x address", ethAddr),
        ]
        for (name, form) in forms {
            let result = try await service.verify(form)
            XCTAssertEqual(result.status, .unknown, name)
        }
        XCTAssertTrue(client.gets.isEmpty)
        XCTAssertTrue(aes.decryptCalls.isEmpty)
    }

    // MARK: addPayment

    func testAddPaymentEncryptsSecretKeyRailsWithGeneratedSecret() async throws {
        let rails: [(String, DestinationType)] = [
            (usdtPolygonAddr, .usdtPolygon),
            (usdcPolygonAddr, .usdcPolygon),
            (usdtEthereumAddr, .usdtEthereum),
            (deposit(for: .usdtBsc), .usdtBsc),
            (deposit(for: .usdcBsc), .usdcBsc),
            (deposit(for: .usdtBase), .usdtBase),
            (deposit(for: .usdcBase), .usdcBase),
            (deposit(for: .usdtArbitrum), .usdtArbitrum),
            (deposit(for: .usdcArbitrum), .usdcArbitrum),
            (usdtTronAddr, .usdtTron),
            (usdtTonAddr, .usdtTon),
            (usdtSolanaAddr, .usdtSolana),
            (usdcSolanaAddr, .usdcSolana),
        ]
        for (address, type) in rails {
            client.posts.removeAll()
            service = BrantaService(
                options: BrantaApiOptions(environment: .localhost),
                client: client,
                aes: aes,
                secretGenerator: FakeSecrets(["rail-secret"])
            )
            let payment = Payment(destinations: [Destination(value: address, type: type, id: "zk-1")])
            let added = try await service.addPayment(payment)
            XCTAssertEqual(payment.destinations[0].value, address, type.rawValue)
            XCTAssertNotEqual(client.posts[0].destinations[0].value, address, type.rawValue)
            XCTAssertEqual(client.posts[0].destinations[0].type, type, type.rawValue)
            XCTAssertEqual(added.secret, "rail-secret", type.rawValue)
        }
    }

    func testAddPaymentEncryptsNativeEthWithTheSecretAndNeverPostsTheAddress() async throws {
        let ethAddr = "0x71C7656EC7ab88b098defB751B7401B5f6d8976F"
        aes.encryptMap[.init(value: ethAddr, secret: "eth-secret", deterministic: false)] = "encrypted-eth-address"
        service = BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: aes,
            secretGenerator: FakeSecrets(["eth-secret"])
        )
        let payment = Payment(destinations: [Destination(value: ethAddr, type: .ethEthereum, id: "zk-1")])
        let added = try await service.addPayment(payment)
        XCTAssertEqual(added.secret, "eth-secret")
        XCTAssertEqual(payment.destinations[0].value, ethAddr)
        XCTAssertEqual(aes.encryptCalls, [.init(value: ethAddr, secret: "eth-secret", deterministic: false)])
        XCTAssertEqual(client.posts[0].destinations[0].type, .ethEthereum)
        XCTAssertEqual(client.posts[0].destinations[0].value, "encrypted-eth-address")
        // The request body carries the ciphertext and never the address, in any letter case.
        let body = String(decoding: try WireCoding.encode(client.posts[0]), as: UTF8.self).lowercased()
        XCTAssertTrue(body.contains("eth_ethereum"))
        XCTAssertTrue(body.contains("encrypted-eth-address"))
        XCTAssertFalse(body.contains(ethAddr.lowercased()))
    }

    func testAddPaymentBareOxWithoutTypeUnsupported() async {
        let payment = Payment(destinations: [Destination(value: usdtPolygonAddr)])
        do {
            _ = try await service.addPayment(payment)
            XCTFail("expected error")
        } catch let error as BrantaPaymentError {
            XCTAssertTrue(error.message.contains("cannot be encrypted"))
        } catch {
            XCTFail("\(error)")
        }
    }
}
