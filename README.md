# Branta Swift SDK

Swift SDK for [Branta](https://developer.branta.pro). For native iOS and macOS apps.

Status handling and parent platforms are in the [developer docs](https://developer.branta.pro).

## Install

Swift Package Manager, in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BrantaOps/branta-swift.git", from: "4.6.0"),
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

### HMAC signing

Create a Secret in Guardrail and set it as `hmacSecret`. The service signs each `addPayment`. Keep it server-side. See [HMAC signing](https://developer.branta.pro/setup/receive/hmac-signing).

```swift
let service = BrantaService(options: BrantaApiOptions(
    environment: .production,
    apiKey: "<api-key>",
    hmacSecret: "<secret>"
))
```
