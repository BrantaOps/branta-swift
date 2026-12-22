import XCTest
@testable import Branta

final class APIKeyEnvironmentTests: XCTestCase {
    private let hex = String(repeating: "a1", count: 32)
    private var liveKey: String { "branta_live_" + hex }
    private var stagingKey: String { "branta_staging_" + hex }
    private var devKey: String { "branta_dev_" + hex }

    private func client(
        environment: BrantaEnvironment?,
        apiKey: String?,
        body: String = #"{"destinations":[{"value":"abc"}]}"#
    ) -> (BrantaClient, StubTransport) {
        let transport = StubTransport(body: body)
        let options = BrantaApiOptions(environment: environment, apiKey: apiKey)
        return (BrantaClient(defaultOptions: options, transport: transport), transport)
    }

    private func payment() -> Payment {
        Payment(destinations: [Destination(value: "abc")])
    }

    func testHosts() {
        XCTAssertEqual(BrantaEnvironment.production.url, "https://api.branta.pro")
        XCTAssertEqual(BrantaEnvironment.staging.url, "https://api.staging.branta.pro")
        XCTAssertEqual(BrantaEnvironment.localhost.url, "http://localhost:3000")
    }

    func testPrefixToEnvironment() {
        XCTAssertEqual(apiKeyEnvironment(liveKey), .production)
        XCTAssertEqual(apiKeyEnvironment(stagingKey), .staging)
        XCTAssertEqual(apiKeyEnvironment(devKey), .localhost)
        XCTAssertNil(apiKeyEnvironment(hex))
        XCTAssertNil(apiKeyEnvironment(""))
    }

    func testLabels() {
        XCTAssertEqual(BrantaEnvironment.production.label, "Production")
        XCTAssertEqual(BrantaEnvironment.staging.label, "Staging")
        XCTAssertEqual(BrantaEnvironment.localhost.label, "Localhost")
    }

    func testMatchingKeysArePosted() async throws {
        let cases: [(BrantaEnvironment, String)] = [
            (.production, liveKey), (.staging, stagingKey), (.localhost, devKey),
        ]
        for (environment, key) in cases {
            let (client, transport) = client(environment: environment, apiKey: key)
            _ = try await client.postPayment(payment(), options: nil)
            XCTAssertEqual(transport.requests.count, 1, "\(environment)")
            XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer \(key)")
        }
    }

