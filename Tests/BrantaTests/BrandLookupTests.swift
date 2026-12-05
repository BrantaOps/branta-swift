import XCTest
@testable import Branta

/// Verify of a shared-key brand lookup. The cases in `Tests/Fixtures/brand-lookups.json` are shared by
/// every Branta SDK: the raw lookup body for a brand and what the wallet must be able to read after
/// verify. A null expectation means the field is absent.
final class BrandLookupTests: XCTestCase {
    private struct ExpectedPlatform: Decodable {
        let name: String
        let logoUrl: String?
        let logoLightUrl: String?
    }

    private struct Expected: Decodable {
        let platform: String
        let platformLogoUrl: String?
        let platformLogoLightUrl: String?
        let parentPlatform: ExpectedPlatform?
    }

    private struct BrandCase {
        let name: String
        let uri: String
        let response: Data
        let expected: Expected
    }

    private func brandCases() throws -> [BrandCase] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/brand-lookups.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        return try cases.map { raw in
            BrandCase(
                name: try XCTUnwrap(raw["name"] as? String),
                uri: try XCTUnwrap(raw["uri"] as? String),
                response: try JSONSerialization.data(withJSONObject: try XCTUnwrap(raw["response"])),
                expected: try JSONDecoder().decode(
                    Expected.self,
                    from: JSONSerialization.data(withJSONObject: try XCTUnwrap(raw["expected"]))
                )
            )
        }
    }

    func testBrandLookupsExposeTheBrandAndTheParent() async throws {
        let cases = try brandCases()
        XCTAssertEqual(cases.count, 5)

        for brandCase in cases {
            let name = brandCase.name
            // Staging, so the logo urls in the fixture are the same origin as the API.
            let options = BrantaApiOptions(environment: .staging)
            let client = BrantaClient(
                defaultOptions: options,
                transport: StubTransport(body: String(decoding: brandCase.response, as: UTF8.self))
            )
            let service = BrantaService(
                options: options,
                client: client,
                aes: AESEncryptionService(),
                secretGenerator: GuidSecretGenerator()
            )

            let result = try await service.verify(brandCase.uri)

            XCTAssertEqual(result.status, .match, name)
            XCTAssertEqual(result.payments.count, 1, name)
            guard let payment = result.payments.first else { continue }
            let expected = brandCase.expected

            // The brand arrives as the main card, in the same fields as any platform.
            XCTAssertEqual(payment.platform, expected.platform, name)
            XCTAssertEqual(payment.platformLogoURL, expected.platformLogoUrl, name)
            XCTAssertEqual(payment.platformLogoLightURL, expected.platformLogoLightUrl, name)

            if let parent = expected.parentPlatform {
                XCTAssertEqual(payment.parentPlatform?.name, parent.name, name)
                XCTAssertEqual(payment.parentPlatform?.logoURL, parent.logoUrl, name)
                XCTAssertEqual(payment.parentPlatform?.logoLightURL, parent.logoLightUrl, name)
                XCTAssertNotNil(payment.parentPlatform, name)
            } else {
                XCTAssertNil(payment.parentPlatform, name)
            }

            // A lookup carries the brand as the platform, never as a separate brand.
            XCTAssertNil(payment.brand, name)
            XCTAssertEqual(result.matchedDestinations.map(\.value), ["bc1qgw3dzmhnyvcswc9r0v0z0ajtp8ulm4nuyeahwr"], name)
        }
    }
}
