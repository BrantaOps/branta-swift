import XCTest
@testable import Branta

final class QRParserTests: XCTestCase {
    private let bitcoinAddress = "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa"

    func testPlainBitcoin() {
        let parser = QRParser("1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(parser.destination, "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(parser.destinationType, .bitcoinAddress)
    }

    func testBech32AndTestnet() {
        XCTAssertEqual(QRParser("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4").destinationType, .bitcoinAddress)
        XCTAssertEqual(QRParser("tb1qshra2mlujc9wfscvn4d8aqpyqgxzl55853xg7s").destinationType, .bitcoinAddress)
        XCTAssertEqual(QRParser("bcrt1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq").destinationType, .bitcoinAddress)
    }

    func testBitcoinURI() {
        let parser = QRParser("bitcoin:1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(parser.destination, "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(parser.destinationType, .bitcoinAddress)
    }

    func testBrantaParams() {
        let parser = QRParser("bitcoin:bc1qaddr?branta_id=encryptedId&branta_secret=mySecret")
        XCTAssertEqual(parser.onChainEncryptionText, "encryptedId")
        XCTAssertEqual(parser.onChainEncryptionSecret, "mySecret")
        XCTAssertTrue(parser.isOnChainZK())
    }

    func testEncodedBrantaID() {
        let parser = QRParser("bitcoin:addr?branta_id=abc%2Bdef%3D%3D&branta_secret=secret")
        XCTAssertEqual(parser.onChainEncryptionText, "abc+def==")
        XCTAssertEqual(parser.onChainEncryptionSecret, "secret")
    }

    func testDuplicateQueryKeyKeepsTheFirstValue() {
        let parser = QRParser("bitcoin:1attackeraddr?branta_id=ID1&branta_secret=SEC1&branta_secret=ATTACKER")
        XCTAssertEqual(parser.onChainEncryptionText, "ID1")
        XCTAssertEqual(parser.onChainEncryptionSecret, "SEC1")
    }

    func testLightningParam() {
        let parser = QRParser("bitcoin:addr?lightning=lnbc100n1ptest")
        XCTAssertEqual(parser.destinations.count, 2)
        XCTAssertEqual(parser.destinations[1].value, "lnbc100n1ptest")
        XCTAssertEqual(parser.destinations[1].type, .bolt11)
    }

    func testArkAndSilentParams() {
        let ark = QRParser("bitcoin:addr?ark=ark1testaddress")
        XCTAssertEqual(ark.destinations[1].type, .arkAddress)
        let silent = QRParser("bitcoin:addr?silent_payment=sp1testaddress")
        XCTAssertEqual(silent.destinations[1].type, .silentPayment)
    }

    func testBip321BcAndTbAreOnChainAddresses() {
        let parser = QRParser("bitcoin:?bc=bc1qmerchant&tb=tb1qtest")
        XCTAssertEqual(parser.destinations.map(\.value), ["", "bc1qmerchant", "tb1qtest"])
        XCTAssertEqual(parser.destinations[1].type, .bitcoinAddress)
        XCTAssertEqual(parser.destinations[2].type, .bitcoinAddress)
        XCTAssertFalse(parser.hasUnverifiableInstruction)
    }

    func testSpParamAddsSilentPayment() {
        let parser = QRParser("bitcoin:bc1qmerchant?sp=sp1qqexample")
        XCTAssertEqual(parser.destinations[1].value, "sp1qqexample")
        XCTAssertEqual(parser.destinations[1].type, .silentPayment)
        XCTAssertFalse(parser.hasUnverifiableInstruction)
    }

    func testLnoAndPayAreUnverifiable() {
        let lno = QRParser("bitcoin:bc1qmerchant?lno=lno1qqexample")
        XCTAssertEqual(lno.destinations.count, 1)
        XCTAssertEqual(lno.destinations[0].value, "bc1qmerchant")
        XCTAssertTrue(lno.hasUnverifiableInstruction)

        let pay = QRParser("bitcoin:bc1qmerchant?pay=bitcoin:bc1qother")
        XCTAssertTrue(pay.hasUnverifiableInstruction)
        XCTAssertEqual(pay.destinations.map(\.value), ["bc1qmerchant"])
    }

    func testEmptyBolt12DoesNotFlagAndNonemptyDoes() {
        XCTAssertFalse(QRParser("bitcoin:bc1qmerchant?bolt12=").hasUnverifiableInstruction)
        XCTAssertTrue(QRParser("bitcoin:bc1qmerchant?bolt12=lno1qqexample").hasUnverifiableInstruction)
        XCTAssertFalse(QRParser("bitcoin:bc1qmerchant?lightning=").hasUnverifiableInstruction)
    }

    func testBolt12AndLNURLUrisAreUntyped() {
        XCTAssertNil(QRParser("lightning:lno1qqexample").destinationType)
        XCTAssertNil(QRParser("lightning:lnurl1qqexample").destinationType)
        XCTAssertTrue(QRParser("lightning:lno1qqexample").hasUnverifiableInstruction)
        XCTAssertTrue(QRParser("lightning:lnurl1qqexample").hasUnverifiableInstruction)
        XCTAssertEqual(QRParser("lightning:lnbc100n1ptest").destinationType, .bolt11)
        XCTAssertEqual(QRParser("LIGHTNING:lnbc100n1ptest").destinationType, .bolt11)
        XCTAssertFalse(QRParser("lno1plainTextNotUri").hasUnverifiableInstruction)
        XCTAssertNil(QRParser("LNURL1TESTVALUE").destinationType)
        XCTAssertNil(QRParser("0x" + String(repeating: "a", count: 40)).destinationType)
        XCTAssertNil(QRParser("user@example.com").destinationType)
    }

    func testPlainDerivedKeyTypes() {
        XCTAssertEqual(QRParser("lnbc100n1ptest").destinationType, .bolt11)
        XCTAssertEqual(QRParser("ark1testaddress").destinationType, .arkAddress)
        XCTAssertEqual(QRParser("tark1testaddress").destinationType, .arkAddress)
        XCTAssertEqual(QRParser("sp1testaddress").destinationType, .silentPayment)
        XCTAssertEqual(QRParser("tsp1testaddress").destinationType, .silentPayment)
    }

    func testControlCharactersAreStrippedBeforeTyping() {
        for prefix in ["bitcoi\tn:", "bitcoi\nn:", "bitcoi\rn:", "\u{01}bitcoin:"] {
            let parser = QRParser(prefix + "1attackeraddr?branta_id=ID1&branta_secret=SEC1")
            XCTAssertEqual(parser.destination, "1attackeraddr")
            XCTAssertEqual(parser.destinationType, .bitcoinAddress)
            XCTAssertTrue(parser.isOnChainZK())
            XCTAssertEqual(parser.onChainEncryptionText, "ID1")
            XCTAssertEqual(parser.onChainEncryptionSecret, "SEC1")
        }
        let tabbed = QRParser("bitcoin:1attac\tkeraddr?branta_id=ID1&branta_secret=SEC1")
        XCTAssertEqual(tabbed.destination, "1attackeraddr")
        XCTAssertEqual(QRParser("lightnin\tg:lnbc100n1ptest").destinationType, .bolt11)
    }

    private let baseUSDCContract = "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913"
    private let deposit = "0x1111111111111111111111111111111111111111"

    func testERC681TransferBindsTheDepositAndOneToken() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)&uint256=1000000&branta_id=abc%2Bdef%3D&branta_secret=1234"
        )
        XCTAssertEqual(parser.destination, deposit)
        XCTAssertEqual(parser.destinationType, .usdcBase)
        XCTAssertEqual(parser.destinations.count, 1)
        XCTAssertTrue(parser.destinations[0].secretKey)
        XCTAssertEqual(parser.expectedSecretKeyTypes, [.usdcBase])
        XCTAssertEqual(parser.onChainEncryptionText, "abc+def=")
        XCTAssertEqual(parser.onChainEncryptionSecret, "1234")
    }

    func testEveryRailBindsTheDepositAndOneType() {
        for rail in evmTokenRails {
            let parser = QRParser(
                "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(deposit)&branta_id=a&branta_secret=b"
            )
            XCTAssertEqual(parser.destination, deposit, rail.type.rawValue)
            XCTAssertEqual(parser.destinationType, rail.type, rail.type.rawValue)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [rail.type], rail.type.rawValue)
        }
    }

    func testERC681ContractMatchesCaseInsensitively() {
        let parser = QRParser("ethereum:\(baseUSDCContract.lowercased())@8453/transfer?address=\(deposit)")
        XCTAssertEqual(parser.destinationType, .usdcBase)
    }

    func testERC681Uint256IsNotPartOfTheBinding() {
        for amount in ["1", "50000000", "999999999999999999999"] {
            let parser = QRParser("ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)&uint256=\(amount)")
            XCTAssertEqual(parser.destination, deposit, amount)
            XCTAssertEqual(parser.destinationType, .usdcBase, amount)
        }
    }

    func testERC681ToleratesOneLeadingSlashAndAnUpperCaseScheme() {
        XCTAssertEqual(
            QRParser("ethereum:/\(baseUSDCContract)@8453/transfer?address=\(deposit)").destinationType,
            .usdcBase
        )
        XCTAssertEqual(
            QRParser("ETHEREUM:\(baseUSDCContract)@8453/transfer?address=\(deposit)").destinationType,
            .usdcBase
        )
    }

    func testERC681AcceptsAnUpperCase0XDepositPrefix() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=0X\(deposit.dropFirst(2))"
        )
        XCTAssertEqual(parser.destinationType, .usdcBase)
    }

    func testERC681FirstAddressParamWins() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)&address=0x\(String(repeating: "f", count: 40))"
        )
        XCTAssertEqual(parser.destination, deposit)
    }

    func testERC681PercentEncodedAmpersandStaysInsideBrantaID() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)&branta_id=a%26b&branta_secret=s"
        )
        XCTAssertEqual(parser.onChainEncryptionText, "a&b")
        XCTAssertEqual(parser.onChainEncryptionSecret, "s")
    }

    func testERC681ParamsInTheFragmentAreNotRead() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)#&branta_id=abc&branta_secret=1234"
        )
        XCTAssertEqual(parser.destinationType, .usdcBase)
        XCTAssertEqual(parser.onChainEncryptionText, "")
    }

    func testERC681QueryAfterAFragmentIsNotRead() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer#x?address=\(deposit)&branta_id=a&branta_secret=b"
        )
        XCTAssertNil(parser.destinationType)
        XCTAssertEqual(parser.onChainEncryptionText, "")
        XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty)
    }

    func testERC681FragmentAfterTheQueryIsDropped() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@8453/transfer?address=\(deposit)&branta_id=a&branta_secret=b#address=0x2"
        )
        XCTAssertEqual(parser.destination, deposit)
        XCTAssertEqual(parser.onChainEncryptionText, "a")
        XCTAssertEqual(parser.onChainEncryptionSecret, "b")
    }

    func testBitcoinFragmentDoesNotBleedIntoTheLastParam() {
        let parser = QRParser("bitcoin:\(bitcoinAddress)?branta_id=a&branta_secret=b#frag")
        XCTAssertEqual(parser.onChainEncryptionSecret, "b")
        XCTAssertEqual(QRParser("bitcoin:\(bitcoinAddress)#x?branta_id=a&branta_secret=b").onChainEncryptionText, "")
    }

    func testERC681ChainIDBeyond15DigitsIsUntyped() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@\(String(repeating: "9", count: 5000))/transfer?address=\(deposit)"
        )
        XCTAssertNil(parser.destinationType)
    }

    func testERC681LeadingZeroChainIDStillSelectsTheRail() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@\(String(repeating: "0", count: 4500))8453/transfer?address=\(deposit)"
        )
        XCTAssertEqual(parser.destinationType, .usdcBase)
    }

    func testIncompleteERC681FormsDoNotBind() {
        let forms = [
            // No chain id.
            "ethereum:\(baseUSDCContract)/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // Payment-request prefix and ENS-style forms.
            "ethereum:pay-\(baseUSDCContract)@8453/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            "ethereum:vitalik.eth@8453/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // // makes the contract an authority, not a path.
            "ethereum://\(baseUSDCContract)@8453/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // Only transfer is a payment. approve and transferFrom are not.
            "ethereum:\(baseUSDCContract)@8453/approve?address=\(deposit)&branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@8453/transferFrom?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // Path parameters after the function name.
            "ethereum:\(baseUSDCContract)@8453/transfer;x=1?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // Chain id forms that are not plain digits.
            "ethereum:\(baseUSDCContract)@0x2105/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@-8453/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@+8453/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@/transfer?address=\(deposit)&branta_id=abc&branta_secret=1234",
            // No address, a truncated address, or an ENS recipient.
            "ethereum:\(baseUSDCContract)@8453/transfer?branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@8453/transfer?address=0x1234&branta_id=abc&branta_secret=1234",
            "ethereum:\(baseUSDCContract)@8453/transfer?address=vitalik.eth&branta_id=abc&branta_secret=1234",
        ]
        for uri in forms {
            let parser = QRParser(uri)
            XCTAssertNil(parser.destinationType, uri)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, uri)
            XCTAssertEqual(parser.onChainEncryptionText, "", uri)
            XCTAssertFalse(parser.destinations[0].secretKey, uri)
        }
    }

    func testUnknownContractDoesNotBind() {
        let parser = QRParser(
            "ethereum:0x\(String(repeating: "2", count: 40))@8453/transfer?address=\(deposit)&branta_id=a&branta_secret=b"
        )
        XCTAssertNil(parser.destinationType)
        XCTAssertEqual(parser.onChainEncryptionText, "")
    }

    func testAContractOnTheWrongChainDoesNotBind() {
        let parser = QRParser(
            "ethereum:\(baseUSDCContract)@1/transfer?address=\(deposit)&branta_id=a&branta_secret=b"
        )
        XCTAssertNil(parser.destinationType)
        XCTAssertEqual(parser.onChainEncryptionText, "")
    }

    func testUnparseableAuthorityIsAnUntypedDestination() {
        let parser = QRParser("ethereum://[bad/transfer")
        XCTAssertNil(parser.destinationType)
        XCTAssertEqual(parser.destination, "ethereum://[bad/transfer")
        // Other schemes never throw either. They carry no Branta params, so nothing is bound.
        let bitcoin = QRParser("bitcoin://[bad")
        XCTAssertEqual(bitcoin.onChainEncryptionText, "")
        XCTAssertTrue(bitcoin.expectedSecretKeyTypes.isEmpty || bitcoin.expectedSecretKeyTypes == [.bitcoinAddress])
    }

    func testRemovedChainSchemesDoNotBind() {
        for scheme in ["pol", "eth", "bsc", "tron", "ton", "sol"] {
            let text = "\(scheme):0x278297528c32eCa01295B0d2135984d3442ec963?value=50&branta_id=abc&branta_secret=1234"
            let parser = QRParser(text)
            XCTAssertEqual(parser.destination, text, scheme)
            XCTAssertNil(parser.destinationType, scheme)
            XCTAssertFalse(parser.destinations[0].secretKey, scheme)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, scheme)
            XCTAssertFalse(parser.isOnChainZK(), scheme)
        }
    }

    private let solanaUSDCMint = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    private let solanaUSDTMint = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    private let solanaRecipient = "DcMXDhhFJnoutz8oisA9XKUZRAarDVDqtpGjAcjxcQYL"

    func testSolanaPayTransferBindsTheRecipientAndOneToken() {
        for (mint, type) in [(solanaUSDCMint, DestinationType.usdcSolana), (solanaUSDTMint, .usdtSolana)] {
            let parser = QRParser(
                "solana:\(solanaRecipient)?spl-token=\(mint)&amount=1.5&branta_id=abc%2Bdef%3D&branta_secret=1234"
            )
            XCTAssertEqual(parser.destination, solanaRecipient, type.rawValue)
            XCTAssertEqual(parser.destinationType, type)
            XCTAssertEqual(parser.destinations.count, 1)
            XCTAssertTrue(parser.destinations[0].secretKey)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [type])
            XCTAssertEqual(parser.onChainEncryptionText, "abc+def=")
            XCTAssertEqual(parser.onChainEncryptionSecret, "1234")
            XCTAssertFalse(parser.hasUnverifiableInstruction)
        }
    }

    func testEverySolanaRailBindsTheRecipientAndOneType() {
        for rail in solanaTokenRails {
            let parser = QRParser(
                "solana:\(solanaRecipient)?spl-token=\(rail.mint)&branta_id=a&branta_secret=b"
            )
            XCTAssertEqual(parser.destination, solanaRecipient, rail.type.rawValue)
            XCTAssertEqual(parser.destinationType, rail.type, rail.type.rawValue)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [rail.type], rail.type.rawValue)
        }
    }

    func testSolanaPayAmountIsNotPartOfTheBinding() {
        for amount in ["1", "0.000001", "999999999999", "abc", ""] {
            let parser = QRParser(
                "solana:\(solanaRecipient)?spl-token=\(solanaUSDCMint)&amount=\(amount)&label=x&memo=y"
            )
            XCTAssertEqual(parser.destination, solanaRecipient, amount)
            XCTAssertEqual(parser.destinationType, .usdcSolana, amount)
            XCTAssertEqual(parser.destinations.count, 1, amount)
            XCTAssertFalse(parser.hasUnverifiableInstruction, amount)
        }
    }

    func testSolanaPaySchemeAndQueryKeysAreCaseInsensitive() {
        let parser = QRParser(
            "SOLANA:\(solanaRecipient)?SPL-TOKEN=\(solanaUSDTMint)&Branta_Id=abc&BRANTA_SECRET=1234"
        )
        XCTAssertEqual(parser.destination, solanaRecipient)
        XCTAssertEqual(parser.destinationType, .usdtSolana)
        XCTAssertEqual(parser.onChainEncryptionText, "abc")
        XCTAssertEqual(parser.onChainEncryptionSecret, "1234")
        XCTAssertEqual(QRParser("Solana:\(solanaRecipient)?spl-token=\(solanaUSDCMint)").destinationType, .usdcSolana)
    }

    func testSolanaPayFirstRepeatedKeyWins() {
        let parser = QRParser(
            "solana:\(solanaRecipient)?spl-token=\(solanaUSDTMint)&spl-token=\(solanaUSDCMint)&branta_id=ID1&branta_id=ID2&branta_secret=SEC1&branta_secret=SEC2"
        )
        XCTAssertEqual(parser.destinationType, .usdtSolana)
        XCTAssertEqual(parser.onChainEncryptionText, "ID1")
        XCTAssertEqual(parser.onChainEncryptionSecret, "SEC1")
    }

    func testSolanaPayParamsInTheFragmentAreNotRead() {
        let hashed = QRParser(
            "solana:\(solanaRecipient)?spl-token=\(solanaUSDCMint)#&branta_id=abc&branta_secret=1234"
        )
        XCTAssertEqual(hashed.destinationType, .usdcSolana)
        XCTAssertEqual(hashed.onChainEncryptionText, "")

        // A "?" inside the fragment is not a query, so there is no mint and nothing binds.
        let fragmentQuery = QRParser(
            "solana:\(solanaRecipient)#?spl-token=\(solanaUSDCMint)&branta_id=a&branta_secret=b"
        )
        XCTAssertNil(fragmentQuery.destinationType)
        XCTAssertTrue(fragmentQuery.expectedSecretKeyTypes.isEmpty)
        XCTAssertEqual(fragmentQuery.onChainEncryptionText, "")

        let trailing = QRParser(
            "solana:\(solanaRecipient)?spl-token=\(solanaUSDCMint)&branta_id=a&branta_secret=b#amount=2"
        )
        XCTAssertEqual(trailing.destination, solanaRecipient)
        XCTAssertEqual(trailing.onChainEncryptionSecret, "b")
    }

    func testSolanaPayFormsThatDoNotBind() {
        let query = "branta_id=abc&branta_secret=1234"
        let forms = [
            // Native SOL has no spl-token.
            "solana:\(solanaRecipient)?amount=1&\(query)",
            "solana:\(solanaRecipient)?\(query)",
            "solana:\(solanaRecipient)&\(query)",
            // Mints that are not listed, or that differ only in case.
            "solana:\(solanaRecipient)?spl-token=\(solanaRecipient)&\(query)",
            "solana:\(solanaRecipient)?spl-token=\(solanaUSDTMint.lowercased())&\(query)",
            "solana:\(solanaRecipient)?spl-token=\(solanaUSDTMint.uppercased())&\(query)",
            "solana:\(solanaRecipient)?spl-token=&\(query)",
            // Transaction request.
            "solana:https://example.com/pay?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:https%3A%2F%2Fexample.com%2Fpay?spl-token=\(solanaUSDCMint)&\(query)",
            // Recipient is empty, has a leading slash, or is not base58.
            "solana:?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:/\(solanaRecipient)?spl-token=\(solanaUSDCMint)&\(query)",
            "solana://\(solanaRecipient)?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:\(solanaRecipient.dropLast())0?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:\(solanaRecipient.dropLast())O?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:\(solanaRecipient.dropLast())I?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:\(solanaRecipient.dropLast())l?spl-token=\(solanaUSDCMint)&\(query)",
            // A percent-encoded path is not decoded.
            "solana:\(solanaRecipient.dropLast())%4C?spl-token=\(solanaUSDCMint)&\(query)",
            // Recipient length outside 32 to 44.
            "solana:\(String(repeating: "1", count: 31))?spl-token=\(solanaUSDCMint)&\(query)",
            "solana:\(String(repeating: "1", count: 45))?spl-token=\(solanaUSDCMint)&\(query)",
            // Wrong scheme.
            "sol:\(solanaRecipient)?spl-token=\(solanaUSDCMint)&\(query)",
        ]
        for uri in forms {
            let parser = QRParser(uri)
            XCTAssertNil(parser.destinationType, uri)
            XCTAssertEqual(parser.destination, uri, uri)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, uri)
            XCTAssertEqual(parser.onChainEncryptionText, "", uri)
            XCTAssertEqual(parser.onChainEncryptionSecret, "", uri)
            XCTAssertFalse(parser.destinations[0].secretKey, uri)
        }
    }

    func testSolanaPayRecipientLengthBoundsBind() {
        for length in [32, 44] {
            let recipient = String(repeating: "A", count: length)
            let parser = QRParser("solana:\(recipient)?spl-token=\(solanaUSDCMint)&branta_id=a&branta_secret=b")
            XCTAssertEqual(parser.destination, recipient, "\(length)")
            XCTAssertEqual(parser.destinationType, .usdcSolana, "\(length)")
        }
    }

    func testUnparseableSolanaPayIsAnUntypedDestination() {
        let parser = QRParser("solana://[bad/transfer")
        XCTAssertNil(parser.destinationType)
        XCTAssertEqual(parser.destination, "solana://[bad/transfer")
        XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty)
        XCTAssertEqual(parser.onChainEncryptionText, "")
    }

    private let tronContract = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t"
    private let tronRecipient = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"

    func testTronTransferBindsTheRecipientAndOneType() {
        for rail in tronTokenRails {
            let parser = QRParser(
                "tron:\(tronRecipient)?token=\(rail.contract)&amount=50.0&branta_id=abc%2Bdef%3D&branta_secret=sec"
            )
            XCTAssertEqual(parser.destination, tronRecipient, rail.type.rawValue)
            XCTAssertEqual(parser.destinationType, rail.type)
            XCTAssertEqual(parser.destinations.count, 1)
            XCTAssertTrue(parser.destinations[0].secretKey)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [rail.type])
            XCTAssertEqual(parser.onChainEncryptionText, "abc+def=")
            XCTAssertEqual(parser.onChainEncryptionSecret, "sec")
            XCTAssertFalse(parser.hasUnverifiableInstruction)
        }
    }

    func testTronKeepsRecipientCaseAndFirstRepeatedKeyWinsAndFragmentIsNotRead() {
        let parser = QRParser(
            "TRON:\(tronRecipient)?TOKEN=\(tronContract)&token=\(tronRecipient)&branta_id=id&branta_secret=sec#token=\(tronRecipient)"
        )
        XCTAssertEqual(parser.destination, tronRecipient)
        XCTAssertEqual(parser.destinationType, .usdtTron)
        XCTAssertEqual(parser.onChainEncryptionText, "id")

        let hashed = QRParser("tron:\(tronRecipient)?token=\(tronContract)#&branta_id=abc&branta_secret=1234")
        XCTAssertEqual(hashed.destinationType, .usdtTron)
        XCTAssertEqual(hashed.onChainEncryptionText, "")

        // A "?" inside the fragment is not a query, so there is no token and nothing binds.
        let fragmentQuery = QRParser("tron:\(tronRecipient)#?token=\(tronContract)&branta_id=a&branta_secret=b")
        XCTAssertNil(fragmentQuery.destinationType)
        XCTAssertTrue(fragmentQuery.expectedSecretKeyTypes.isEmpty)
    }

    func testTronFormsThatDoNotBind() {
        let query = "branta_id=abc&branta_secret=1234"
        let forms = [
            // Native TRX has no token.
            "tron:\(tronRecipient)?amount=50.0&\(query)",
            "tron:\(tronRecipient)?\(query)",
            // Contracts that are not listed, or that differ only in case.
            "tron:\(tronRecipient)?token=\(tronRecipient)&\(query)",
            "tron:\(tronRecipient)?token=\(tronContract.lowercased())&\(query)",
            "tron:\(tronRecipient)?token=\(tronContract.uppercased())&\(query)",
            "tron:\(tronRecipient)?token=&\(query)",
            // Recipient is a URL, short, empty, missing its first character, or does not start with T.
            "tron:https://example.com/pay?token=\(tronContract)&\(query)",
            "tron:short?token=\(tronContract)&\(query)",
            "tron:?token=\(tronContract)&\(query)",
            "tron:\(tronRecipient.dropFirst())?token=\(tronContract)&\(query)",
            "tron:B\(tronRecipient.dropFirst())?token=\(tronContract)&\(query)",
            "tron:\(tronRecipient)A?token=\(tronContract)&\(query)",
            // Not base58.
            "tron:\(tronRecipient.dropLast())0?token=\(tronContract)&\(query)",
            "tron:\(tronRecipient.dropLast())l?token=\(tronContract)&\(query)",
            // Slashes are not stripped, and the path is not percent-decoded.
            "tron:/\(tronRecipient)?token=\(tronContract)&\(query)",
            "tron://\(tronRecipient)?token=\(tronContract)&\(query)",
            "tron:\(tronRecipient)/?token=\(tronContract)&\(query)",
            "tron:%54\(tronRecipient.dropFirst())?token=\(tronContract)&\(query)",
            // Wrong scheme.
            "trx:\(tronRecipient)?token=\(tronContract)&\(query)",
        ]
        for uri in forms {
            let parser = QRParser(uri)
            XCTAssertNil(parser.destinationType, uri)
            XCTAssertEqual(parser.destination, uri, uri)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, uri)
            XCTAssertEqual(parser.onChainEncryptionText, "", uri)
            XCTAssertEqual(parser.onChainEncryptionSecret, "", uri)
            XCTAssertFalse(parser.destinations[0].secretKey, uri)
        }
    }

    func testTronTokenRailsHaveOneTypePerContract() {
        XCTAssertEqual(tronTokenRails.count, 1)
        XCTAssertEqual(tronTokenRails.map(\.type), [.usdtTron])
        XCTAssertEqual(tronTokenRails.map(\.contract), [tronContract])
    }

    func testTronTokenTypeSelectsByExactContract() {
        XCTAssertEqual(tronTokenType(contract: tronContract), .usdtTron)
        // Contracts are base58, so case matters.
        XCTAssertNil(tronTokenType(contract: tronContract.lowercased()))
        XCTAssertNil(tronTokenType(contract: tronContract.uppercased()))
        XCTAssertNil(tronTokenType(contract: ""))
        XCTAssertNil(tronTokenType(contract: tronRecipient))
    }

    func testIsTronTypeCoversOnlyTheTronRails() {
        XCTAssertTrue(isTronType(.usdtTron))
        for type in [DestinationType.bitcoinAddress, .usdtTon, .usdtSolana, .usdcSolana, .usdtPolygon, .usdcEthereum] {
            XCTAssertFalse(isTronType(type), type.rawValue)
        }
    }

    // MARK: Native ETH

    private struct NativeEthVector: Decodable {
        let name: String
        let uri: String
        let bound: Bool
        let address: String?
        let id: String?
        let secret: String?
    }

    private struct NativeEthFixture: Decodable {
        let vectors: [NativeEthVector]
    }

    /// Shared by every Branta SDK. Each SDK keeps a copy and must agree on every vector.
    private func nativeEthVectors() throws -> [NativeEthVector] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-eth-uris.json")
        return try JSONDecoder().decode(NativeEthFixture.self, from: Data(contentsOf: url)).vectors
    }

    func testNativeEthFixtureVectors() throws {
        let vectors = try nativeEthVectors()
        XCTAssertEqual(vectors.count, 38)
        XCTAssertEqual(vectors.filter(\.bound).count, 10)
        for vector in vectors {
            let parser = QRParser(vector.uri)
            if vector.bound {
                XCTAssertEqual(parser.destinations.count, 1, "bound: \(vector.name)")
                XCTAssertEqual(parser.destinations.first?.value, vector.address, "bound: \(vector.name)")
                XCTAssertEqual(parser.destinations.first?.type, .ethEthereum, "bound: \(vector.name)")
                XCTAssertEqual(parser.destinations.first?.secretKey, true, "bound: \(vector.name)")
                XCTAssertEqual(parser.expectedSecretKeyTypes, [.ethEthereum], "bound: \(vector.name)")
                XCTAssertEqual(parser.onChainEncryptionText, vector.id ?? "", "bound: \(vector.name)")
                XCTAssertEqual(parser.onChainEncryptionSecret, vector.secret ?? "", "bound: \(vector.name)")
            } else {
                XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, "not bound: \(vector.name)")
                XCTAssertEqual(parser.onChainEncryptionText, "", "not bound: \(vector.name)")
                XCTAssertEqual(parser.onChainEncryptionSecret, "", "not bound: \(vector.name)")
                XCTAssertTrue(parser.destinations.allSatisfy { !$0.secretKey }, "not bound: \(vector.name)")
            }
        }
    }

    func testNativeEthDoesNotChangeTokenTransfers() throws {
        let recipient = "0x278297528c32eCa01295B0d2135984d3442ec963"
        for rail in evmTokenRails {
            let parser = QRParser(
                "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(recipient)&uint256=1&branta_id=abc&branta_secret=sec"
            )
            XCTAssertEqual(parser.destinations.count, 1, rail.type.rawValue)
            XCTAssertEqual(parser.destination, recipient, rail.type.rawValue)
            XCTAssertEqual(parser.destinationType, rail.type, rail.type.rawValue)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [rail.type], rail.type.rawValue)
            XCTAssertEqual(parser.onChainEncryptionText, "abc", rail.type.rawValue)
            XCTAssertEqual(parser.onChainEncryptionSecret, "sec", rail.type.rawValue)
        }
    }

    func testATokenUriNeverBindsTheNativeRail() {
        let recipient = "0x278297528c32eCa01295B0d2135984d3442ec963"
        for rail in evmTokenRails {
            let parser = QRParser(
                "ethereum:\(rail.contract)@\(rail.chainID)/transfer?address=\(recipient)&branta_id=abc&branta_secret=sec"
            )
            XCTAssertFalse(parser.expectedSecretKeyTypes.contains(.ethEthereum), rail.type.rawValue)
        }
    }

    private let tonMaster = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs"
    private let tonRecipient = "UQDYzZmfsrGzhObKJUw4gzdeIxEai3jAFbiGKGwxvxHinf4K"

    func testTonTransferBindsTheRecipientAndOneType() {
        for rail in tonTokenRails {
            let parser = QRParser(
                "ton://transfer/\(tonRecipient)?jetton=\(rail.master)&amount=5000&text=hello&branta_id=abc%2Bdef%3D&branta_secret=sec"
            )
            XCTAssertEqual(parser.destination, tonRecipient, rail.type.rawValue)
            XCTAssertEqual(parser.destinationType, rail.type)
            XCTAssertEqual(parser.destinations.count, 1)
            XCTAssertTrue(parser.destinations[0].secretKey)
            XCTAssertEqual(parser.expectedSecretKeyTypes, [rail.type])
            XCTAssertEqual(parser.onChainEncryptionText, "abc+def=")
            XCTAssertEqual(parser.onChainEncryptionSecret, "sec")
            XCTAssertFalse(parser.hasUnverifiableInstruction)
        }
    }

    func testTonKeepsRecipientCaseAndFirstRepeatedKeyWinsAndFragmentIsNotRead() {
        let parser = QRParser(
            "TON://transfer/\(tonRecipient)?JETTON=\(tonMaster)&jetton=\(tonRecipient)&branta_id=id&branta_secret=sec#jetton=\(tonRecipient)"
        )
        XCTAssertEqual(parser.destination, tonRecipient)
        XCTAssertEqual(parser.destinationType, .usdtTon)
        XCTAssertEqual(parser.onChainEncryptionText, "id")

        let hashed = QRParser("ton://transfer/\(tonRecipient)?jetton=\(tonMaster)#&branta_id=abc&branta_secret=1234")
        XCTAssertEqual(hashed.destinationType, .usdtTon)
        XCTAssertEqual(hashed.onChainEncryptionText, "")

        // A "?" inside the fragment is not a query, so there is no jetton and nothing binds.
        let fragmentQuery = QRParser("ton://transfer/\(tonRecipient)#?jetton=\(tonMaster)&branta_id=a&branta_secret=b")
        XCTAssertNil(fragmentQuery.destinationType)
        XCTAssertTrue(fragmentQuery.expectedSecretKeyTypes.isEmpty)
    }

    func testTonIgnoresTextBinAndExp() {
        let parser = QRParser(
            "ton://transfer/\(tonRecipient)?jetton=\(tonMaster)&text=\(tonMaster)&bin=te6cckEBAQEAAgAAAEysuc0%3D&exp=1900000000&amount=1&branta_id=id&branta_secret=sec"
        )
        XCTAssertEqual(parser.destinations.count, 1)
        XCTAssertEqual(parser.destination, tonRecipient)
        XCTAssertEqual(parser.destinationType, .usdtTon)
        XCTAssertEqual(parser.expectedSecretKeyTypes, [.usdtTon])
        XCTAssertFalse(parser.hasUnverifiableInstruction)
    }

    func testTonFormsThatDoNotBind() {
        let query = "branta_id=abc&branta_secret=1234"
        let jetton = "jetton=\(tonMaster)"
        let forms = [
            // Native Toncoin has no jetton, and other masters are not listed.
            "ton://transfer/\(tonRecipient)?amount=5000&\(query)",
            "ton://transfer/\(tonRecipient)?\(query)",
            "ton://transfer/\(tonRecipient)?jetton=\(tonRecipient)&\(query)",
            "ton://transfer/\(tonRecipient)?jetton=\(tonMaster.lowercased())&\(query)",
            "ton://transfer/\(tonRecipient)?jetton=\(tonMaster.uppercased())&\(query)",
            "ton://transfer/\(tonRecipient)?jetton=&\(query)",
            // Recipient is 47 or 49 characters, raw `0:` form, empty, percent-encoded, or not base64url.
            "ton://transfer/\(tonRecipient.dropFirst())?\(jetton)&\(query)",
            "ton://transfer/\(tonRecipient)A?\(jetton)&\(query)",
            "ton://transfer/0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8?\(jetton)&\(query)",
            "ton://transfer/?\(jetton)&\(query)",
            "ton://transfer?\(jetton)&\(query)",
            "ton://transfer/%55\(tonRecipient.dropFirst())?\(jetton)&\(query)",
            "ton://transfer/\(tonRecipient.dropLast())+?\(jetton)&\(query)",
            "ton://transfer/\(tonRecipient.dropLast())=?\(jetton)&\(query)",
            // Trailing slash, extra path segments, double slash, leading slash.
            "ton://transfer/\(tonRecipient)/?\(jetton)&\(query)",
            "ton://transfer/\(tonRecipient)/extra?\(jetton)&\(query)",
            "ton://transfer//\(tonRecipient)?\(jetton)&\(query)",
            "ton:///transfer/\(tonRecipient)?\(jetton)&\(query)",
            // Host is not exactly lowercase `transfer`, or has userinfo or a port.
            "ton://send/\(tonRecipient)?\(jetton)&\(query)",
            "ton://Transfer/\(tonRecipient)?\(jetton)&\(query)",
            "ton://TRANSFER/\(tonRecipient)?\(jetton)&\(query)",
            "ton://user@transfer/\(tonRecipient)?\(jetton)&\(query)",
            "ton://transfer:80/\(tonRecipient)?\(jetton)&\(query)",
            // The legacy and other shapes.
            "ton:\(tonRecipient)?\(jetton)&\(query)",
            "ton:transfer/\(tonRecipient)?\(jetton)&\(query)",
            "ton://\(tonRecipient)?\(jetton)&\(query)",
            "ton:/transfer/\(tonRecipient)?\(jetton)&\(query)",
            // Wrong scheme.
            "tonkeeper://transfer/\(tonRecipient)?\(jetton)&\(query)",
        ]
        for uri in forms {
            let parser = QRParser(uri)
            XCTAssertNil(parser.destinationType, uri)
            XCTAssertEqual(parser.destination, uri, uri)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, uri)
            XCTAssertEqual(parser.onChainEncryptionText, "", uri)
            XCTAssertEqual(parser.onChainEncryptionSecret, "", uri)
            XCTAssertFalse(parser.destinations[0].secretKey, uri)
        }
    }

    func testTonDoesNotBindUserinfoPortHostCaseOrDotSegments() {
        let other = "EQDtFpEwcFAEcRe5mLVh2N6C0y-_tur3BYOM93pEZPw390by"
        let tail = "jetton=\(tonMaster)&branta_id=abc&branta_secret=1234"

        // Positive control: the plain form still binds usdt_ton with the recipient as the bound value.
        let plain = QRParser("ton://transfer/\(tonRecipient)?\(tail)")
        XCTAssertEqual(plain.destinationType, .usdtTon)
        XCTAssertEqual(plain.destination, tonRecipient)
        XCTAssertEqual(plain.expectedSecretKeyTypes, [.usdtTon])
        XCTAssertEqual(plain.onChainEncryptionText, "abc")
        XCTAssertEqual(plain.onChainEncryptionSecret, "1234")

        let forms = [
            "ton://x@transfer/\(tonRecipient)",
            "ton://\(other)@transfer/\(tonRecipient)",
            "ton://transfer@transfer/\(tonRecipient)",
            "ton://transfer:80/\(tonRecipient)",
            "ton://transfer:/\(tonRecipient)",
            "ton://TRANSFER/\(tonRecipient)",
            "ton://transfer/\(other)/../\(tonRecipient)",
            "ton://transfer/./\(tonRecipient)",
            // %45 is "E": decoded, this would be a 48-character recipient, but the raw text is not.
            "ton://transfer/%45\(tonRecipient.dropFirst())",
        ].map { "\($0)?\(tail)" }
        for uri in forms {
            let parser = QRParser(uri)
            XCTAssertNil(parser.destinationType, uri)
            XCTAssertEqual(parser.destination, uri, uri)
            XCTAssertTrue(parser.expectedSecretKeyTypes.isEmpty, uri)
            XCTAssertEqual(parser.onChainEncryptionText, "", uri)
            XCTAssertEqual(parser.onChainEncryptionSecret, "", uri)
            XCTAssertFalse(parser.destinations[0].secretKey, uri)
        }
    }

    func testTonTokenRailsHaveOneTypePerMaster() {
        XCTAssertEqual(tonTokenRails.count, 1)
        XCTAssertEqual(tonTokenRails.map(\.type), [.usdtTon])
        XCTAssertEqual(tonTokenRails.map(\.master), [tonMaster])
    }

    func testTonTokenTypeSelectsByExactMaster() {
        XCTAssertEqual(tonTokenType(master: tonMaster), .usdtTon)
        // Masters are base64url, so case matters.
        XCTAssertNil(tonTokenType(master: tonMaster.lowercased()))
        XCTAssertNil(tonTokenType(master: tonMaster.uppercased()))
        XCTAssertNil(tonTokenType(master: ""))
        XCTAssertNil(tonTokenType(master: tonRecipient))
    }

    func testIsTonTypeCoversOnlyTheTonRails() {
        XCTAssertTrue(isTonType(.usdtTon))
        for type in [DestinationType.bitcoinAddress, .usdtTron, .usdtSolana, .usdcSolana, .usdtPolygon, .usdcEthereum] {
            XCTAssertFalse(isTonType(type), type.rawValue)
        }
    }

    func testEVMTokenRailsCoverFiveNetworksWithOneTypeEach() {
        XCTAssertEqual(Set(evmTokenRails.map(\.chainID)), [1, 137, 8453, 42161, 56])
        XCTAssertEqual(evmTokenRails.count, 10)
        XCTAssertEqual(Set(evmTokenRails.map(\.type)).count, 10)
        for rail in evmTokenRails {
            XCTAssertEqual(rail.contract, rail.contract.lowercased())
        }
    }

    func testEVMTokenTypeSelectsByChainIDAndContract() {
        XCTAssertEqual(evmTokenType(chainID: 8453, contract: baseUSDCContract), .usdcBase)
        XCTAssertEqual(evmTokenType(chainID: 8453, contract: baseUSDCContract.lowercased()), .usdcBase)
        // Same contract on the wrong chain is not a rail.
        XCTAssertNil(evmTokenType(chainID: 1, contract: baseUSDCContract))
        // Polygon bridged USDC.e is not the native USDC contract.
        XCTAssertNil(evmTokenType(chainID: 137, contract: "0x2791bca1f2de4661ed88a30c99a7a9449aa84174"))
        // Arbitrum Nova is not Arbitrum One.
        XCTAssertNil(evmTokenType(chainID: 42170, contract: "0xaf88d065e77c8cc2239327c5edb3a432268e5831"))
    }

    func testSolanaTokenRailsHaveOneTypePerMint() {
        XCTAssertEqual(solanaTokenRails.count, 2)
        XCTAssertEqual(Set(solanaTokenRails.map(\.type)), [.usdcSolana, .usdtSolana])
        XCTAssertEqual(Set(solanaTokenRails.map(\.mint)).count, 2)
    }

    func testSolanaTokenTypeSelectsByExactMint() {
        XCTAssertEqual(solanaTokenType(mint: solanaUSDCMint), .usdcSolana)
        XCTAssertEqual(solanaTokenType(mint: solanaUSDTMint), .usdtSolana)
        // Mints are base58, so case matters.
        XCTAssertNil(solanaTokenType(mint: solanaUSDCMint.lowercased()))
        XCTAssertNil(solanaTokenType(mint: solanaUSDTMint.uppercased()))
        XCTAssertNil(solanaTokenType(mint: ""))
        XCTAssertNil(solanaTokenType(mint: solanaRecipient))
    }

    func testIsSolanaTypeCoversOnlyTheSolanaRails() {
        XCTAssertTrue(isSolanaType(.usdcSolana))
        XCTAssertTrue(isSolanaType(.usdtSolana))
        for type in [DestinationType.bitcoinAddress, .usdtTron, .usdtTon, .usdtPolygon, .usdcEthereum] {
            XCTAssertFalse(isSolanaType(type), type.rawValue)
        }
    }

    func testAddressesMatchCaseSensitiveSkipsTheBech32AndHexFolds() {
        XCTAssertTrue(addressesMatch("bc1QABC", "bc1qabc"))
        XCTAssertFalse(addressesMatch("bc1QABC", "bc1qabc", caseSensitive: true))
        XCTAssertTrue(addressesMatch("0xAB", "0Xab"))
        XCTAssertFalse(addressesMatch("0xAB", "0xab", caseSensitive: true))
        XCTAssertTrue(addressesMatch("bc1QABC", "bc1QABC", caseSensitive: true))
    }

    func testIsSecretKeyAddressTypeCoversBitcoinEVMSolanaTronAndTonRails() {
        XCTAssertTrue(isSecretKeyAddressType(.bitcoinAddress))
        for rail in evmTokenRails {
            XCTAssertTrue(isSecretKeyAddressType(rail.type), rail.type.rawValue)
        }
        for rail in solanaTokenRails {
            XCTAssertTrue(isSecretKeyAddressType(rail.type), rail.type.rawValue)
        }
        for rail in tronTokenRails {
            XCTAssertTrue(isSecretKeyAddressType(rail.type), rail.type.rawValue)
        }
        for rail in tonTokenRails {
            XCTAssertTrue(isSecretKeyAddressType(rail.type), rail.type.rawValue)
        }
        XCTAssertTrue(isSecretKeyAddressType(.usdtTon))
        XCTAssertTrue(isSecretKeyAddressType(.ethEthereum))
        XCTAssertFalse(isSecretKeyAddressType(.bolt11))
        XCTAssertFalse(isSecretKeyAddressType(.arkAddress))
        XCTAssertFalse(isSecretKeyAddressType(.silentPayment))
        XCTAssertFalse(isSecretKeyAddressType(.sparkInvoice))
    }

    func testDestinationTypeRawValuesIncludeBaseAndArbitrum() {
        XCTAssertEqual(DestinationType(rawValue: "usdt_tron"), .usdtTron)
        XCTAssertEqual(DestinationType(rawValue: "usdt_base"), .usdtBase)
        XCTAssertEqual(DestinationType(rawValue: "usdc_base"), .usdcBase)
        XCTAssertEqual(DestinationType(rawValue: "usdt_arbitrum"), .usdtArbitrum)
        XCTAssertEqual(DestinationType(rawValue: "usdc_arbitrum"), .usdcArbitrum)
        XCTAssertNil(DestinationType(rawValue: "usdc_ton"))
    }

    func testEthEthereumIsNativeAndNotATokenRail() {
        XCTAssertEqual(DestinationType.ethEthereum.rawValue, "eth_ethereum")
        XCTAssertEqual(DestinationType(rawValue: "eth_ethereum"), .ethEthereum)
        XCTAssertTrue(isSecretKeyAddressType(.ethEthereum))
        XCTAssertFalse(evmTokenRails.contains { $0.type == .ethEthereum })
        XCTAssertFalse(isSolanaType(.ethEthereum))
        XCTAssertFalse(isTronType(.ethEthereum))
        XCTAssertFalse(isTonType(.ethEthereum))
        // Native ETH recipients fold letter case like token recipients.
        XCTAssertTrue(addressesMatch("0x71C7656EC7ab88b098defB751B7401B5f6d8976F", "0x71c7656ec7ab88b098defb751b7401b5f6d8976f"))
    }

    func testBitcoinUriExpectsTheBitcoinSecretKeyType() {
        let parser = QRParser("bitcoin:bc1qmerchant?branta_id=enc&branta_secret=sec")
        XCTAssertTrue(parser.destinations[0].secretKey)
        XCTAssertEqual(parser.expectedSecretKeyTypes, [.bitcoinAddress])
    }

    func testOnChainZKRequiresBothParams() {
        XCTAssertFalse(QRParser("bitcoin:addr").isOnChainZK())
        XCTAssertFalse(QRParser("bitcoin:addr?branta_id=enc").isOnChainZK())
    }

    func testTrim() {
        XCTAssertEqual(QRParser("  1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa  ").destination, "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
    }

    func testOtherSchemeStaysUntyped() {
        let parser = QRParser("http://example.com")
        XCTAssertEqual(parser.destination, "http://example.com")
        XCTAssertNil(parser.destinationType)
    }
}

