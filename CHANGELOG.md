# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [5.0.1] - 2026-12-25

### Fixed
- `verifyURL` no longer carries a readable destination. Opening the link sends its path to Branta. A bolt11, Ark, silent payment, or Spark invoice now links its encrypted value instead of the readable one, including on `incomplete`. An `ethereum:`, `solana:`, `tron:`, or `ton:` URI that the SDK cannot bind used to put the whole URI in the link, including any `branta_secret` in it. A result with nothing safe to link, such as a raw on-chain address, now has an empty `verifyURL`, so show no link for it.

## [5.0.0] - 2026-12-22

### Changed
- **Breaking:** `BrantaEnvironment` hosts. Production is `https://api.branta.pro` and staging is `https://api.staging.branta.pro`. They were `https://guardrail.branta.pro` and `https://staging.guardrail.branta.pro`. Localhost is unchanged. An unset environment is still staging.
- **Breaking:** an API key issued for one environment is rejected in another, before any request. A key is `branta_live_…` (Production), `branta_staging_…` (Staging), or `branta_dev_…` (Localhost). If the prefix does not match the environment, `addPayment` throws a `BrantaPaymentError` whose `reason` is `.apiKeyWrongEnvironment` (`api_key_wrong_environment`), and `isAPIKeyValid` returns `false`. The message never contains the key. A key with no prefix, issued before prefixes existed, is not checked. `verify` sends no key and is unchanged.

### Added
- `BrantaPaymentError.reason`, a `BrantaPaymentErrorReason?`. It is `nil` except for `.apiKeyWrongEnvironment`. `BrantaPaymentError(message:)` still compiles.
- `BrantaService(options:timeout:)`, which throws, sets the wall-clock limit for each HTTP call in seconds. It must be positive and finite. The default is 30. A lookup that times out is `incomplete`. A post that times out throws.

### Removed
- `Payment.childPlatform`, `PaymentBuilder.setChildPlatform`, and the deprecated `Payment` initializer that took `childPlatform:`. Use `brand` and `setBrand`. The SDK ignores `child_platform` in a response.

### Upgrading from 4.x
- Use a key that matches the environment, or change the environment. Check for `.apiKeyWrongEnvironment` to tell this apart from other failures.
- Replace `setChildPlatform(name:logoURL:logoLightURL:)` with `setBrand(name:logoURL:logoLightURL:)`, and `payment.childPlatform` with `payment.brand`.
- Stop pinning the old `guardrail.branta.pro` hosts. Set `environment` and the SDK picks the host.
- Raise the dependency to `from: "5.0.0"`.

## [4.8.0] - 2026-12-07

### Added
- `DestinationType.sparkInvoice` (`spark_invoice`) for Spark invoices, for sats or a Spark token such as USDB. It is a derived-key type like bolt11: `addPayment` encrypts it with the SHA-256 of the lowercased invoice, and `verify` looks it up from the invoice alone. The invoice is not decoded, so the asset and amount are not read.
- `verify` accepts a bare Spark invoice: one of `spark1`, `sparkrt1`, `sparkt1`, `sparks1`, or `sparkl1`, then only Bech32 characters, in any letter case, and more than 100 characters.
  - `unknown`, with no lookup: a Spark address (68 to 70 characters, an identity key with no signature), a `spark:` URI, or any string that is not a bare invoice.
  - `addPayment` throws for a `spark_invoice` destination that is not an invoice.

## [4.7.0] - 2026-12-05

### Added
- `DestinationType.ethEthereum` (`eth_ethereum`) for native ETH on Ethereum mainnet. `addPayment` encrypts it with a random secret like every other secret-key type.
- `verify` accepts native ETH transfer URIs: `ethereum:<0x address>@1?value=<wei>&branta_id=<id>&branta_secret=<secret>`.
  - The URI selects only `eth_ethereum`. The recipient is the path, matched with case ignored, like a token recipient. `value`, `gas`, `gasLimit`, and `gasPrice` are not bound.
  - `unknown`, with no lookup: no chain id, any chain id other than exactly `@1` (including `@01`), a function or any other path segment (`/transfer`, `;key=value`), an ENS name or `pay-` form, a recipient that is not a lowercase `0x` plus 40 hex characters (`0X…` and percent-encoded forms are `unknown`), or an `address` query key in any letter case. A bare `0x…` address is still `unknown`.
