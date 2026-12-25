import Foundation

protocol SecretGenerating {
    func generate() -> String
    var deterministicNonce: Bool { get }
}

struct GuidSecretGenerator: SecretGenerating {
    func generate() -> String { UUID().uuidString.lowercased() }
    var deterministicNonce: Bool { false }
}

public final class BrantaService {
    private let defaultOptions: BrantaApiOptions?
    private let client: BrantaClienting
    private let aes: AESEncrypting
    private let secretGenerator: SecretGenerating

    public init(options: BrantaApiOptions = BrantaApiOptions()) {
        self.defaultOptions = options
        self.client = BrantaClient(defaultOptions: options)
        self.aes = AESEncryptionService()
        self.secretGenerator = GuidSecretGenerator()
    }

    /// `timeout` is the wall-clock limit for each HTTP call (`verify`, `addPayment`, `isAPIKeyValid`), in seconds.
    /// It must be a positive, finite number, or this throws. The default is 30. A lookup that times out is
    /// `incomplete`. A post that times out throws.
    public init(options: BrantaApiOptions = BrantaApiOptions(), timeout: TimeInterval) throws {
        try validateTimeout(timeout)
        self.defaultOptions = options
        self.client = BrantaClient(defaultOptions: options, transport: URLSessionTransport(timeout: timeout))
        self.aes = AESEncryptionService()
        self.secretGenerator = GuidSecretGenerator()
    }

    init(
        options: BrantaApiOptions?,
        client: BrantaClienting,
        aes: AESEncrypting,
        secretGenerator: SecretGenerating
    ) {
        self.defaultOptions = options
        self.client = client
        self.aes = aes
        self.secretGenerator = secretGenerator
    }

    /// Parses a scanned QR or pasted text and looks it up.
    ///
    /// A swapped address or a derived-key plaintext that is not the scanned value is `tampered`.
    /// A 404 is `unknown`. Any other non-OK response, a network/timeout failure, or a malformed
    /// GET body is `incomplete`. A logo URL on the wrong origin still throws.
    public func verify(_ input: String, options: BrantaApiOptions? = nil) async throws -> VerifyResult {
        let parser = QRParser(input)
        do {
            return try await verifyParsed(parser, options: options)
        } catch LookupFailure.tampered {
            return VerifyResult(status: .tampered, verifyURL: unresolvedVerifyURL(parser, options: options))
        } catch LookupFailure.incomplete {
            return VerifyResult(status: .incomplete, verifyURL: unresolvedVerifyURL(parser, options: options))
        }
    }