final class PaymentBuilderTests: XCTestCase {
    func testAddDestination() {
        let payment = PaymentBuilder()
            .addDestination("1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", type: .bitcoinAddress)
            .build()
        XCTAssertEqual(payment.destinations.count, 1)
        XCTAssertEqual(payment.destinations[0].value, "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        XCTAssertEqual(payment.destinations[0].type, .bitcoinAddress)
        XCTAssertNil(payment.destinations[0].id)
    }

    func testMetadataDescriptionTTLAndChild() {
        let payment = PaymentBuilder()
            .addDestination("addr", type: .bitcoinAddress)
            .setDescription("Test description")
            .addMetadata(key: "email", value: "test@example.com")
            .addMetadata(key: "name", value: "Alice")
            .setTTL(600)
            .setPlatformLogoURL("https://example.com/logo.png")
            .setBrand(name: "ChildBrand", logoURL: "https://child.com/logo.png")
            .build()
        XCTAssertEqual(payment.description, "Test description")
        XCTAssertTrue(payment.metadata?.contains("email") == true)
        XCTAssertTrue(payment.metadata?.contains("test@example.com") == true)
        XCTAssertTrue(payment.metadata?.contains("name") == true)
        XCTAssertEqual(payment.ttl, 600)
        XCTAssertEqual(payment.platformLogoURL, "https://example.com/logo.png")
        XCTAssertEqual(payment.brand?.name, "ChildBrand")
        XCTAssertEqual(payment.brand?.logoURL, "https://child.com/logo.png")
    }
}

final class WireFormatTests: XCTestCase {
    func testDestinationWireAlwaysSendsZkTrue() throws {
        let destination = Destination(
            value: "abc",
            isPrimary: true,
            type: .bitcoinAddress,
            id: "zk-1",
            encryptedDek: "dek",
            isEncrypted: false
        )
        let object = try jsonObject(WireCoding.encode(Payment(destinations: [destination])))
        let first = try XCTUnwrap((object["destinations"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["value"] as? String, "abc")
        XCTAssertEqual(first["primary"] as? Bool, true)
        XCTAssertEqual(first["zk"] as? Bool, true)
        XCTAssertEqual(first["type"] as? String, "bitcoin_address")
        XCTAssertEqual(first["zk_id"] as? String, "zk-1")
        XCTAssertEqual(first["encrypted_dek"] as? String, "dek")
        XCTAssertNil(first["is_encrypted"])
        XCTAssertNil(object["ttl"])
        XCTAssertNil(object["description"])
    }

    func testPaymentOmitsDescriptionParentAndPluginVersion() throws {
        let payment = Payment(
            description: "desc",
            destinations: [Destination(value: "abc")],
            createdAt: "2026-01-01T00:00:00Z",
            ttl: 600,
            metadata: "{}",
            platform: "Acme",
            platformLogoURL: "https://example.com/logo.png",
            parentPlatform: Platform(name: "Parent"),
            brand: Platform(name: "Child"),
            isMetadataDecrypted: true
        )
        let object = try jsonObject(WireCoding.encode(payment))
        XCTAssertEqual(object["ttl"] as? Int, 600)
        XCTAssertNil(object["description"])
        XCTAssertNil(object["btc_pay_server_plugin_version"])
        XCTAssertEqual((object["brand"] as? [String: Any])?["name"] as? String, "Child")
        XCTAssertNil(object["child_platform"])
        XCTAssertNil(object["parent_platform"])
        XCTAssertNil(object["is_metadata_decrypted"])
    }

    func testDecodeZkAndParentPlatform() throws {
        let encrypted = try WireCoding.decodePayment(Data(#"{"destinations":[{"value":"abc","zk":true,"zk_id":"ab12cd","type":"bolt12"}]}"#.utf8))
        XCTAssertTrue(encrypted.destinations[0].isEncrypted)
        XCTAssertEqual(encrypted.destinations[0].id, "ab12cd")
        XCTAssertNil(encrypted.destinations[0].type)

        let skipped = try WireCoding.decodePayment(Data(#"{"destinations":[{"value":"abc","zk":false}]}"#.utf8))
        XCTAssertFalse(skipped.destinations[0].isEncrypted)
        let missing = try WireCoding.decodePayment(Data(#"{"destinations":[{"value":"abc"}]}"#.utf8))
        XCTAssertFalse(missing.destinations[0].isEncrypted)

        let parent = try WireCoding.decodePayment(Data(#"{"destinations":[],"parent_platform":{"name":"Parent"}}"#.utf8))
        XCTAssertEqual(parent.parentPlatform?.name, "Parent")
    }

    func testUnsetEnvironmentUsesStagingAndEmptyKeyDoesNotOverride() {
        XCTAssertEqual(resolvedBaseURL(defaults: BrantaApiOptions(), override: nil), BrantaEnvironment.staging.url)
        var defaults = BrantaApiOptions(environment: .production, apiKey: "parent")
        defaults.hmacSecret = "parent-secret"
        var override = BrantaApiOptions(apiKey: "")
        override.hmacSecret = ""
        XCTAssertEqual(resolvedAPIKey(defaults: defaults, override: override), "parent")
        XCTAssertEqual(resolvedHMACSecret(defaults: defaults, override: override), "parent-secret")
        XCTAssertEqual(resolvedBaseURL(defaults: defaults, override: override), BrantaEnvironment.production.url)
        XCTAssertEqual(
            resolvedBaseURL(defaults: defaults, override: BrantaApiOptions(environment: .localhost)),
            BrantaEnvironment.localhost.url
        )
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