- `verify` accepts `ton://transfer` jetton transfer URIs for USDT on TON (`usdt_ton`): `ton://transfer/<recipient>?jetton=<master>&branta_id=<id>&branta_secret=<secret>`.
  - The `jetton` master selects the type. The recipient is the bound value, matched as the exact string. Both are case-sensitive, so another form of the same wallet (`UQ…` for `EQ…`) is `tampered`. `amount`, `text`, `bin`, and `exp` are not bound.
  - `unknown`, with no lookup: no `jetton` (native Toncoin), an unlisted master, a host other than lowercase `transfer`, userinfo or a port before the path (`ton://x@transfer/…`, `ton://transfer:80/…`), a `..` or `.` segment, or a recipient that is not a 48-character base64url address.

## [4.6.0] - 2026-12-02

### Added
- `verify` accepts `tron:` transfer URIs for USDT on Tron (`usdt_tron`): `tron:<recipient>?token=<contract>&branta_id=<id>&branta_secret=<secret>`.
  - The `token` contract selects the type. The recipient is the bound value. Both are case-sensitive. `amount` is not bound.
  - `unknown`, with no lookup: no `token` (native TRX), an unlisted contract, or a recipient that is not a 34-character Tron address.

## [4.5.0] - 2026-12-01

### Added
- `verify` accepts Solana Pay transfer URIs for USDT and USDC on Solana (`usdt_solana`, `usdc_solana`): `solana:<recipient>?spl-token=<mint>&amount=<decimal>&branta_id=<id>&branta_secret=<secret>`.
  - The `spl-token` mint selects the type. The recipient is the bound value. Both are case-sensitive. `amount` is not bound.
  - `unknown`, with no lookup: no `spl-token` (native SOL), an unlisted mint, or a transaction-request URL.
- `PaymentBuilder.setBrand(name:logoURL:logoLightURL:)` and `Payment.brand`. A brand is the payee a shared-key platform tags a payment with: a name plus optional logo source URLs.

### Deprecated
- `PaymentBuilder.setChildPlatform` and `Payment.childPlatform` (and the `Payment` initializer that takes `childPlatform`) are deprecated aliases for `setBrand` and `brand`. They still work. `setChildPlatform` delegates to `setBrand`, and a payment with only `childPlatform` set is sent as `brand`.

### Changed
- `POST /v2/payments` now sends `brand` (`name`, `logo_url`, `logo_light_url`) and never `child_platform`. Responses with either `brand` or `child_platform` are read into `brand` (`brand` wins), and the deprecated `childPlatform` reads the same value.
- `POST /v2/payments` now sends an `X-Branta-SDK` header (language and SDK version). GETs are unchanged.
- `hmacSecret` on `BrantaApiOptions` is no longer `@available(*, deprecated)`. It is a plain property again, and the two initializers are merged into one with `hmacSecret` defaulting to `nil`. Platforms with Require HMAC on need it to sign `addPayment`. Only the per-client parent-platform flow is deprecated; a shared `apiKey` with `setBrand` replaces it.

### Documentation
- README documents HMAC signing and links the developer docs.

## [4.4.0] - 2026-11-17

### Added
- Destination types `usdtBase`, `usdcBase`, `usdtArbitrum`, and `usdcArbitrum`. `addPayment` encrypts them with the same UUID secret as the other stablecoin address rails.

### Changed
- `verify` takes EVM USDT and USDC as ERC-681 `ethereum:<token-contract>@<chain-id>/transfer?address=<deposit>&uint256=<amount>`, plus `branta_id` and `branta_secret`. The chain id and token contract select one destination type. `uint256` is not part of the match.

### Fixed
- A `#fragment` after the query is no longer read into the last query parameter. `bitcoin:…?branta_id=…&branta_secret=…#frag` used to read the secret as `…#frag`, fail to decrypt, and return `unknown`. It now verifies.
- A `?` after a `#` is no longer read as a query, for `bitcoin:` and ERC-681 URIs alike.

