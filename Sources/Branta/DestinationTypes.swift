import Foundation

/// A destination `addPayment` can encrypt.
public enum DestinationType: String, Sendable, Equatable, Codable {
    case bitcoinAddress = "bitcoin_address"
    case bolt11 = "bolt11"
    case arkAddress = "ark_address"
    case silentPayment = "silent_payment"
    case sparkInvoice = "spark_invoice"
    case usdtPolygon = "usdt_polygon"
    case usdcPolygon = "usdc_polygon"
    case usdtEthereum = "usdt_ethereum"
    case usdcEthereum = "usdc_ethereum"
    case usdtBsc = "usdt_bsc"
    case usdcBsc = "usdc_bsc"
    case usdtTron = "usdt_tron"
    case usdtTon = "usdt_ton"
    case usdtSolana = "usdt_solana"
    case usdcSolana = "usdc_solana"
    case usdtBase = "usdt_base"
    case usdcBase = "usdc_base"
    case usdtArbitrum = "usdt_arbitrum"
    case usdcArbitrum = "usdc_arbitrum"
    case ethEthereum = "eth_ethereum"
}

/// An ERC-681 `ethereum:<contract>@<chainId>/transfer` rail.
struct EVMTokenRail {
    let chainID: Int
    /// Lowercase, so lookup is case-insensitive.
    let contract: String
    let type: DestinationType
}

/// Chain id plus token contract select one destination type.
let evmTokenRails: [EVMTokenRail] = [
    EVMTokenRail(chainID: 1, contract: "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", type: .usdcEthereum),
    EVMTokenRail(chainID: 1, contract: "0xdac17f958d2ee523a2206206994597c13d831ec7", type: .usdtEthereum),
    EVMTokenRail(chainID: 137, contract: "0x3c499c542cef5e3811e1192ce70d8cc03d5c3359", type: .usdcPolygon),
    EVMTokenRail(chainID: 137, contract: "0xc2132d05d31c914a87c6611c10748aeb04b58e8f", type: .usdtPolygon),
    EVMTokenRail(chainID: 8453, contract: "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913", type: .usdcBase),
    EVMTokenRail(chainID: 8453, contract: "0xfde4c96c8593536e31f229ea8f37b2ada2699bb2", type: .usdtBase),
    EVMTokenRail(chainID: 42161, contract: "0xaf88d065e77c8cc2239327c5edb3a432268e5831", type: .usdcArbitrum),
    EVMTokenRail(chainID: 42161, contract: "0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9", type: .usdtArbitrum),
    EVMTokenRail(chainID: 56, contract: "0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d", type: .usdcBsc),
    EVMTokenRail(chainID: 56, contract: "0x55d398326f99059ff775485246999027b3197955", type: .usdtBsc),
]

func evmTokenType(chainID: Int, contract: String) -> DestinationType? {
    let needle = contract.lowercased()
    return evmTokenRails.first { $0.chainID == chainID && $0.contract == needle }?.type
}

/// A Solana Pay `solana:<recipient>?spl-token=<mint>` rail.
struct SolanaTokenRail {
    /// Base58, so lookup is case-sensitive.
    let mint: String
    let type: DestinationType
}

/// The `spl-token` mint selects one destination type.
let solanaTokenRails: [SolanaTokenRail] = [
    SolanaTokenRail(mint: "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v", type: .usdcSolana),
    SolanaTokenRail(mint: "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB", type: .usdtSolana),
]

func solanaTokenType(mint: String) -> DestinationType? {
    solanaTokenRails.first { $0.mint == mint }?.type
}

/// Solana addresses are case-sensitive base58.
func isSolanaType(_ type: DestinationType) -> Bool {
    solanaTokenRails.contains { $0.type == type }
}

/// A `tron:<recipient>?token=<contract>` rail.
struct TronTokenRail {
    /// Base58, so lookup is case-sensitive.
    let contract: String
    let type: DestinationType
}

