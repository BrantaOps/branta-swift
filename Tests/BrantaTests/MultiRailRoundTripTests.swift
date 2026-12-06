import XCTest
@testable import Branta

/// Live staging addPayment → verify for every rail.
/// Skipped unless BRANTA_RUN_INTEGRATION=1 and BRANTA_API_KEY is set.
final class MultiRailRoundTripTests: XCTestCase {
    override func setUpWithError() throws {
        if ProcessInfo.processInfo.environment["BRANTA_RUN_INTEGRATION"] != "1" {
            throw XCTSkip("Live lookups skipped unless BRANTA_RUN_INTEGRATION=1")
        }
        if (ProcessInfo.processInfo.environment["BRANTA_API_KEY"] ?? "").isEmpty {
            throw XCTSkip("Live POST skipped unless BRANTA_API_KEY is set")
        }
    }

    private static let bitcoinAddress = "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh"
    private static let bitcoinSwapped = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"

    /// Mixed-case deposit per rail, so the lowercase-scan check differs from the stored text.
    private func deposit(for type: DestinationType) -> String {
        let index = evmTokenRails.firstIndex { $0.type == type }! + 1
        let hex = String(index, radix: 16)
        return "0xAb" + String(repeating: "1", count: 38 - hex.count) + hex
    }

    private static let usdcSolanaRecipient = "H7yyW3Sf7DMRwpovc3DaAsJrkrZ7qxthwdxi45V1EgvA"
    private static let usdtSolanaRecipient = "DcMXDhhFJnoutz8oisA9XKUZRAarDVDqtpGjAcjxcQYL"

    private static let tronRecipient = "TBXSw8fM4jpQkGc6zZjsVABFpVN7UvXPdV"
    private static let tronSwapped = "TD5gsCwxykWsLN9aPrq2TAfNjByuZKYp4E"

    private static let tonRecipient = "EQDtFpEwcFAEcRe5mLVh2N6C0y-_tur3BYOM93pEZPw390by"
    private static let tonSwapped = "UQDYzZmfsrGzhObKJUw4gzdeIxEai3jAFbiGKGwxvxHinf4K"

    private static let ethRecipient = "0x278297528c32eCa01295B0d2135984d3442ec963"
    private static let ethSwapped = "0xAb5801a7D398351b8bE11C439e05C5B3259aeC9B"

    private static let swappedEvm = "0x" + String(repeating: "9", count: 40)

    private func service() -> BrantaService {
        let options = BrantaApiOptions(
            environment: .staging,
            apiKey: ProcessInfo.processInfo.environment["BRANTA_API_KEY"]
        )
        let client = BrantaClient(defaultOptions: options)
        client.integrationMetricsToken = ProcessInfo.processInfo.environment["BRANTA_INTEGRATION_METRICS_TOKEN"] ?? ""
        return BrantaService(
            options: options,
            client: client,
            aes: AESEncryptionService(),
            secretGenerator: GuidSecretGenerator()
        )
    }

    private func rail(for type: DestinationType) -> EVMTokenRail {
        evmTokenRails.first { $0.type == type }!
    }

    /// ERC-681 transfer URI for one EVM rail, as a wallet would show it.
    private func transferURI(_ type: DestinationType, recipient: String, encrypted: String, secret: String) -> String {
        let rail = rail(for: type)
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(recipient)&uint256=1000000&\(components.percentEncodedQuery ?? "")"
    }

    /// Solana Pay transfer URI for one Solana rail, as a wallet would show it.
    private func solanaURI(_ type: DestinationType, recipient: String, encrypted: String, secret: String) -> String {
        let mint = solanaTokenRails.first { $0.type == type }!.mint
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "solana:\(recipient)?spl-token=\(mint)&amount=1&\(components.percentEncodedQuery ?? "")"
    }

    /// `tron:` transfer URI for the Tron rail, as a wallet would show it.
    private func tronURI(_ type: DestinationType, recipient: String, encrypted: String, secret: String) -> String {
        let contract = tronTokenRails.first { $0.type == type }!.contract
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "tron:\(recipient)?token=\(contract)&\(components.percentEncodedQuery ?? "")"
    }

    /// `ton://transfer` URI for the TON rail, as a wallet would show it.
    private func tonURI(_ type: DestinationType, recipient: String, encrypted: String, secret: String) -> String {
        let master = tonTokenRails.first { $0.type == type }!.master
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "ton://transfer/\(recipient)?jetton=\(master)&amount=1&\(components.percentEncodedQuery ?? "")"
    }