### Removed
- **Breaking:** `verify` no longer accepts `pol:`, `eth:`, `bsc:`, `tron:`, `ton:`, or `sol:`. These return `unknown` without a lookup. Switch EVM stablecoin QR codes to the ERC-681 form above.

### Notes
- `addPayment` still encrypts `usdtTron`, `usdtTon`, `usdtSolana`, and `usdcSolana`. They have no verify URI.

## [4.3.0] - 2026-11-12

### Added
- Multi-rail stablecoin destination types `usdtEthereum`, `usdcEthereum`, `usdtBsc`, `usdcBsc`, `usdtTron`, `usdtTon`, `usdtSolana`, `usdcSolana`. `addPayment` encrypts them with a random secret. `verify` parses `eth:`, `bsc:`, `tron:`, `ton:`, and `sol:` URIs with `branta_id` / `branta_secret`, match-if-any within the scheme's family. A bare address is `unknown`. Token is on `matchedDestinations[].type`, not the URI scheme.

### Changed
- **Breaking for 4.2.0 callers:** family lists / `secretKeyURIFamilies` / `isSecretKeyAddressType` are package-internal.
- Malformed GET JSON / bad payment rows map to `incomplete` (not a thrown decode error). Non-array 200 bodies decode as an empty list.
- HTTP uses a 30s request/resource timeout so hung networks become `incomplete` on verify.
- Split `Support.swift` into `DestinationTypes`, `Options`, `Encoding`, and `WireCoding`.
- `hmacSecret` on `BrantaApiOptions` is deprecated; prefer a shared `apiKey` with `setChildPlatform`.

### Removed
- **Breaking for 4.2.0 callers:** `isPolygonEvmDestinationType` (superseded by `secretKeyURIFamilies` / `isSecretKeyAddressType`).

### Notes
- `usdc_ton` is deferred until a platform names a concrete TON USDC jetton.

## [4.2.0] - 2026-11-10

### Added
- `DestinationType.usdtPolygon` for Polygon USDT. `addPayment` encrypts the recipient with a random secret (same pattern as bitcoin). `verify` parses `pol:` URIs with `branta_id` / `branta_secret`; other query params (`value`, `currency`, `user`) are ignored for binding. A bare `0x` address is `unknown`. EVM address compare is case-insensitive.
- `DestinationType.usdcPolygon` for Polygon USDC. Same secret-key encrypt / `pol:` verify path as `usdt_polygon`. Token is the destination type on the payment; `pol:` remains the Polygon EVM scheme for both.
- `polygonEvmDestinationTypes`, `isPolygonEvmDestinationType`, and `isSecretKeyAddressType`.
- `VerifyResult.matchedDestinations` on `match` — decrypted rails that bound the scan (token for `pol:` is on `type`).

### Changed
- `verify` of a `pol:` URI binds any Polygon EVM family member whose decrypted address matches (match-if-any).
- `pol:` parsing no longer stamps a token `DestinationType` on the QR address. The scheme maps to the Polygon EVM family for verify; the token still comes from the matched payment destination.
- `verify` swap-checks only the secret-key rail family that matches the QR scheme, so a payment with both bitcoin and `usdt_polygon` no longer returns `tampered` for a valid single-rail QR.

## [4.0.0] - 2026-11-02

### Removed
- **BREAKING:** `PrivacyMode`. Every destination is encrypted. On-chain lookups need `branta_id` and `branta_secret`. bolt11, Ark, and silent payments still resolve from the value.
- **BREAKING:** `PaymentBuilder.setZK()` and `Destination.isZk`. `addPayment` assigns `Destination.id`. Guardrail still receives `zk: true` and `zk_id`.
- **BREAKING:** `getPayments` and `getPaymentsByQRCode`. Call `verify` for a QR scan or a paste.
- **BREAKING:** `verify` returns `VerifyResult` with `status` of `match`, `unknown`, `tampered`, or `incomplete`. A swapped address is `tampered`. `payments` is present only on `match`. `PaymentsResult` is gone.
- **BREAKING:** `DestinationType` values for bolt12, LNURL, a Lightning address, and tether. `DestinationType` is what `addPayment` accepts: `bitcoin_address`, `bolt11`, `ark_address`, `silent_payment`.
- **BREAKING:** `BrantaClientOptions` is `BrantaApiOptions`. `baseURL` is `environment`. `BrantaServerBaseURL` is `BrantaEnvironment`. `defaultAPIKey` is `apiKey`.
- **BREAKING:** `Payment.btcPayServerPluginVersion` and `Payment.defaultValue()`.
- **BREAKING:** `Destination.zkID` is `Destination.id`. Guardrail still receives `zk_id`.

