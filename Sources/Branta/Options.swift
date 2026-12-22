import Foundation

public enum BrantaEnvironment: String, Sendable, Equatable {
    case staging = "https://api.staging.branta.pro"
    case production = "https://api.branta.pro"
    case localhost = "http://localhost:3000"

    public var url: String { rawValue }

    /// `Production`, `Staging`, `Localhost`: the names every Branta SDK uses in messages.
    var label: String {
        switch self {
        case .staging: return "Staging"
        case .production: return "Production"
        case .localhost: return "Localhost"
        }
    }
}

/// Service configuration, overridable per call.
/// A nil `environment` means unset and uses staging. An empty per-call `apiKey` or `hmacSecret` does not override.
public struct BrantaApiOptions: Sendable, Equatable {
    public var environment: BrantaEnvironment?
    public var apiKey: String?
    /// Secret from the Secrets tab in Guardrail. Signs `POST /v2/payments` with `X-HMAC-Signature` and
    /// `X-HMAC-Timestamp`. Needed when your platform has Require HMAC on. Server-side only.
    /// See https://developer.branta.pro/setup/receive/hmac-signing
    public var hmacSecret: String?

    public init(
        environment: BrantaEnvironment? = nil,
        apiKey: String? = nil,
        hmacSecret: String? = nil
    ) {
        self.environment = environment
        self.apiKey = apiKey
        self.hmacSecret = hmacSecret
    }
}

/// Why a `BrantaPaymentError` was thrown, for the cases a caller can act on.
public enum BrantaPaymentErrorReason: String, Sendable, Equatable {
    /// The API key was issued for a different environment than the one the SDK is set to. Nothing was sent.
    case apiKeyWrongEnvironment = "api_key_wrong_environment"
}

public struct BrantaPaymentError: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String
    /// Set for the cases in `BrantaPaymentErrorReason`, otherwise nil.
    public let reason: BrantaPaymentErrorReason?

    public init(message: String, reason: BrantaPaymentErrorReason? = nil) {
        self.message = message
        self.reason = reason
    }

    public var description: String { message }
    public var errorDescription: String? { message }
}

enum LookupFailure: Error, Equatable {
    case tampered
    case incomplete
}

/// The environment a call goes to. Unset means staging.
func resolvedEnvironment(defaults: BrantaApiOptions?, override: BrantaApiOptions?) -> BrantaEnvironment {
    override?.environment ?? defaults?.environment ?? .staging
}

func resolvedBaseURL(defaults: BrantaApiOptions?, override: BrantaApiOptions?) -> String {
    resolvedEnvironment(defaults: defaults, override: override).url
}

// Keys are issued as <prefix><64 hex>. The prefix names the environment that issued the key. Keys issued before
// prefixes existed have none, and are not checked.
private let apiKeyPrefixes: [(prefix: String, environment: BrantaEnvironment)] = [
    ("branta_live_", .production),
    ("branta_staging_", .staging),
    ("branta_dev_", .localhost),
]

/// The environment a key was issued for, or nil for a key with no recognized prefix.
func apiKeyEnvironment(_ apiKey: String) -> BrantaEnvironment? {
    apiKeyPrefixes.first { apiKey.hasPrefix($0.prefix) }?.environment
}

/// Why `apiKey` cannot be used in the environment a call goes to, or nil if it can.
func wrongEnvironmentMessage(apiKey: String, defaults: BrantaApiOptions?, override: BrantaApiOptions?) -> String? {
    guard let keyEnvironment = apiKeyEnvironment(apiKey) else { return nil }
    let environment = resolvedEnvironment(defaults: defaults, override: override)
    if keyEnvironment == environment { return nil }
    return "This API key was issued for \(keyEnvironment.label) but the SDK is set to \(environment.label). "
        + "Use a \(environment.label) key, or change the environment."
}

func resolvedAPIKey(defaults: BrantaApiOptions?, override: BrantaApiOptions?) -> String? {
    if let key = override?.apiKey, !key.isEmpty { return key }
    if let key = defaults?.apiKey, !key.isEmpty { return key }
    return nil
}

func resolvedHMACSecret(defaults: BrantaApiOptions?, override: BrantaApiOptions?) -> String? {
    if let secret = override?.hmacSecret, !secret.isEmpty { return secret }
    if let secret = defaults?.hmacSecret, !secret.isEmpty { return secret }
    return nil
}