    /// Encrypts a copy of `payment` and posts that copy. A failed post leaves the caller's payment plaintext.
    public func addPayment(_ payment: Payment, options: BrantaApiOptions? = nil) async throws -> AddPaymentResult {
        var submitted = payment
        foldDescriptionIntoMetadata(&submitted)

        var dek: String?
        if let metadata = submitted.metadata, !metadata.isEmpty, !submitted.destinations.isEmpty {
            dek = secretGenerator.generate()
            submitted.metadata = try aes.encrypt(value: metadata, secret: dek ?? "", deterministicNonce: false)
        }

        let secret = secretGenerator.generate()
        var encryptedToKey: [String: String] = [:]

        for index in submitted.destinations.indices {
            if submitted.destinations[index].id?.isEmpty != false {
                submitted.destinations[index].id = UUID().uuidString.lowercased()
            }

            var destType = submitted.destinations[index].type
            if destType == nil {
                destType = detectPlainTextType(submitted.destinations[index].value)
                if let destType {
                    submitted.destinations[index].type = destType
                }
            }

            if let destType, isSecretKeyAddressType(destType) {
                let ciphertext = try aes.encrypt(
                    value: submitted.destinations[index].value,
                    secret: secret,
                    deterministicNonce: secretGenerator.deterministicNonce
                )
                submitted.destinations[index].value = ciphertext
                encryptedToKey[ciphertext] = secret
                if let dek {
                    submitted.destinations[index].encryptedDek = try aes.encrypt(value: dek, secret: secret, deterministicNonce: false)
                }
                continue
            }

            guard derivedKeyType(of: submitted.destinations[index].value) != nil else {
                let name = submitted.destinations[index].type?.rawValue ?? ""
                throw BrantaPaymentError(message: "destination type '\(name)' cannot be encrypted")
            }
            let normalized = submitted.destinations[index].value.lowercased()
            let key = normalizedHash(normalized)
            let ciphertext = try aes.encrypt(value: normalized, secret: key, deterministicNonce: true)
            submitted.destinations[index].value = ciphertext
            encryptedToKey[ciphertext] = key
            if let dek {
                submitted.destinations[index].encryptedDek = try aes.encrypt(value: dek, secret: key, deterministicNonce: false)
            }
        }

        let primary = submitted.destinations.first?.value ?? ""
        guard let response = try await client.postPayment(submitted, options: options) else {
            throw BrantaPaymentError(message: "No payment returned from server.")
        }

        var keys: [(String, String)] = []
        for destination in response.destinations {
            guard let id = destination.id, !id.isEmpty, let key = encryptedToKey[destination.value] else { continue }
            if keys.contains(where: { $0.0 == id }) { continue }
            keys.append((id, key))
        }

        return AddPaymentResult(
            payment: response,
            secret: secret,
            verifyURL: buildVerifyURL(options: options, paymentLookup: primary, keys: keys)
        )
    }

    public func isAPIKeyValid(options: BrantaApiOptions? = nil) async throws -> Bool {
        try await client.isAPIKeyValid(options: options)
    }

    private func verifyParsed(_ parser: QRParser, options: BrantaApiOptions?) async throws -> VerifyResult {
        let expectedOnChain = try uniformOnChainAddress(parser)

        if parser.hasUnverifiableInstruction {
            return VerifyResult(status: .unknown, verifyURL: unresolvedVerifyURL(parser, options: options))
        }

        if parser.isOnChainZK() {
            let additional = parser.destinations.compactMap { destination -> String? in
                derivedKeyType(of: destination.value) == nil ? nil : destination.value
            }
            if (expectedOnChain ?? "").isEmpty && additional.isEmpty {
                return VerifyResult(status: .unknown, verifyURL: unresolvedVerifyURL(parser, options: options))
            }
            let (payments, verifyURL) = try await lookupByBrantaID(
                lookupValue: parser.onChainEncryptionText,
                encryptionKey: parser.onChainEncryptionSecret,
                additionalHashValues: additional,
                expectedOnChainAddress: expectedOnChain ?? "",
                expectedOnChainTypes: Set(parser.expectedSecretKeyTypes),
                options: options
            )
            return toVerifyResult(payments, verifyURL)
        }

        let destination = parser.destination ?? ""
        if derivedKeyType(of: destination) == nil {
            return VerifyResult(status: .unknown, verifyURL: unresolvedVerifyURL(parser, options: options))
        }

        let (payments, verifyURL) = try await lookupByDerivedKey(destination, options: options)
        return toVerifyResult(payments, verifyURL)
    }

    private func lookupByBrantaID(
        lookupValue: String,
        encryptionKey: String,
        additionalHashValues: [String],
        expectedOnChainAddress: String,
        expectedOnChainTypes: Set<DestinationType>,
        options: BrantaApiOptions?
    ) async throws -> ([Payment], String) {
        var payments = try await client.getPayments(destinationValue: lookupValue, options: options)
        var keys: [(String, String)] = []
        var bound: [Payment] = []
        for index in payments.indices {
            let onChainBound = try decryptDestinations(
                payment: &payments[index],
                encryptionKey: encryptionKey,
                keys: &keys,
                expectedOnChainAddress: expectedOnChainAddress,
                expectedOnChainTypes: expectedOnChainTypes
            )
            var hashesBound = true
            for value in additionalHashValues {
                if try !decryptDerivedKeyDestinations(payment: &payments[index], plainValue: value, keys: &keys) {
                    hashesBound = false
                }
            }
            let hasPayable = !expectedOnChainAddress.isEmpty || !additionalHashValues.isEmpty
            if hasPayable && onChainBound && hashesBound {
                bound.append(payments[index])
            }
        }
        return (bound, buildVerifyURL(options: options, paymentLookup: lookupValue, keys: keys))
    }