    /// Native ETH `ethereum:<address>@1` URI, as a wallet would show it.
    private func nativeEthURI(recipient: String, encrypted: String, secret: String) -> String {
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "ethereum:\(recipient)@1?value=1000000000000000000&\(components.percentEncodedQuery ?? "")"
    }

    private func bitcoinURI(address: String, encrypted: String, secret: String) -> String {
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "branta_id", value: encrypted),
            URLQueryItem(name: "branta_secret", value: secret),
        ]
        return "bitcoin:\(address)?\(components.percentEncodedQuery ?? "")"
    }

    private static func uniq() -> String {
        String(Int(Date().timeIntervalSince1970 * 1000), radix: 16) + String(Int.random(in: 0 ... 0xffffff), radix: 16)
    }

    func testBitcoinRoundTrip() async throws {
        let svc = service()
        let added = try await svc.addPayment(
            PaymentBuilder().addDestination(Self.bitcoinAddress, type: .bitcoinAddress).setTTL(180).build()
        )
        let encrypted = added.payment.destinations[0].value
        XCTAssertNotEqual(encrypted, Self.bitcoinAddress)

        let match = try await svc.verify(bitcoinURI(address: Self.bitcoinAddress, encrypted: encrypted, secret: added.secret))
        XCTAssertEqual(match.status, .match)
        XCTAssertEqual(match.matchedDestinations.map(\.type), [.bitcoinAddress])
        XCTAssertEqual(match.matchedDestinations[0].value, Self.bitcoinAddress)

        let tampered = try await svc.verify(bitcoinURI(address: Self.bitcoinSwapped, encrypted: encrypted, secret: added.secret))
        XCTAssertEqual(tampered.status, .tampered)

        let bare = try await svc.verify(Self.bitcoinAddress)
        XCTAssertEqual(bare.status, .unknown)
    }

    func testEveryEVMRailRoundTripsThroughERC681() async throws {
        let svc = service()
        for rail in evmTokenRails {
            let type = rail.type
            let address = deposit(for: type)
            let added = try await svc.addPayment(
                PaymentBuilder().addDestination(address, type: type).setTTL(180).build()
            )
            let encrypted = added.payment.destinations[0].value
            XCTAssertEqual(added.payment.destinations[0].type, type, type.rawValue)
            XCTAssertNotEqual(encrypted, address, type.rawValue)

            let match = try await svc.verify(
                transferURI(type, recipient: address, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(match.status, .match, type.rawValue)
            XCTAssertEqual(match.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].value, address, type.rawValue)

            let folded = try await svc.verify(
                transferURI(type, recipient: address.lowercased(), encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(folded.status, .match, type.rawValue)

            let tampered = try await svc.verify(
                transferURI(type, recipient: Self.swappedEvm, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(tampered.status, .tampered, type.rawValue)

            let bare = try await svc.verify(address)
            XCTAssertEqual(bare.status, .unknown, type.rawValue)

            let noBranta = try await svc.verify(
                "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(address)&uint256=1000000"
            )
            XCTAssertEqual(noBranta.status, .unknown, type.rawValue)
        }
    }

    func testEverySolanaRailRoundTripsThroughSolanaPay() async throws {
        let svc = service()
        let cases: [(DestinationType, String, String)] = [
            (.usdcSolana, Self.usdcSolanaRecipient, Self.usdtSolanaRecipient),
            (.usdtSolana, Self.usdtSolanaRecipient, Self.usdcSolanaRecipient),
        ]
        for (type, recipient, swapped) in cases {
            let added = try await svc.addPayment(
                PaymentBuilder().addDestination(recipient, type: type).setTTL(180).build()
            )
            let encrypted = added.payment.destinations[0].value
            XCTAssertEqual(added.payment.destinations[0].type, type, type.rawValue)
            XCTAssertNotEqual(encrypted, recipient, type.rawValue)

            let match = try await svc.verify(
                solanaURI(type, recipient: recipient, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(match.status, .match, type.rawValue)
            XCTAssertEqual(match.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].value, recipient, type.rawValue)

            let tampered = try await svc.verify(
                solanaURI(type, recipient: swapped, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(tampered.status, .tampered, type.rawValue)

            let bare = try await svc.verify(recipient)
            XCTAssertEqual(bare.status, .unknown, type.rawValue)

            let mint = solanaTokenRails.first { $0.type == type }!.mint
            let noBranta = try await svc.verify("solana:\(recipient)?spl-token=\(mint)&amount=1")
            XCTAssertEqual(noBranta.status, .unknown, type.rawValue)
        }
    }

    func testEveryTronRailRoundTripsThroughTronURI() async throws {
        let svc = service()
        for rail in tronTokenRails {
            let type = rail.type
            let added = try await svc.addPayment(
                PaymentBuilder().addDestination(Self.tronRecipient, type: type).setTTL(180).build()
            )
            let encrypted = added.payment.destinations[0].value
            XCTAssertEqual(added.payment.destinations[0].type, type, type.rawValue)
            XCTAssertNotEqual(encrypted, Self.tronRecipient, type.rawValue)

            let match = try await svc.verify(
                tronURI(type, recipient: Self.tronRecipient, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(match.status, .match, type.rawValue)
            XCTAssertEqual(match.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].value, Self.tronRecipient, type.rawValue)

            let tampered = try await svc.verify(
                tronURI(type, recipient: Self.tronSwapped, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(tampered.status, .tampered, type.rawValue)

            let bare = try await svc.verify(Self.tronRecipient)
            XCTAssertEqual(bare.status, .unknown, type.rawValue)

            let noBranta = try await svc.verify("tron:\(Self.tronRecipient)?token=\(rail.contract)")
            XCTAssertEqual(noBranta.status, .unknown, type.rawValue)
        }
    }

    func testEveryTonRailRoundTripsThroughTonURI() async throws {
        let svc = service()
        for rail in tonTokenRails {
            let type = rail.type
            let added = try await svc.addPayment(
                PaymentBuilder().addDestination(Self.tonRecipient, type: type).setTTL(180).build()
            )
            let encrypted = added.payment.destinations[0].value
            XCTAssertEqual(added.payment.destinations[0].type, type, type.rawValue)
            XCTAssertNotEqual(encrypted, Self.tonRecipient, type.rawValue)

            let match = try await svc.verify(
                tonURI(type, recipient: Self.tonRecipient, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(match.status, .match, type.rawValue)
            XCTAssertEqual(match.matchedDestinations.map(\.type), [type], type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].value, Self.tonRecipient, type.rawValue)

            let tampered = try await svc.verify(
                tonURI(type, recipient: Self.tonSwapped, encrypted: encrypted, secret: added.secret)
            )
            XCTAssertEqual(tampered.status, .tampered, type.rawValue)

            let bare = try await svc.verify(Self.tonRecipient)
            XCTAssertEqual(bare.status, .unknown, type.rawValue)

            let noBranta = try await svc.verify("ton://transfer/\(Self.tonRecipient)?jetton=\(rail.master)")
            XCTAssertEqual(noBranta.status, .unknown, type.rawValue)
        }
    }

    func testNativeEthRoundTripsThroughEthereumURI() async throws {
        let svc = service()
        let added = try await svc.addPayment(
            PaymentBuilder().addDestination(Self.ethRecipient, type: .ethEthereum).setTTL(180).build()
        )
        let encrypted = added.payment.destinations[0].value
        XCTAssertEqual(added.payment.destinations[0].type, .ethEthereum)
        XCTAssertNotEqual(encrypted, Self.ethRecipient)

        let match = try await svc.verify(
            nativeEthURI(recipient: Self.ethRecipient, encrypted: encrypted, secret: added.secret)
        )
        XCTAssertEqual(match.status, .match)
        XCTAssertEqual(match.matchedDestinations.map(\.type), [.ethEthereum])
        XCTAssertEqual(match.matchedDestinations[0].value, Self.ethRecipient)

        let folded = try await svc.verify(
            nativeEthURI(recipient: Self.ethRecipient.lowercased(), encrypted: encrypted, secret: added.secret)
        )
        XCTAssertEqual(folded.status, .match)

        let tampered = try await svc.verify(
            nativeEthURI(recipient: Self.ethSwapped, encrypted: encrypted, secret: added.secret)
        )
        XCTAssertEqual(tampered.status, .tampered)

        let bare = try await svc.verify(Self.ethRecipient)
        XCTAssertEqual(bare.status, .unknown)

        let noBranta = try await svc.verify("ethereum:\(Self.ethRecipient)@1?value=1000000000000000000")
        XCTAssertEqual(noBranta.status, .unknown)
    }

    func testDerivedKeyRailsRoundTrip() async throws {
        let svc = service()
        let cases: [(DestinationType, () -> String)] = [
            (.bolt11, { "lnbc\(Self.uniq())n1ptest" }),
            (.arkAddress, { "ark1qqroundtrip\(Self.uniq())" }),
            (.silentPayment, { "sp1qqroundtrip\(Self.uniq())" }),
            // Long enough to be an invoice, with only Bech32 characters. `b`, `i`, `o`, and `1` are not in the set.
            (.sparkInvoice, {
                let suffix = Self.uniq()
                    .replacingOccurrences(of: "b", with: "q")
                    .replacingOccurrences(of: "i", with: "q")
                    .replacingOccurrences(of: "o", with: "q")
                    .replacingOccurrences(of: "1", with: "q")
                return "spark1\(String(repeating: "q", count: 100))\(suffix)"
            }),
        ]
        for (type, factory) in cases {
            let value = factory()
            let payment = PaymentBuilder().addDestination(value, type: type).setTTL(180).build()
            let added = try await svc.addPayment(payment)
            XCTAssertEqual(added.payment.destinations[0].type, type, type.rawValue)
            XCTAssertNotEqual(added.payment.destinations[0].value, value, type.rawValue)

            let match = try await svc.verify(value)
            XCTAssertEqual(match.status, .match, type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].type, type, type.rawValue)
            XCTAssertEqual(match.matchedDestinations[0].value.lowercased(), value.lowercased(), type.rawValue)

            let miss = try await svc.verify(factory())
            XCTAssertEqual(miss.status, .unknown, type.rawValue)
        }
    }

    func testAnEthereumScanDoesNotBindAPolygonOnlyPayment() async throws {
        let address = deposit(for: .usdtPolygon)
        let svc = service()
        let added = try await svc.addPayment(
            PaymentBuilder().addDestination(address, type: .usdtPolygon).setTTL(180).build()
        )
        let encrypted = added.payment.destinations[0].value

        let cross = try await svc.verify(
            transferURI(.usdtEthereum, recipient: address, encrypted: encrypted, secret: added.secret)
        )
        XCTAssertEqual(cross.status, .unknown)

        let correct = try await svc.verify(
            transferURI(.usdtPolygon, recipient: address, encrypted: encrypted, secret: added.secret)
        )
        XCTAssertEqual(correct.status, .match)
    }

    func testADualTokenPaymentBindsOnlyTheScannedToken() async throws {
        let usdt = deposit(for: .usdtEthereum)
        let usdc = deposit(for: .usdcEthereum)
        let svc = service()
        let added = try await svc.addPayment(
            PaymentBuilder()
                .addDestination(usdt, type: .usdtEthereum)
                .addDestination(usdc, type: .usdcEthereum)
                .setTTL(180)
                .build()
        )
        let encryptedUsdt = added.payment.destinations[0].value

        let matchUsdt = try await svc.verify(
            transferURI(.usdtEthereum, recipient: usdt, encrypted: encryptedUsdt, secret: added.secret)
        )
        XCTAssertEqual(matchUsdt.status, .match)
        XCTAssertEqual(matchUsdt.matchedDestinations.map(\.type), [.usdtEthereum])
        XCTAssertEqual(matchUsdt.payments[0].destinations.first { $0.type == .usdcEthereum }?.isEncrypted, true)

        // A USDC scan carrying the USDT ciphertext decrypts the USDT row, but USDC has no matching address.
        let swapped = try await svc.verify(
            transferURI(.usdtEthereum, recipient: Self.swappedEvm, encrypted: encryptedUsdt, secret: added.secret)
        )
        XCTAssertEqual(swapped.status, .tampered)
    }

    func testADualSolanaPaymentBindsOnlyTheScannedToken() async throws {
        let usdc = Self.usdcSolanaRecipient
        let usdt = Self.usdtSolanaRecipient
        let svc = service()
        let added = try await svc.addPayment(
            PaymentBuilder()
                .addDestination(usdc, type: .usdcSolana)
                .addDestination(usdt, type: .usdtSolana)
                .setTTL(180)
                .build()
        )
        let encryptedUsdc = added.payment.destinations[0].value

        let matchUsdc = try await svc.verify(
            solanaURI(.usdcSolana, recipient: usdc, encrypted: encryptedUsdc, secret: added.secret)
        )
        XCTAssertEqual(matchUsdc.status, .match)
        XCTAssertEqual(matchUsdc.matchedDestinations.map(\.type), [.usdcSolana])
        XCTAssertEqual(matchUsdc.payments[0].destinations.first { $0.type == .usdtSolana }?.isEncrypted, true)

        // A USDT scan carrying the USDC ciphertext decrypts nothing, because the mint names the other rail.
        let cross = try await svc.verify(
            solanaURI(.usdtSolana, recipient: usdt, encrypted: encryptedUsdc, secret: added.secret)
        )
        XCTAssertEqual(cross.matchedDestinations.map(\.type), [.usdtSolana])
        XCTAssertEqual(cross.payments[0].destinations.first { $0.type == .usdcSolana }?.isEncrypted, true)

        let swapped = try await svc.verify(
            solanaURI(.usdcSolana, recipient: usdt, encrypted: encryptedUsdc, secret: added.secret)
        )
        XCTAssertEqual(swapped.status, .tampered)
    }
}
