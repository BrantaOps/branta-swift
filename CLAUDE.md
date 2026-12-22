# Branta Swift SDK

Swift package `Branta`. Consumers (wallets, platforms, parent platforms) call `BrantaService` to look up or post payments to Branta. `README.md` is the install, constructor, and samples guide.

## Behavior contract

What `verify` returns and how native ETH, ERC-681, Solana Pay, `tron:`, and `ton://transfer` URIs and Spark invoices are parsed: [Status rules](https://developer.branta.pro/setup/send/status-rules). Which rails encrypt with what key: [Encryption](https://developer.branta.pro/setup/receive/encryption). Send handling is on [Send](https://developer.branta.pro/setup/send), and the type list on [Destination types](https://developer.branta.pro/destination-types). Do not restate them here. Change the docs first, then the SDK.

Invariants that break silently. Check them before you change `verify` or `addPayment`:

- A raw on-chain address (including `tb1` / `bcrt1` / bare `0x`) is `unknown` and does not GET.
- A swapped address is `tampered`. `unknown`, `tampered`, and `incomplete` are returned, never thrown.
- The token is `matchedDestinations[].type`, never the URI scheme.
- A logo-domain mismatch throws. Every other lookup failure is a status.
- `addPayment` encrypts a copy and leaves the caller's `Payment` unchanged.
- The payment POST sends `X-Branta-SDK: <language>/<version>`. A GET never does. [SDK header](https://developer.branta.pro/tech/api/receive#sdk-header)
- `Tests/Fixtures/native-eth-uris.json` is the native ETH URI vector list shared by every Branta SDK. Change a vector in all of them together.
- `Tests/Fixtures/spark-invoices.json` is the Spark invoice list shared by every Branta SDK: parse vectors (what is and is not an invoice) and the derived-key vector (secret and ciphertext). Change a vector in all of them together.
- `Tests/Fixtures/brand-lookups.json` is the shared-key brand lookup list shared by every Branta SDK: the raw GET body and what `verify` must expose. Change a case in all of them together.
- Keep parity with every 5.x Branta SDK. A public method added or changed here is mirrored in each of them.

## Swift specifics

- A logo-domain mismatch throws `BrantaPaymentError` (not `Exception`).
- Acronym casing follows Swift: `verifyURL`, `isAPIKeyValid`.
- `DestinationType` is only what `addPayment` accepts. There is no `usdc_ton`. It waits on a named TON USDC jetton master.
- `hmacSecret` signs `POST /v2/payments` for platforms with Require HMAC on. It is not deprecated. For parent platforms, a shared `apiKey` plus `setBrand` replaces the deprecated per-client HMAC flow.
- `setBrand` is the method and the wire field is `brand` (`name`, `logo_url`, `logo_light_url`). `setChildPlatform`, `Payment.childPlatform`, and `effectiveBrand` were removed in 5.0. Only `brand` is read and sent. Parsing ignores `child_platform`.
- Hosts: production `https://api.branta.pro`, staging `https://api.staging.branta.pro`, localhost `http://localhost:3000`. Unset environment means staging.
- A prefixed key (`branta_live_` Production, `branta_staging_` Staging, `branta_dev_` Localhost) that does not match the environment makes `addPayment` throw `BrantaPaymentError` with `reason == .apiKeyWrongEnvironment`, and `isAPIKeyValid` return `false`, before any request. Unprefixed keys are not checked. The message never contains the key. `verify` uses no key.
- `BrantaService(options:timeout:)` throws for a timeout that is not positive and finite. Default 30 seconds. A lookup that times out is `incomplete`. A post that times out throws.

## Commands

```bash
swift test
BRANTA_RUN_INTEGRATION=1 swift test --filter IntegrationTests
BRANTA_RUN_INTEGRATION=1 BRANTA_API_KEY=… swift test --filter MultiRailRoundTripTests
```

Live write/lookup tests run only when `BRANTA_RUN_INTEGRATION=1` (and `BRANTA_API_KEY` for POST).

Release: bump `SDKInfo.version` in `Sources/Branta/SDKInfo.swift`, add a `CHANGELOG.md` entry with the same version (a test checks they match), then tag the release commit `vX.Y.Z` (with the `v` prefix) and push the tag. Swift Package Manager resolves versions from the tag, so there is nothing to publish. Do not tag until asked.

## Layout

Public API is whatever the `Branta` module exposes: `BrantaService`, `PaymentBuilder`, `BrantaApiOptions`, `BrantaEnvironment`, `DestinationType`, `VerifyStatus`, `VerifyResult`, `AddPaymentResult`, payment models, and `BrantaPaymentError`.

Do **not** make public: `BrantaClient`, `QRParser`, AES helpers, the rail tables (`evmTokenRails`, `evmTokenType`, `solanaTokenRails`, `solanaTokenType`, `tronTokenRails`, `tronTokenType`, `tonTokenRails`, `tonTokenType`), `isSolanaType`, `isTronType`, `isTonType`, or `isSecretKeyAddressType`. Prefer package-internal (`internal`) for those. `PublicAPITests` uses `import Branta` (not `@testable`) to lock the consumer surface.