    private func lookupByDerivedKey(_ destinationValue: String, options: BrantaApiOptions?) async throws -> ([Payment], String) {
        let normalized = destinationValue.lowercased()
        let lookupValue = try derivedLookupValue(normalized)
        var payments = try await client.getPayments(destinationValue: lookupValue, options: options)
        var keys: [(String, String)] = []
        var bound: [Payment] = []
        for index in payments.indices {
            if try decryptDerivedKeyDestinations(payment: &payments[index], plainValue: normalized, keys: &keys) {
                bound.append(payments[index])
            }
        }
        return (bound, buildVerifyURL(options: options, paymentLookup: lookupValue, keys: keys))
    }

    private func derivedLookupValue(_ normalizedDestination: String) throws -> String {
        try aes.encrypt(
            value: normalizedDestination,
            secret: normalizedHash(normalizedDestination),
            deterministicNonce: true
        )
    }

    /// The link for a result that did not come back from a lookup. It carries `branta_id` or an encrypted value, never a
    /// readable destination, because opening the link sends its path to Branta. Empty when there is neither.
    private func unresolvedVerifyURL(_ parser: QRParser, options: BrantaApiOptions?) -> String {
        if !parser.onChainEncryptionText.isEmpty {
            return buildVerifyURL(options: options, paymentLookup: parser.onChainEncryptionText)
        }

        guard let destination = parser.destination, derivedKeyType(of: destination) != nil else { return "" }
        // If encryption fails, a missing link is better than a readable one, and the status still stands.
        guard let lookupValue = try? derivedLookupValue(destination.lowercased()) else { return "" }
        return buildVerifyURL(options: options, paymentLookup: lookupValue)
    }

    private func uniformOnChainAddress(_ parser: QRParser) throws -> String? {
        var first: String?
        for destination in parser.destinations {
            guard destination.secretKey else { continue }
            if destination.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            if first == nil {
                first = destination.value
                continue
            }
            if let first, !addressesMatch(first, destination.value) {
                throw LookupFailure.tampered
            }
        }
        return first
    }

    @discardableResult
    private func decryptDestinations(
        payment: inout Payment,
        encryptionKey: String,
        keys: inout [(String, String)],
        expectedOnChainAddress: String,
        expectedOnChainTypes: Set<DestinationType>
    ) throws -> Bool {
        var onChainBound = expectedOnChainAddress.isEmpty
        var decryptedExpectedRail = false
        for index in payment.destinations.indices {
            let destination = payment.destinations[index]
            guard destination.isEncrypted else { continue }
            guard let type = destination.type, isSecretKeyAddressType(type) else { continue }
            // Not the type this scan names (for example bitcoin on an ERC-681 scan) — leave encrypted.
            if !expectedOnChainTypes.isEmpty && !expectedOnChainTypes.contains(type) { continue }
            if encryptionKey.isEmpty { continue }
            let decrypted: String
            do {
                decrypted = try aes.decrypt(encryptedValue: destination.value, secret: encryptionKey)
            } catch {
                continue
            }
            decryptedExpectedRail = true
            // A decrypted value that is not the scanned address stays encrypted.
            if !expectedOnChainAddress.isEmpty && !addressesMatch(decrypted, expectedOnChainAddress, caseSensitive: isSolanaType(type) || isTronType(type) || isTonType(type)) {
                continue
            }
            if !expectedOnChainAddress.isEmpty { onChainBound = true }
            payment.destinations[index].value = decrypted
            payment.destinations[index].isEncrypted = false
            putIfAbsent(id: destination.id, key: encryptionKey, into: &keys)
            tryDecryptMetadata(payment: &payment, index: index, keyUsed: encryptionKey)
        }
        // Tampered only when a destination of the scanned type decrypted and none matched the address.
        if !expectedOnChainAddress.isEmpty && !onChainBound && decryptedExpectedRail {
            throw LookupFailure.tampered
        }
        return onChainBound
    }