/// The `token` contract selects one destination type.
let tronTokenRails: [TronTokenRail] = [
    TronTokenRail(contract: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", type: .usdtTron),
]

func tronTokenType(contract: String) -> DestinationType? {
    tronTokenRails.first { $0.contract == contract }?.type
}

/// Tron addresses are case-sensitive base58.
func isTronType(_ type: DestinationType) -> Bool {
    tronTokenRails.contains { $0.type == type }
}

/// A `ton://transfer/<recipient>?jetton=<master>` rail.
struct TonTokenRail {
    /// Base64url, so lookup is case-sensitive.
    let master: String
    let type: DestinationType
}

/// The `jetton` master selects one destination type. There is no `usdc_ton`.
let tonTokenRails: [TonTokenRail] = [
    TonTokenRail(master: "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs", type: .usdtTon),
]

func tonTokenType(master: String) -> DestinationType? {
    tonTokenRails.first { $0.master == master }?.type
}

/// TON addresses are case-sensitive base64url.
func isTonType(_ type: DestinationType) -> Bool {
    tonTokenRails.contains { $0.type == type }
}

/// Address rails `addPayment` encrypts with one UUID secret.
/// Native ETH on mainnet has no token contract, so the chain id alone selects `ethEthereum`.
private let uuidSecretDestinationTypes: Set<DestinationType> = Set(
    [.bitcoinAddress, .ethEthereum] + evmTokenRails.map(\.type) + solanaTokenRails.map(\.type)
        + tronTokenRails.map(\.type) + tonTokenRails.map(\.type)
)

/// Address rails encrypted with a random `branta_secret` (not a derived key).
func isSecretKeyAddressType(_ type: DestinationType) -> Bool {
    uuidSecretDestinationTypes.contains(type)
}

public enum VerifyStatus: String, Sendable, Equatable {
    case match
    case unknown
    case tampered
    case incomplete
}

func isBolt11(_ value: String) -> Bool {
    let lower = value.lowercased()
    return lower.hasPrefix("lnbc") || lower.hasPrefix("lntb") || lower.hasPrefix("lnbcrt")
}

func isArk(_ value: String) -> Bool {
    let lower = value.lowercased()
    return lower.hasPrefix("ark1") || lower.hasPrefix("tark1")
}

func isSilentPayment(_ value: String) -> Bool {
    let lower = value.lowercased()
    return lower.hasPrefix("sp1") || lower.hasPrefix("tsp1")
}

/// A Spark invoice is more than 100 characters. A Spark address is 68 to 70 and has no signature.
private let sparkInvoiceMinLength = 101

/// Characters after the `1` separator: the Bech32 set, in any letter case.
private func isBech32Character(_ byte: UInt8) -> Bool {
    let lower = byte | 0x20
    guard byte < 0x80 else { return false }
    return "qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8.contains(lower) && (byte < 0x30 || byte > 0x39 || lower == byte)
}

/// A signed Spark invoice (sats or a Spark token): one of `spark1`, `sparkrt1`, `sparkt1`, `sparks1`, or `sparkl1`,
/// then only Bech32 characters, in any letter case, and more than 100 characters in all. A Spark address, which is only an
/// identity key, is not one. The checksum and signature are the wallet's job, so they are not checked here.
func isSparkInvoice(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard bytes.count >= sparkInvoiceMinLength else { return false }
    let lower = bytes.prefix(8).map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }
    let prefixes = ["spark1", "sparkrt1", "sparkt1", "sparks1", "sparkl1"]
    guard let prefix = prefixes.first(where: { lower.starts(with: Array($0.utf8)) }) else { return false }
    return bytes.dropFirst(prefix.utf8.count).allSatisfy(isBech32Character)
}

/// bolt11, Ark, silent payments, and Spark invoices encrypt with a key derived from the value.
func derivedKeyType(of value: String) -> DestinationType? {
    if isBolt11(value) { return .bolt11 }
    if isArk(value) { return .arkAddress }
    if isSilentPayment(value) { return .silentPayment }
    if isSparkInvoice(value) { return .sparkInvoice }
    return nil
}

func addressesMatch(_ a: String, _ b: String, caseSensitive: Bool = false) -> Bool {
    // Solana, Tron, and TON addresses are case-sensitive, so compare them exactly. Skip the bech32 and 0x folds:
    // a base58 address can begin with "bc1".
    if caseSensitive { return a == b }
    func isBech32(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.hasPrefix("bc1") || lower.hasPrefix("tb1") || lower.hasPrefix("bcrt1")
    }
    if isBech32(a) && isBech32(b) {
        return a.lowercased() == b.lowercased()
    }
    if a.lowercased().hasPrefix("0x") && b.lowercased().hasPrefix("0x") {
        return a.lowercased() == b.lowercased()
    }
    return a == b
}
