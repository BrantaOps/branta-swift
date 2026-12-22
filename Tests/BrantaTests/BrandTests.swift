import XCTest
@testable import Branta

private func wireObject(_ payment: Payment) throws -> [String: Any] {
    let data = try WireCoding.encode(payment)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func brandBody(_ object: [String: Any]) -> [String: String]? {
    (object["brand"] as? [String: Any])?.compactMapValues { $0 as? String }
}

final class BrandTests: XCTestCase {
    private let expected = [
        "name": "Acme",
        "logo_url": "https://example.com/a.png",
        "logo_light_url": "https://example.com/a-light.png",
    ]

    func testSetBrandSendsBrandAndNoChildPlatform() throws {
        let payment = PaymentBuilder()
            .addDestination("addr", type: .bitcoinAddress)
            .setBrand(name: "Acme", logoURL: "https://example.com/a.png", logoLightURL: "https://example.com/a-light.png")
            .build()
        XCTAssertEqual(payment.brand?.name, "Acme")
        let object = try wireObject(payment)
        XCTAssertEqual(brandBody(object), expected)
        XCTAssertNil(object["child_platform"])
    }

    func testSetBrandOmitsNilLogos() throws {
        let payment = PaymentBuilder().addDestination("addr").setBrand(name: "Acme").build()
        let object = try wireObject(payment)
        XCTAssertEqual(brandBody(object), ["name": "Acme"])
    }

    func testNoBrandOmitsKey() throws {
        let object = try wireObject(Payment(destinations: [Destination(value: "abc")]))
        XCTAssertNil(object["brand"])
        XCTAssertNil(object["child_platform"])
    }

    func testParseBrand() throws {
        let payment = try WireCoding.decodePayment(Data(#"{"destinations":[],"brand":{"name":"B","logo_url":"https://x/l.png"}}"#.utf8))
        XCTAssertEqual(payment.brand?.name, "B")
        XCTAssertEqual(payment.brand?.logoURL, "https://x/l.png")
    }

    func testParseIgnoresChildPlatformRemovedIn5() throws {
        let payment = try WireCoding.decodePayment(Data(#"{"destinations":[],"child_platform":{"name":"C","logo_light_url":"https://x/ll.png"}}"#.utf8))
        XCTAssertNil(payment.brand)
    }

    func testParseBrandIsUsedWhenChildPlatformIsAlsoPresent() throws {
        let payment = try WireCoding.decodePayment(Data(#"{"destinations":[],"brand":{"name":"B"},"child_platform":{"name":"C"}}"#.utf8))
        XCTAssertEqual(payment.brand?.name, "B")
    }

    func testParseNeitherLeavesNil() throws {
        let payment = try WireCoding.decodePayment(Data(#"{"destinations":[]}"#.utf8))
        XCTAssertNil(payment.brand)
    }

    private func makeService(_ client: FakeClient, _ aes: FakeAES) -> BrantaService {
        BrantaService(
            options: BrantaApiOptions(environment: .localhost),
            client: client,
            aes: aes,
            secretGenerator: FakeSecrets(["bitcoin-secret"])
        )
    }

    func testAddPaymentLeavesCallerUnchangedAndCopyCarriesBrand() async throws {
        let client = FakeClient()
        let aes = FakeAES()
        let payment = PaymentBuilder()
            .addDestination("1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", type: .bitcoinAddress)
            .setBrand(name: "Acme", logoURL: "https://example.com/a.png")
            .build()
        _ = try await makeService(client, aes).addPayment(payment)
        XCTAssertEqual(payment.destinations[0].value, "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(payment.brand?.name, "Acme")
        XCTAssertEqual(client.posts[0].brand?.name, "Acme")
        XCTAssertEqual(client.posts[0].brand?.logoURL, "https://example.com/a.png")
        XCTAssertNotEqual(client.posts[0].destinations[0].value, payment.destinations[0].value)
    }
}