    @discardableResult
    private func decryptDerivedKeyDestinations(
        payment: inout Payment,
        plainValue: String,
        keys: inout [(String, String)]
    ) throws -> Bool {
        guard let derived = derivedKeyType(of: plainValue) else { return false }
        let key = normalizedHash(plainValue)
        var bound = false
        for index in payment.destinations.indices {
            let destination = payment.destinations[index]
            guard destination.isEncrypted, destination.type == derived else { continue }
            let plaintext: String
            do {
                plaintext = try aes.decrypt(encryptedValue: destination.value, secret: key)
            } catch {
                continue
            }
            if plaintext.lowercased() != plainValue.lowercased() {
                throw LookupFailure.tampered
            }
            payment.destinations[index].value = plaintext
            payment.destinations[index].isEncrypted = false
            putIfAbsent(id: destination.id, key: key, into: &keys)
            tryDecryptMetadata(payment: &payment, index: index, keyUsed: key)
            bound = true
        }
        return bound
    }

    private func tryDecryptMetadata(payment: inout Payment, index: Int, keyUsed: String) {
        guard let encryptedDek = payment.destinations[index].encryptedDek, payment.metadata != nil, !payment.isMetadataDecrypted else { return }
        do {
            let dek = try aes.decrypt(encryptedValue: encryptedDek, secret: keyUsed)
            payment.metadata = try aes.decrypt(encryptedValue: payment.metadata ?? "", secret: dek)
            payment.isMetadataDecrypted = true
            liftDescriptionFromMetadata(&payment)
        } catch {
            return
        }
    }

    private func putIfAbsent(id: String?, key: String, into keys: inout [(String, String)]) {
        guard let id, !id.isEmpty, !keys.contains(where: { $0.0 == id }) else { return }
        keys.append((id, key))
    }

    private func matchedDestinationsFrom(_ payments: [Payment]) -> [Destination] {
        payments.flatMap { $0.destinations.filter { !$0.isEncrypted } }
    }

    private func toVerifyResult(_ payments: [Payment], _ verifyURL: String) -> VerifyResult {
        if payments.isEmpty {
            return VerifyResult(status: .unknown, verifyURL: verifyURL)
        }
        return VerifyResult(
            status: .match,
            payments: payments,
            matchedDestinations: matchedDestinationsFrom(payments),
            verifyURL: verifyURL
        )
    }

    private func buildVerifyURL(options: BrantaApiOptions?, paymentLookup: String, keys: [(String, String)] = []) -> String {
        let baseURL = resolvedBaseURL(defaults: defaultOptions, override: options).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "\(baseURL)/v2/verify/\(pathEscape(paymentLookup))" + urlFragment(for: keys)
    }
}

private func foldDescriptionIntoMetadata(_ payment: inout Payment) {
    guard let description = payment.description, !description.isEmpty else { return }
    var map: [String: Any] = [:]
    if let metadata = payment.metadata, !metadata.isEmpty,
       let data = metadata.data(using: .utf8),
       let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        map = parsed
    }
    if map["description"] == nil {
        map["description"] = description
    }
    guard JSONSerialization.isValidJSONObject(map),
          let data = try? JSONSerialization.data(withJSONObject: map),
          let encoded = String(data: data, encoding: .utf8) else {
        return
    }
    payment.metadata = encoded
    payment.description = nil
}

private func liftDescriptionFromMetadata(_ payment: inout Payment) {
    guard let metadata = payment.metadata, !metadata.isEmpty,
          let data = metadata.data(using: .utf8),
          let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let description = parsed["description"] as? String else {
        return
    }
    payment.description = description
}
