# Branta Swift SDK

Swift SDK for [Branta](https://developer.branta.pro). For native iOS and macOS apps.

Status handling and parent platforms are in the [developer docs](https://developer.branta.pro).

## Install

Swift Package Manager, in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BrantaOps/branta-swift.git", from: "5.0.0"),
],
targets: [
    .target(name: "YourApp", dependencies: ["Branta"]),
]
```

Or in Xcode: File → Add Package Dependencies → `https://github.com/BrantaOps/branta-swift.git`.

## Send

```swift
import Branta

let service = BrantaService(options: BrantaApiOptions(
    environment: .production
))

let result = try await service.verify(input) // scanned QR or pasted text

switch result.status {
case .match:
    // verified: result.payments, result.matchedDestinations, result.verifyURL
case .unknown:
    break
case .tampered:
    break
case .incomplete:
    break
}
```

A logo domain mismatch throws. It is not a status.

What to show for each status: [Send](https://developer.branta.pro/setup/send). What produces each status: [Status rules](https://developer.branta.pro/setup/send/status-rules).

## Receive

```swift
let service = BrantaService(options: BrantaApiOptions(
    environment: .production,
    apiKey: "<api-key>"
))

let payment = PaymentBuilder()
    .setDescription("Invoice #12345")
    .addDestination("bc1q…", type: .bitcoinAddress)
    .setTTL(600)
    .setBrand(name: "Acme", logoURL: "https://example.com/logo.png") // optional: payee tag for shared-key platforms
    .build()

let added = try await service.addPayment(payment)
// Store added.secret with the invoice. Put branta_id and branta_secret on the QR.
// Link the sender to added.verifyURL.
```

`addPayment` accepts the types on [Destination types](https://developer.branta.pro/destination-types).

### API key and environment

A key starts with the environment that issued it: `branta_live_` (Production), `branta_staging_` (Staging), `branta_dev_` (Localhost). If it does not match `environment`, `addPayment` throws before sending anything, and `isAPIKeyValid` returns `false`.

```swift
do {
    _ = try await service.addPayment(payment)
} catch let error as BrantaPaymentError where error.reason == .apiKeyWrongEnvironment {
    // "This API key was issued for Production but the SDK is set to Staging. ..."
}
```

A key with no prefix is not checked. An unset `environment` is staging.

### Timeout

Each HTTP call times out after 30 seconds. Set another limit, in seconds, with the throwing initializer:

```swift
let service = try BrantaService(options: BrantaApiOptions(environment: .production), timeout: 10)
```

A lookup that times out is `incomplete`. A post that times out throws.

### Upgrading from 4.x

- Use a key that matches the environment.
- Replace `setChildPlatform` with `setBrand`, and `payment.childPlatform` with `payment.brand`.
- Hosts are now `api.branta.pro` and `api.staging.branta.pro`. Set `environment` and do not hard-code a host.

### HMAC signing

Create a Secret in Guardrail and set it as `hmacSecret`. The service signs each `addPayment`. Keep it server-side. See [HMAC signing](https://developer.branta.pro/setup/receive/hmac-signing).

```swift
let service = BrantaService(options: BrantaApiOptions(
    environment: .production,
    apiKey: "<api-key>",
    hmacSecret: "<secret>"
))
```