### Added
- `verify` status `incomplete` when the lookup does not finish (5xx, 429, or no network). A 404 is `unknown`.

### Fixed
- An unset `TTL` is left off the POST. Guardrail then applies its 7-day default. A posted `0` is stored for 30 seconds.
- `verify` of a bolt11, Ark, or silent payment is `unknown` unless a destination of that type decrypts. A different plaintext is `tampered`. Case differences still match.
- `verify` of `branta_id` / `branta_secret` with no payable destination is `unknown` and does not look the record up.
- A raw on-chain address, including `tb1` and `bcrt1`, is `unknown` and is not fetched.
- `addPayment` encrypts a copy of the caller `Payment`. A failed post leaves that object plaintext, so a retry encrypts the original destination again.
- `verifyURL` fragment names and values are percent-encoded, so a crafted id or secret cannot add parameters.
- A tab, line feed, or carriage return in a QR is stripped before the destination is typed, and a repeated query key keeps the first value.

### Changed
- `Payment` and `Destination` are structs. `addPayment` receives a copy, so a failed post leaves the caller value plaintext.
- `setDescription` writes `metadata.description`. The SDK does not POST or GET Guardrail plaintext `description`. After metadata decrypt, `Payment.description` is lifted from `metadata.description`.

## [3.2.4] - 2026-10-29

### Security

- `getPaymentsByQRCode` now requires every payable instruction in a QR code to match a decrypted destination. A swapped address with a rewritten `branta_secret`, an added `lightning` / `ark` / `silent_payment` / `sp` leg, or a conflicting `bc=` / `tb=` no longer comes back as verified; the result has no payments. On-chain addresses from the path, `bc=`, and `tb=` must all agree, otherwise the call throws `tampered`.
- `bolt12`, `lno=`, `pay=`, and LNURL instructions cannot be bound to a decrypted destination, so the QR returns no payments (no lookup is made). `verifyUrl` is still returned.
- `tb1` and `bcrt1` addresses are compared case-insensitively, like `bc1`.

## [3.2.3] - 2026-10-28

### Added

- Recognize signet and regtest Ark addresses (`tark1`) as `ark_address`, alongside mainnet `ark1`. Strict-mode hash-ZK lookup and registration treat them the same way as `ark1`.

## [3.2.2] - 2026-10-01

### Added

- Initial release of the Branta Swift SDK for iOS 15+ and macOS 12+.
- Feature-parity port of `branta-kotlin` 3.2.2 (and `branta-go`, `branta-js`, `branta-dotnet`, `branta-python`, `branta-rust`, `branta-dart`).
- `BrantaService` with `getPaymentsByQRCode`, `getPayments`, `addPayment`, and `isAPIKeyValid`.
- `PaymentBuilder` with ZK support, metadata encryption, and child platform tagging.
- `QRParser` for `bitcoin:` / `lightning:` URIs and plain-text values, including BIP-21 query decoding.
- AES-256-GCM encryption. Wire format matches the other SDKs: SHA-256 key, 12-byte nonce, base64(nonce || ciphertext || tag). Deterministic nonces use HMAC-SHA256.
- Zero-knowledge destinations for Bitcoin addresses, BOLT-11, Ark, and silent payments.
- Metadata DEK-envelope encryption.
- `PrivacyMode.strict` (default) and `PrivacyMode.loose`.
- HMAC-SHA256 request signing for parent-platform flows.
- Same-origin checks for platform, parent, and child logo URLs.
- `getPaymentsByQRCode` rejects a QR whose visible Bitcoin address does not match the address decrypted from `branta_id` / `branta_secret`.
- Swift Package Manager.