    func testUnsetEnvironmentIsStaging() async throws {
        let (client, transport) = client(environment: nil, apiKey: stagingKey)
        _ = try await client.postPayment(payment(), options: nil)
        XCTAssertEqual(transport.requests.count, 1)

        let (live, liveTransport) = self.client(environment: nil, apiKey: liveKey)
        do {
            _ = try await live.postPayment(payment(), options: nil)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.reason, .apiKeyWrongEnvironment)
        }
        XCTAssertTrue(liveTransport.requests.isEmpty)
    }

    func testLegacyUnprefixedKeyIsNotChecked() async throws {
        for environment in [BrantaEnvironment.production, .staging, .localhost] {
            let (client, transport) = client(environment: environment, apiKey: hex)
            _ = try await client.postPayment(payment(), options: nil)
            XCTAssertEqual(transport.requests.count, 1, "\(environment)")
        }
    }

    func testWrongEnvironmentThrowsBeforeAnyRequest() async {
        let (client, transport) = client(environment: .staging, apiKey: liveKey)
        do {
            _ = try await client.postPayment(payment(), options: nil)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.reason, .apiKeyWrongEnvironment)
            XCTAssertEqual(error.reason?.rawValue, "api_key_wrong_environment")
            XCTAssertEqual(
                error.message,
                "This API key was issued for Production but the SDK is set to Staging. "
                    + "Use a Staging key, or change the environment."
            )
            XCTAssertFalse(error.message.contains(liveKey))
            XCTAssertFalse(error.message.contains(hex))
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testPerCallOptionsAreChecked() async {
        let (client, transport) = client(environment: .production, apiKey: liveKey)
        let override = BrantaApiOptions(environment: .localhost)
        do {
            _ = try await client.postPayment(payment(), options: override)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.reason, .apiKeyWrongEnvironment)
            XCTAssertTrue(error.message.contains("issued for Production but the SDK is set to Localhost"))
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testIsAPIKeyValidIsFalseWithoutRequestOnMismatch() async throws {
        let (client, transport) = client(environment: .production, apiKey: stagingKey)
        let valid = try await client.isAPIKeyValid(options: nil)
        XCTAssertFalse(valid)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testIsAPIKeyValidRequestsWhenKeyMatches() async throws {
        let (client, transport) = client(environment: .production, apiKey: liveKey)
        _ = try await client.isAPIKeyValid(options: nil)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://api.branta.pro/v2/api-keys/health-check")
    }

    func testMissingKeyStillUnauthorized() async {
        let (client, transport) = client(environment: .production, apiKey: nil)
        do {
            _ = try await client.postPayment(payment(), options: nil)
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.message, "Unauthorized")
            XCTAssertNil(error.reason)
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testVerifyNeedsNoKey() async throws {
        let (client, transport) = client(environment: .production, apiKey: nil, body: "[]")
        let payments = try await client.getPayments(destinationValue: "abc", options: nil)
        XCTAssertTrue(payments.isEmpty)
        XCTAssertEqual(transport.requests.first?.url?.host, "api.branta.pro")
    }

    func testServiceAddPaymentSurfacesTheReason() async {
        let fake = FakeClient()
        fake.postImpl = { _, _ in
            throw BrantaPaymentError(message: "m", reason: .apiKeyWrongEnvironment)
        }
        let service = BrantaService(
            options: BrantaApiOptions(environment: .staging, apiKey: liveKey),
            client: fake,
            aes: FakeAES(),
            secretGenerator: FakeSecrets(["s"])
        )
        do {
            _ = try await service.addPayment(
                Payment(destinations: [Destination(value: "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")])
            )
            XCTFail("expected throw")
        } catch let error as BrantaPaymentError {
            XCTAssertEqual(error.reason, .apiKeyWrongEnvironment)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testErrorInitKeepsOldShape() {
        let error = BrantaPaymentError(message: "x")
        XCTAssertNil(error.reason)
        XCTAssertEqual(error, BrantaPaymentError(message: "x", reason: nil))
        XCTAssertNotEqual(error, BrantaPaymentError(message: "x", reason: .apiKeyWrongEnvironment))
    }
}

final class TimeoutOptionTests: XCTestCase {
    func testDefaultIs30Seconds() {
        XCTAssertEqual(defaultHTTPTimeout, 30)
        XCTAssertEqual(URLSessionTransport().timeout, 30)
    }

    func testCustomTimeoutIsUsed() throws {
        _ = try BrantaService(options: BrantaApiOptions(environment: .production), timeout: 5)
        let transport = URLSessionTransport(timeout: 5)
        XCTAssertEqual(transport.timeout, 5)
        XCTAssertEqual(transport.session.configuration.timeoutIntervalForRequest, 5)
    }

    func testInvalidTimeoutsThrow() {
        for bad: TimeInterval in [0, -1, .infinity, .nan] {
            XCTAssertThrowsError(try BrantaService(timeout: bad), "\(bad)") { error in
                let error = error as? BrantaPaymentError
                XCTAssertEqual(error?.message, "Branta: timeout must be a positive number of seconds.")
                XCTAssertNil(error?.reason)
            }
        }
    }

    func testTimeoutOnPostThrowsAndOnLookupIsIncomplete() async throws {
        let transport = StubTransport(body: "")
        transport.error = URLError(.timedOut)
        let client = BrantaClient(
            defaultOptions: BrantaApiOptions(environment: .production, apiKey: "legacy"),
            transport: transport
        )
        do {
            _ = try await client.getPayments(destinationValue: "abc", options: nil)
            XCTFail("expected incomplete")
        } catch LookupFailure.incomplete {
        } catch {
            XCTFail("unexpected \(error)")
        }
        do {
            _ = try await client.postPayment(Payment(destinations: [Destination(value: "abc")]), options: nil)
            XCTFail("expected throw")
        } catch {
            XCTAssertTrue(error is URLError || error is BrantaPaymentError)
        }
    }
}
