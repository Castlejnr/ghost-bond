// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {SealedBondLauncher, BondConfig} from "src/devbond/SealedBondLauncher.sol";
import {SealedBondLauncherFactory} from "src/devbond/SealedBondLauncherFactory.sol";
import {SealedBondBurnList} from "src/devbond/SealedBondBurnList.sol";
import {SealedBondDesk} from "src/devbond/SealedBondDesk.sol";
import {SealedBondCalls} from "src/devbond/SealedBondCalls.sol";
import {Poseidon2Hasher} from "src/devbond/Poseidon2Hasher.sol";
import {IXGeneralVerifier} from "src/devbond/interfaces/IBondInterfaces.sol";
import {MockPortal, MockXVerifier, MockBondVerifier, MockTrigger, MockVault} from "test/devbond/mocks/Mocks.sol";
import {IPortalTypes} from "src/flap/IPortal.sol";

interface IERC20Lite {
    function balanceOf(address) external view returns (uint256);
}

/// @notice Local scenarios against a Portal stand-in. The attestation is a real EIP-712 signature made by
///         cli/mock.mjs with a local stand-in oracle key (not Flap's), so `earlyExit` is checked end to end.
contract SealedBondLauncherTest is Test {
    using stdJson for string;

    address constant XVERIFIER = 0x236C4AF8e0674fB22a139DDE4C2A518CBA819932;
    address constant GUARDIAN = address(0xC0FFEE);
    address constant POSTER = address(0x9057);
    bytes32 constant TYPEHASH = keccak256("XGeneralProof(uint128 tweetId,string xHandle,uint128 xId,string substring)");

    MockPortal portal;
    MockBondVerifier zk;
    MockTrigger trig;
    SealedBondLauncherFactory factory;
    SealedBondBurnList burnList;
    Poseidon2Hasher hasher;
    uint256 burnedRootVec;

    address creator; // from the vector: the commitment binds this address
    address alice = address(0xA11CE);
    address bob = address(0xB0B);

    bytes32 secret;
    uint256 commitment;
    uint256 xIdMax;
    uint256 repId;
    address ethosAttestor;
    address xChecker;
    bytes32 constant XCHECK_TYPEHASH = keccak256(
        "XCheck(address wallet,uint256 xId,bytes32 handleHash,uint32 followers,uint64 post1At,uint64 post10At,uint64 checkedAt)"
    );
    bytes32 constant XCHECK_DOMAIN = keccak256(
        abi.encode(
            keccak256("EIP712Domain(string name,string version,uint256 chainId)"),
            keccak256("Ghost Bond X check"),
            keccak256("1"),
            uint256(97)
        )
    );
    uint16 ethosMin;
    uint64 ethosTs;
    uint64 xsTs;
    uint128 j_burnTag;
    bytes32 j_accountHash;
    IXGeneralVerifier.XGeneralProof att;
    bytes sig;

    function setUp() public {
        vm.chainId(97);
        vm.warp(1_798_000_000); // Dec 2026
        string memory j = vm.readFile("test/devbond/vectors/mock-attestation.json");
        creator = j.readAddress(".creator");
        secret = j.readBytes32(".secret");
        commitment = uint256(j.readBytes32(".commitment"));
        xIdMax = vm.parseUint(j.readString(".xIdMax"));
        repId = uint256(j.readBytes32(".repId"));
        ethosAttestor = j.readAddress(".ethosAttestor");
        xChecker = j.readAddress(".xChecker");
        ethosMin = uint16(j.readUint(".ethosMinScore"));
        ethosTs = uint64(vm.parseUint(j.readString(".ethosTimestamp")));
        burnedRootVec = uint256(j.readBytes32(".burnedRoot"));
        xsTs = uint64(vm.parseUint(j.readString(".xSessionTimestamp")));
        j_burnTag = uint128(vm.parseUint(j.readString(".burnTag")));
        j_accountHash = j.readBytes32(".accountHash");
        hasher = new Poseidon2Hasher();
        att = IXGeneralVerifier.XGeneralProof({
            tweetId: uint128(vm.parseUint(j.readString(".attestation.tweetId"))),
            xHandle: j.readString(".attestation.xHandle"),
            xId: uint128(vm.parseUint(j.readString(".attestation.xId"))),
            substring: j.readString(".attestation.substring")
        });
        sig = j.readBytes(".signature");

        MockXVerifier xv = new MockXVerifier(j.readAddress(".oracle"));
        vm.etch(XVERIFIER, address(xv).code);
        assertEq(MockXVerifier(XVERIFIER).domainSeparator(), j.readBytes32(".domainSep"), "domain");

        portal = new MockPortal();
        zk = new MockBondVerifier();
        trig = new MockTrigger();
        factory = _factory(address(0xBEEF), address(trig));

        vm.deal(creator, 10 ether);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
    }

    function _factory(address ghost, address trigger_) internal returns (SealedBondLauncherFactory f) {
        burnList = new SealedBondBurnList(address(hasher));
        f = new SealedBondLauncherFactory(
            SealedBondLauncherFactory.Deps({
                hub: address(portal),
                guardian: GUARDIAN,
                bondVerifier: address(zk),
                xVerifier: XVERIFIER,
                attestDomain: MockXVerifier(XVERIFIER).domainSeparator(),
                attestTypeHash: TYPEHASH,
                ghostVaultFactory: ghost,
                triggerService: trigger_,
                ethosAttestor: ethosAttestor,
                burnList: address(burnList),
                xCheckSigner: xChecker,
                deskImpl: address(new SealedBondDesk()),
                callsImpl: address(new SealedBondCalls()),
                listPoster: POSTER
            })
        );
        burnList.bind(address(f));
    }

    function _cfg(bytes32 salt) internal pure returns (BondConfig memory c) {
        c.name = "Sealed Test";
        c.symbol = "SEAL";
        c.meta = "bafytestmeta";
        c.salt = salt;
        c.targetRaise = 2 ether;
        c.saleDuration = 3 days;
        c.bondBps = 1000; // 10%
        c.lockDuration = 30 days;
        c.slashBps = 3000; // 30%
        c.noteSize = 1000 ether;
        c.epochLength = 1 days;
        c.commitment = 0; // filled by _cfgBond
        c.voucherRewardBps = 1000; // 10% of the dev's bond to vouchers if kept
        c.vaultTaxBps = 7000; // the dev's split: 70% private vault, 30% Flap dividends
        c.buyTaxBps = 300;
        c.sellTaxBps = 500;
        c.taxDuration = 30 days;
        c.proof = "ok";
    }

    function _cfgBond(bytes32 salt) internal view returns (BondConfig memory c) {
        c = _cfg(salt);
        c.commitment = commitment;
        c.xIdMax = xIdMax;
        c.repId = repId;
        c.burnedRoot = burnList.root();
        c.revealOnBreak = revealNext;
        if (taxNext != 0) c.vaultTaxBps = taxNext;
        c.devTaxBps = devTaxNext;
        c.burnTaxBps = burnNext;
        c.lpTaxBps = lpNext;
        c.devShareHeld = heldNext;
        c.callerPotBps = potNext;
    }

    bool revealNext;
    uint16 taxNext;
    uint16 devTaxNext;
    uint16 burnNext;
    uint16 lpNext;
    bool heldNext;
    uint16 potNext;

    function _tag(uint128 xId) internal pure returns (uint128) {
        return uint128(uint256(keccak256(abi.encodePacked(xId, bytes1(0xb0)))) >> 136);
    }

    function _newLauncher(SealedBondLauncherFactory f, bytes32 salt, uint256 stake) internal returns (SealedBondLauncher l) {
        _expect(commitment, xIdMax);
        uint256 value = f.quoteCreationFee() + stake;
        vm.startPrank(creator);
        l = SealedBondLauncher(payable(portal.newLauncher{value: value}(address(f), abi.encode(_cfgBond(salt)))));
        vm.stopPrank();
    }

    function _expect(uint256 c, uint256 max) internal {
        bytes32[] memory pi = new bytes32[](18);
        bytes32 d = MockXVerifier(XVERIFIER).domainSeparator();
        pi[0] = bytes32(c);
        pi[1] = bytes32(uint256(uint160(creator)));
        pi[2] = bytes32(uint256(d) >> 128);
        pi[3] = bytes32(uint256(d) & type(uint128).max);
        pi[4] = bytes32(uint256(TYPEHASH) >> 128);
        pi[5] = bytes32(uint256(TYPEHASH) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(MockXVerifier(XVERIFIER).oracleKey())));
        pi[7] = bytes32(max);
        pi[8] = bytes32(repId);
        pi[13] = bytes32(burnList.root());
        zk.setExpected(pi);
    }

    function _expectEthos(uint16 minScore, uint64 ts) internal {
        bytes32[] memory pi = new bytes32[](18);
        bytes32 d = MockXVerifier(XVERIFIER).domainSeparator();
        pi[0] = bytes32(commitment);
        pi[1] = bytes32(uint256(uint160(creator)));
        pi[2] = bytes32(uint256(d) >> 128);
        pi[3] = bytes32(uint256(d) & type(uint128).max);
        pi[4] = bytes32(uint256(TYPEHASH) >> 128);
        pi[5] = bytes32(uint256(TYPEHASH) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(MockXVerifier(XVERIFIER).oracleKey())));
        pi[7] = bytes32(xIdMax);
        pi[8] = bytes32(repId);
        pi[9] = bytes32(uint256(1));
        pi[10] = bytes32(uint256(minScore));
        pi[11] = bytes32(uint256(uint160(ethosAttestor)));
        pi[12] = bytes32(uint256(ts));
        pi[13] = bytes32(burnList.root());
        zk.setExpected(pi);
    }

    function _bonded(uint256 stake) internal returns (SealedBondLauncher l) {
        l = _newLauncher(factory, keccak256("s1"), stake);
    }

    function _launched(uint256 stake) internal returns (SealedBondLauncher l) {
        l = _bonded(stake);
        vm.startPrank(alice);
        l.contribute{value: 1.5 ether}();
        vm.stopPrank();
        vm.startPrank(bob);
        l.contribute{value: 0.5 ether}();
        vm.stopPrank();
    }

    function _exit(SealedBondLauncher l, string memory handle, bytes32 sec) internal {
        // every exit here runs against an empty burned list, so the low leaf is the sentinel at index 0
        // (no external call here: tests put vm.expectRevert right before _exit)
        l.earlyExit(handle, att.xId, sec, 0, 0, 0);
    }

    function _split(bytes memory sg) internal pure returns (bytes32 r, bytes32 s_, uint8 v) {
        assembly {
            r := mload(add(sg, 32))
            s_ := mload(add(sg, 64))
            v := byte(0, mload(add(sg, 96)))
        }
    }

    // ── creation ────────────────────────────────────────────────────────────

    function test_create_checksBondAndLocksSalt() public {
        SealedBondLauncher l = _newLauncher(factory, keccak256("s1"), 0.5 ether);
        assertEq(portal.saltLocker(keccak256("s1")), address(l));
        assertEq(l.creator(), creator);
        assertEq(uint256(l.phase()), 0);
        assertEq(l.stake(), 0.5 ether);
        assertEq(l.commitment(), commitment);
        assertEq(l.saleDeadline(), block.timestamp + 3 days);

        uint256 fee = factory.quoteCreationFee();
        BondConfig memory c = _cfgBond(keccak256("s2"));
        vm.startPrank(creator);
        c.bondBps = 5000;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "bondBps"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.bondBps = 1000;
        c.slashBps = 9000;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "slashBps"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.slashBps = 3000;
        // no valid bond, no Launcher
        c.proof = "bad";
        vm.expectRevert(SealedBondLauncher.BadBondProof.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.proof = "ok";
        c.commitment = commitment + 1;
        vm.expectRevert(SealedBondLauncher.BadBondProof.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.commitment = commitment;
        // fees must be covered
        vm.expectRevert(SealedBondLauncher.InvalidConfig.selector);
        portal.newLauncher{value: fee - 1}(address(factory), abi.encode(c));
        vm.stopPrank();

        // someone else cannot reuse this dev's proof: the creator is a public input
        vm.deal(alice, 1 ether);
        vm.startPrank(alice);
        vm.expectRevert(SealedBondLauncher.BadBondProof.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    function test_create_accountTooNew() public {
        // an account-age bound newer than 30 days is refused
        SealedBondLauncher l = _newLauncher(factory, keccak256("s1"), 0);
        uint256 tooNew = l.maxXIdForMinAge() + 1;
        BondConfig memory c = _cfgBond(keccak256("s3"));
        c.xIdMax = tooNew;
        _expect(commitment, tooNew);
        uint256 fee = factory.quoteCreationFee();
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.AccountTooNew.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    function test_factory_onlyHub() public {
        vm.expectRevert();
        factory.newLauncher(creator, abi.encode(_cfg(keccak256("x"))));
    }

    function test_factory_guardianUpgradeOnly() public {
        address impl = address(new SealedBondLauncher());
        vm.expectRevert();
        factory.upgradeVaultImplementation(impl);
        vm.startPrank(GUARDIAN);
        factory.upgradeVaultImplementation(impl);
        vm.stopPrank();
        assertEq(factory.beaconImplementation(), impl);
    }

    // ── bond ────────────────────────────────────────────────────────────────

    function test_commitment_matchesCli() public {
        SealedBondLauncher l = _newLauncher(factory, keccak256("s1"), 0);
        assertEq(l.commitmentOf(secret, att.xId, creator, att.xHandle), commitment);
        // the bond code is 8 plain words, no label to search for
        assertEq(att.substring, "bullet merge visa power pig bunker trim drill");
    }

    // ── launch ──────────────────────────────────────────────────────────────

    function test_launch_devChoosesTaxSplit() public {
        // 40% private vault, 60% Flap dividends
        taxNext = 4000;
        SealedBondLauncher l = _launched(1 ether);
        assertEq(l.vaultTaxBps(), 4000);
        assertEq(l.dividendTaxBps(), 6000);
        assertEq(portal.lastFeeCount(), 2);
        assertEq(portal.lastFeeType(), uint8(IPortalTypes.FeeSlotType.VAULT));
        assertEq(portal.lastFeeBps(), 4000);
        assertEq(portal.lastFee2Type(), uint8(IPortalTypes.FeeSlotType.DIVIDEND));
        assertEq(portal.lastFee2Bps(), 6000);
    }

    function test_launch_allTaxToThePrivateVault() public {
        // 100% private: no Flap dividend slot at all
        taxNext = 10_000;
        SealedBondLauncher l = _launched(1 ether);
        assertEq(l.dividendTaxBps(), 0);
        assertEq(portal.lastFeeCount(), 1);
        assertEq(portal.lastFeeType(), uint8(IPortalTypes.FeeSlotType.VAULT));
        assertEq(portal.lastFeeBps(), 10_000);
    }

    function test_create_taxSplitLimits() public {
        uint256 fee = factory.quoteCreationFee();
        BondConfig memory c = _cfgBond(keccak256("s9"));
        vm.startPrank(creator);
        c.vaultTaxBps = 2999;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "vaultTaxBps"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.vaultTaxBps = 10_001;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "taxSplit"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    function test_launch_splitsSupplyAndSchedulesTrigger() public {
        SealedBondLauncher l = _launched(1 ether);
        assertEq(uint256(l.phase()), 1);
        address token = l.token();
        assertEq(IERC20Lite(token).balanceOf(address(l)), l.DISTRIBUTED_TOKEN() - l.bondTokens());
        assertEq(IERC20Lite(token).balanceOf(l.desk()), 100_000 ether, "the bond waits in the desk");
        assertEq(l.bondTokens(), 100_000 ether);
        assertEq(l.backerPool(), 400_000 ether);
        assertEq(l.unlockAt(), block.timestamp + 30 days);
        assertEq(l.triggerRequestId(), 1);
        assertEq(trig.after_(1), l.unlockAt());
        // tax: 70% to the Ghost vault factory's VAULT slot, 30% to Flap's own BNB holder dividends
        assertEq(portal.lastFeeCount(), 2);
        assertEq(portal.lastFeeType(), uint8(IPortalTypes.FeeSlotType.VAULT));
        assertEq(portal.lastFeeBps(), 7_000);
        assertEq(portal.lastFee2Type(), uint8(IPortalTypes.FeeSlotType.DIVIDEND));
        assertEq(portal.lastFee2Bps(), 3_000);
        IPortalTypes.FeeConfigDividend memory fd = abi.decode(portal.lastFee2Config(), (IPortalTypes.FeeConfigDividend));
        assertEq(fd.dividendToken, address(0), "dividends paid in the quote token (BNB)");
        // Flap requires the share floor within 0.001%..0.1% of supply
        assertGe(fd.minimumShareBalance, l.TOTAL_SUPPLY() / 100_000);
        assertLe(fd.minimumShareBalance, l.TOTAL_SUPPLY() / 1_000);
        IPortalTypes.FeeConfigVault memory fv = abi.decode(portal.lastFeeConfig(), (IPortalTypes.FeeConfigVault));
        assertEq(fv.vaultFactory, address(0xBEEF));
        assertEq(fv.vaultData.length, 64, "no dev share: the vault's usual data");
        (uint256 ns, uint256 el) = abi.decode(fv.vaultData, (uint256, uint256));
        assertEq(ns, 1000 ether);
        assertEq(el, 1 days);
        assertEq(portal.lastTaxDuration(), 30 days);
        assertEq(portal.lastBuyTax(), 300);
        assertEq(portal.lastSellTax(), 500);
    }

    function test_backersClaimProRata() public {
        SealedBondLauncher l = _launched(0);
        vm.startPrank(alice);
        l.claim();
        vm.stopPrank();
        assertEq(IERC20Lite(l.token()).balanceOf(alice), 300_000 ether);
        vm.startPrank(alice);
        vm.expectRevert(SealedBondLauncher.NothingToClaim.selector);
        l.claim();
        vm.stopPrank();
    }

    function test_targetExceededAndDeadline() public {
        SealedBondLauncher l = _bonded(0);
        vm.startPrank(alice);
        vm.expectRevert(SealedBondLauncher.TargetExceeded.selector);
        l.contribute{value: 3 ether}();
        vm.warp(block.timestamp + 3 days);
        vm.expectRevert(SealedBondLauncher.SaleClosed.selector);
        l.contribute{value: 1 ether}();
        vm.stopPrank();
    }

    function test_failedRaise_refundsBackersAndStake() public {
        SealedBondLauncher l = _bonded(1 ether);
        vm.startPrank(alice);
        l.contribute{value: 1 ether}();
        vm.stopPrank();
        vm.warp(block.timestamp + 3 days);
        uint256 a0 = alice.balance;
        vm.startPrank(alice);
        l.refund();
        vm.stopPrank();
        assertEq(alice.balance - a0, 1 ether);
        uint256 c0 = creator.balance;
        vm.startPrank(creator);
        l.refund();
        vm.stopPrank();
        assertEq(creator.balance - c0, 1 ether + trig.fee());
        assertEq(uint256(l.phase()), 4);
    }

    // ── 4a. kept ────────────────────────────────────────────────────────────

    function test_kept_viaTrigger_neverReveals() public {
        SealedBondLauncher l = _launched(1 ether);
        vm.expectRevert(SealedBondLauncher.TooEarly.selector);
        l.settle();
        vm.warp(l.unlockAt());
        uint256 c0 = creator.balance;
        uint256 g = gasleft();
        trig.fire(1);
        emit log_named_uint("gas: release through the Trigger callback", g - gasleft());
        assertLt(g - gasleft(), 1_000_000, "under the 2,000,000 Trigger callback cap with room to spare");
        assertEq(uint256(l.phase()), 2);
        assertEq(IERC20Lite(l.token()).balanceOf(creator), 100_000 ether);
        assertEq(creator.balance - c0, 1 ether);
        assertEq(bytes(l.revealedHandle()).length, 0);
        // too late to exit early now
        vm.startPrank(creator);
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncher.WrongPhase.selector, SealedBondLauncher.Phase.KEPT));
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
    }

    function test_trigger_onlyService() public {
        SealedBondLauncher l = _launched(0);
        vm.expectRevert(SealedBondLauncher.NotTrigger.selector);
        l.trigger(1);
    }

    // ── 4b. broken ──────────────────────────────────────────────────────────

    function test_earlyExit_revealsAndSellsWithPenalty() public {
        SealedBondLauncher l = _launched(1 ether);
        address vault = l.vault();
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        uint256 c0 = creator.balance;
        vm.startPrank(creator);
        l.earlyExit(att.xHandle, att.xId, secret, 0, 50_000 ether, 0);
        vm.stopPrank();
        assertEq(uint256(l.phase()), 3);
        assertEq(l.revealedHandle(), "flapdev_test");
        assertEq(l.revealedXId(), att.xId);
        assertTrue(l.isBroken());
        assertTrue(d.broken());
        uint256 proceeds = d.earlyProceeds();
        assertGt(proceeds, 0);
        // nobody vouched: the 30% penalty goes to the vault with the stake; the dev gets 70% of the sale
        assertEq(creator.balance - c0, proceeds - (proceeds * 3000) / 10_000);
        assertEq(MockVault(payable(vault)).received(), 1 ether + (proceeds * 3000) / 10_000);
        assertEq(IERC20Lite(l.token()).balanceOf(creator), 0, "the dev never holds the bonded tokens early");
        assertEq(l.backerPool(), 400_000 ether, "backers' share unchanged");
        // more sales before the unlock date take the same cut
        vm.startPrank(creator);
        d.sellEarly(10_000 ether, 0);
        vm.stopPrank();
        assertEq(d.earlySold(), 60_000 ether);
        // after the unlock date the rest is released with no penalty
        vm.startPrank(creator);
        vm.expectRevert(SealedBondDesk.TooEarly.selector);
        d.releaseBroken();
        vm.warp(l.unlockAt());
        vm.expectRevert(SealedBondDesk.TooLate.selector);
        d.sellEarly(1 ether, 0);
        d.releaseBroken();
        vm.stopPrank();
        assertEq(IERC20Lite(l.token()).balanceOf(creator), 40_000 ether);
    }

    function test_earlyExit_penaltyPaysVouchers() public {
        SealedBondLauncher l = _bonded(1 ether);
        address carol = address(0xCA201);
        vm.deal(carol, 5 ether);
        vm.startPrank(carol);
        l.vouch{value: 3 ether}();
        vm.stopPrank();
        vm.startPrank(bob);
        l.vouch{value: 1 ether}();
        vm.stopPrank();
        vm.startPrank(alice);
        l.contribute{value: 2 ether}();
        vm.stopPrank();
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        address vault = l.vault();
        vm.startPrank(creator);
        l.earlyExit(att.xHandle, att.xId, secret, 0, 40_000 ether, 0);
        vm.stopPrank();
        uint256 pen = (d.earlyProceeds() * 3000) / 10_000;
        // vouchers' own BNB and the stake go to the vault; the penalty goes to vouchers 3 : 1
        assertEq(MockVault(payable(vault)).received(), 5 ether);
        assertEq(d.voucherPenaltyTotal(), pen);
        assertEq(d.penaltyOf(carol), (pen * 3) / 4);
        uint256 c0 = carol.balance;
        vm.startPrank(carol);
        d.claimPenalty();
        vm.expectRevert(SealedBondDesk.NothingToClaim.selector);
        d.claimPenalty();
        vm.stopPrank();
        assertEq(carol.balance - c0, (pen * 3) / 4);
        vm.startPrank(alice);
        vm.expectRevert(SealedBondDesk.NothingToClaim.selector);
        d.claimPenalty(); // a backer, not a voucher
        vm.stopPrank();
    }

    function test_earlyExit_rejectsWrongOpenings() public {
        SealedBondLauncher l = _launched(0);
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.WrongSecret.selector);
        _exit(l, att.xHandle, bytes32(uint256(secret) ^ 1));

        vm.expectRevert(SealedBondLauncher.WrongSecret.selector);
        _exit(l, "someoneelse", secret);
        vm.stopPrank();

        vm.startPrank(alice);
        vm.expectRevert(SealedBondLauncher.NotCreator.selector);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();

        vm.warp(l.unlockAt());
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.TooLate.selector);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
    }

    function test_earlyExit_vaultRefusesStake_goesToBackers() public {
        SealedBondLauncher l = _launched(1 ether);
        vm.etch(l.vault(), hex"fe"); // vault that reverts on receive
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        assertEq(l.backerBnbPool(), 1 ether);
        uint256 a0 = alice.balance;
        vm.startPrank(alice);
        l.claim();
        vm.stopPrank();
        assertEq(alice.balance - a0, 0.75 ether);
    }

    function test_noTrigger_manualSettle() public {
        SealedBondLauncherFactory f = _factory(address(0), address(0));
        SealedBondLauncher l = _newLauncher(f, keccak256("s9"), 0);
        vm.startPrank(alice);
        l.contribute{value: 2 ether}();
        vm.stopPrank();
        assertEq(portal.lastFeeType(), uint8(IPortalTypes.FeeSlotType.DEFLATION));
        vm.warp(l.unlockAt());
        l.settle();
        assertEq(uint256(l.phase()), 2);
    }

    // ── vouches ─────────────────────────────────────────────────────────────

    function test_vouch_returnedWhenKept() public {
        SealedBondLauncher l = _bonded(1 ether);
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.CreatorCannotVouch.selector);
        l.vouch{value: 1 ether}();
        vm.stopPrank();
        address carol = address(0xCA201);
        vm.deal(carol, 5 ether);
        vm.startPrank(carol);
        l.vouch{value: 2 ether}();
        vm.stopPrank();
        assertEq(l.vouched(), 2 ether);
        assertEq(l.voucherCount(), 1);
        assertEq(l.bnbAtRisk(), 3 ether);

        vm.startPrank(bob);
        l.vouch{value: 0.5 ether}();
        vm.stopPrank();
        assertEq(l.voucherCount(), 2);
        vm.startPrank(alice);
        l.contribute{value: 2 ether}();
        vm.expectRevert(SealedBondLauncher.VouchClosed.selector);
        l.vouch{value: 0.5 ether}(); // closed once the raise fills: every voucher carries the whole lock
        vm.stopPrank();

        vm.startPrank(carol);
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncher.WrongPhase.selector, SealedBondLauncher.Phase.LAUNCHED));
        l.withdrawVouch(); // locked while the bond runs
        vm.stopPrank();

        // reward promised: 10% of the dev's 100k bonded tokens, split 2 : 0.5
        assertEq(l.voucherRewardOf(carol), 8_000 ether);
        vm.warp(l.unlockAt());
        l.settle();
        assertEq(IERC20Lite(l.token()).balanceOf(creator), 90_000 ether, "dev keeps 90%");
        uint256 c0 = carol.balance;
        vm.startPrank(carol);
        l.withdrawVouch();
        vm.expectRevert(SealedBondLauncher.NothingToWithdraw.selector);
        l.withdrawVouch();
        vm.stopPrank();
        assertEq(carol.balance - c0, 2 ether);
        assertEq(IERC20Lite(l.token()).balanceOf(carol), 8_000 ether, "voucher reward");
        vm.startPrank(bob);
        l.withdrawVouch();
        vm.stopPrank();
        assertEq(IERC20Lite(l.token()).balanceOf(bob), 2_000 ether);
        assertEq(l.bnbAtRisk(), 0);
    }

    function test_vouch_lostToHoldersWhenBroken() public {
        SealedBondLauncher l = _bonded(1 ether);
        address carol = address(0xCA201);
        vm.deal(carol, 5 ether);
        vm.startPrank(carol);
        l.vouch{value: 2 ether}();
        vm.stopPrank();
        vm.startPrank(alice);
        l.contribute{value: 2 ether}();
        vm.stopPrank();
        address vault = l.vault();
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        assertEq(MockVault(payable(vault)).received(), 3 ether);
        vm.startPrank(carol);
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncher.WrongPhase.selector, SealedBondLauncher.Phase.BROKEN));
        l.withdrawVouch();
        vm.stopPrank();
        assertEq(IERC20Lite(l.token()).balanceOf(carol), 0, "no reward on a broken bond");
        SealedBondLauncherFactory.Reputation memory r = factory.reputationOf(repId);
        assertEq(r.broken, 1);
        assertEq(r.vouchedLost, 2 ether);
        assertEq(factory.tierOf(repId), factory.TIER_BURNED());
    }

    function test_vouch_returnedWhenRaiseMissed() public {
        SealedBondLauncher l = _bonded(0);
        vm.startPrank(alice);
        l.vouch{value: 1 ether}();
        vm.stopPrank();
        vm.warp(block.timestamp + 3 days);
        vm.startPrank(bob);
        vm.expectRevert(SealedBondLauncher.VouchClosed.selector);
        l.vouch{value: 1 ether}();
        vm.stopPrank();
        uint256 a0 = alice.balance;
        vm.startPrank(alice);
        l.withdrawVouch();
        vm.stopPrank();
        assertEq(alice.balance - a0, 1 ether);
        assertEq(uint256(l.phase()), 4);
    }

    // ── track record ────────────────────────────────────────────────────────

    function _keptRound(bytes32 salt, uint256 stake, uint256 vouchAmt) internal {
        SealedBondLauncher l = _newLauncher(factory, salt, stake);
        if (vouchAmt > 0) {
            vm.startPrank(bob);
            l.vouch{value: vouchAmt}();
            vm.stopPrank();
        }
        // keep the clock moving forward between rounds
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        l.contribute{value: 2 ether}();
        vm.stopPrank();
        vm.warp(l.unlockAt());
        l.settle();
    }

    function test_reputation_buildsAcrossLaunches() public {
        assertEq(factory.tierOf(repId), factory.TIER_NEW());
        vm.deal(creator, 100 ether);
        vm.deal(bob, 100 ether);
        _keptRound(keccak256("r1"), 1 ether, 0.5 ether); // 1 BNB x 30 days = 30 BNB-days
        SealedBondLauncherFactory.Reputation memory r = factory.reputationOf(repId);
        assertEq(r.launches, 1);
        assertEq(r.kept, 1);
        assertEq(r.active, 0);
        assertEq(r.bnbDaysKept, 30 ether);
        assertEq(r.vouchedKept, 0.5 ether);
        assertEq(factory.tierOf(repId), factory.TIER_PROVEN());

        _keptRound(keccak256("r2"), 1 ether, 0);
        assertEq(factory.tierOf(repId), factory.TIER_PROVEN());
        _keptRound(keccak256("r3"), 1 ether, 0);
        // 3 kept and 90 BNB-days, but none with the X account itself on the line: not Trusted yet
        assertEq(factory.tierOf(repId), factory.TIER_PROVEN());
        revealNext = true;
        _keptRound(keccak256("r3b"), 1 ether, 0);
        revealNext = false;
        assertEq(factory.reputationOf(repId).keptOnTheLine, 1);
        assertEq(factory.tierOf(repId), factory.TIER_TRUSTED());

        // packed view the launch page reads
        SealedBondLauncher l = _newLauncher(factory, keccak256("r4"), 0);
        uint256 p = l.reputation();
        assertEq(p & 0xff, factory.TIER_TRUSTED());
        assertEq((p >> 8) & 0xffffffff, 4); // launches (this one hasn't launched yet)
        assertEq((p >> 40) & 0xffffffff, 4); // kept
        assertEq((p >> 72) & 0xffffffff, 0); // broken
        assertEq((p >> 136) & type(uint48).max, 120_000); // 120 BNB-days, in milli
        assertEq((p >> 184) & type(uint56).max, 500); // 0.5 BNB vouched and returned, in milli
        assertEq(p >> 240, 1); // kept with the account on the line

        uint256 t = l.timeline();
        assertEq(t & 0xff, 0);
        assertEq((t >> 8) & type(uint64).max, l.saleDeadline());
    }

    function test_reputation_tinyBondsDontCount() public {
        // zero stake held for 30 days: kept, but no weight, so still New
        _keptRound(keccak256("t1"), 0, 0);
        assertEq(factory.reputationOf(repId).kept, 1);
        assertEq(factory.tierOf(repId), factory.TIER_NEW());
    }

    function test_reputation_onlyLaunchersWrite() public {
        vm.expectRevert(SealedBondLauncherFactory.NotLauncher.selector);
        factory.recordKept(repId, 100 ether, 365 days, 0, true, false);
        vm.expectRevert(SealedBondLauncherFactory.NotLauncher.selector);
        factory.newDesks();
        vm.expectRevert(SealedBondLauncherFactory.NotLauncher.selector);
        factory.recordLaunch(repId, 0);
    }

    function test_reputation_repIdIsAPublicInput() public {
        // a proof made for one repId cannot post under another
        BondConfig memory c = _cfgBond(keccak256("p1"));
        c.repId = repId + 1;
        _expect(commitment, xIdMax);
        uint256 fee = factory.quoteCreationFee();
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.BadBondProof.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    // ── Ethos score ─────────────────────────────────────────────────────────

    function test_ethos_scoreFloorProvedAndShown() public {
        BondConfig memory c = _cfgBond(keccak256("e1"));
        c.ethosMinScore = ethosMin;
        c.ethosTimestamp = ethosTs;
        _expectEthos(ethosMin, ethosTs);
        uint256 fee = factory.quoteCreationFee();
        vm.startPrank(creator);
        SealedBondLauncher l = SealedBondLauncher(payable(portal.newLauncher{value: fee}(address(factory), abi.encode(c))));
        vm.stopPrank();
        assertEq(l.ethosMinScore(), 1600);
        assertEq((l.timeline() >> 136) & 0xffff, 1600);

        // claiming a higher floor than the proof shows fails
        c.salt = keccak256("e2");
        c.ethosMinScore = 2000;
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.BadBondProof.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    function test_ethos_staleOrMissingAttestor() public {
        BondConfig memory c = _cfgBond(keccak256("e3"));
        c.ethosMinScore = ethosMin;
        c.ethosTimestamp = ethosTs;
        _expectEthos(ethosMin, ethosTs);
        uint256 fee = factory.quoteCreationFee();
        vm.warp(uint256(ethosTs) / 1000 + 31 days);
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.EthosAttestationStale.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();

        vm.warp(1_798_000_000);
        address keep = ethosAttestor;
        ethosAttestor = address(0);
        SealedBondLauncherFactory f = _factory(address(0xBEEF), address(trig));
        ethosAttestor = keep;
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.EthosUnavailable.selector);
        portal.newLauncher{value: fee}(address(f), abi.encode(c));
        // a timestamp without a score floor is refused
        c.ethosMinScore = 0;
        vm.expectRevert(SealedBondLauncher.InvalidConfig.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.ethosMinScore = 2801;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "ethosMinScore"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    // ── burned list ─────────────────────────────────────────────────────────

    function test_burnList_emptyRootMatchesCircuit() public view {
        // Poseidon2 on-chain (vendored Yul) and in the circuit agree
        assertEq(burnList.root(), burnedRootVec);
        assertTrue(burnList.isKnownRoot(burnedRootVec));
    }

    function test_burnList_brokenBondBurnsAccount_andBlocksAFreshRecord() public {
        SealedBondLauncher l = _launched(0);
        uint256 rootBefore = burnList.root();
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        (, bool listed) = burnList.findLow(_tag(att.xId));
        assertTrue(listed, "revealed account is on the burned list");
        assertTrue(burnList.root() != rootBefore);
        assertEq(burnList.count(), 2);
        // a proof made before the burn (old root) is still accepted for a while; a made-up root is not
        assertTrue(burnList.isKnownRoot(rootBefore));
        BondConfig memory c = _cfgBond(keccak256("b2"));
        c.burnedRoot = 12345;
        uint256 fee = factory.quoteCreationFee();
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.UnknownBurnedRoot.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
        // the non-membership witness for the burned account no longer exists: its low leaf is itself
        (bool l2, uint32 lowIndex,,,) = burnList.witness(_tag(att.xId));
        assertTrue(l2);
        assertEq(lowIndex, 1);
    }

    function test_burnList_sortedInsertsAndAccess() public {
        vm.expectRevert(SealedBondBurnList.NotFactory.selector);
        burnList.burn(5, 0);
        vm.startPrank(address(factory));
        burnList.burn(500, 0);
        burnList.burn(100, 0);
        (uint32 low,) = burnList.findLow(300);
        assertEq(low, 2); // 100
        burnList.burn(300, low);
        vm.expectRevert(SealedBondBurnList.BadLowLeaf.selector);
        burnList.burn(200, 0); // 0 -> 100 skips past 200
        assertFalse(burnList.burn(300, 3)); // already listed
        vm.stopPrank();
        (uint128 v0, uint32 n0, uint128 nv0) = burnList.leaves(0);
        assertEq(v0, 0);
        assertEq(nv0, 100);
        assertEq(n0, 2);
        vm.expectRevert(SealedBondBurnList.AlreadyBound.selector);
        burnList.bind(address(this));
    }

    // ── the dev's choice: reveal on break, or a sealed break ────────────────

    function test_sealedExit_namesNobody_butCostsTheSame() public {
        SealedBondLauncher l = _launched(1 ether);
        address vault = l.vault();
        bytes32 ah = keccak256(abi.encodePacked(att.xId, keccak256(bytes(att.xHandle))));
        assertEq(ah, j_accountHash, "account hash matches the CLI");
        assertEq(_tag(att.xId), j_burnTag, "burn tag matches the CLI");
        vm.prank(alice);
        vm.expectRevert(SealedBondLauncher.NotCreator.selector);
        l.earlyExitSealed(0, 0);
        vm.prank(creator);
        l.earlyExitSealed(0, 0); // carries no account data at all
        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncher.WrongPhase.selector, SealedBondLauncher.Phase.BROKEN));
        l.earlyExitSealed(0, 0);
        assertTrue(l.isBroken());
        assertEq(l.revealedXId(), 0, "nothing named");
        assertEq(bytes(l.revealedHandle()).length, 0);
        assertEq(MockVault(payable(vault)).received(), 1 ether, "stake to holders all the same");
        assertEq(factory.tierOf(repId), factory.TIER_BURNED(), "sealed record shows Broken");
        (, bool listed) = burnList.findLow(_tag(att.xId));
        assertFalse(listed, "nothing to check a suspected account against");
        assertEq(burnList.count(), 1, "burned list untouched");
    }

    function test_revealOnBreak_mustNameTheAccount() public {
        revealNext = true;
        SealedBondLauncher l = _launched(1 ether);
        revealNext = false;
        assertTrue(l.revealOnBreak());
        assertEq((l.timeline() >> 176) & 1, 1);
        vm.startPrank(creator);
        vm.expectRevert(SealedBondLauncher.RevealPromised.selector);
        l.earlyExitSealed(0, 0);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        assertEq(l.revealedXId(), att.xId);
    }

    // ── no-post X proof (Reclaim X session) ──────────────────────────────────

    function test_noPost_xSessionProof() public {
        BondConfig memory c = _cfgBond(keccak256("np1"));
        c.xSource = 1;
        c.xTimestamp = xsTs;
        bytes32[] memory pi = new bytes32[](18);
        pi[0] = bytes32(commitment);
        pi[1] = bytes32(uint256(uint160(creator)));
        pi[2] = bytes32(uint256(XCHECK_DOMAIN) >> 128);
        pi[3] = bytes32(uint256(XCHECK_DOMAIN) & type(uint128).max);
        pi[4] = bytes32(uint256(XCHECK_TYPEHASH) >> 128);
        pi[5] = bytes32(uint256(XCHECK_TYPEHASH) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(xChecker)));
        pi[7] = bytes32(xIdMax);
        pi[8] = bytes32(repId);
        pi[13] = bytes32(burnList.root());
        pi[14] = bytes32(uint256(1));
        pi[15] = bytes32(uint256(xsTs));
        zk.setExpected(pi);
        uint256 fee = factory.quoteCreationFee();
        vm.startPrank(creator);
        SealedBondLauncher l = SealedBondLauncher(payable(portal.newLauncher{value: fee}(address(factory), abi.encode(c))));
        assertEq(l.xSource(), 1);
        assertEq((l.timeline() >> 168) & 0xff, 1);
        // a timestamp on a post-based bond, or an unknown source, is refused
        c.salt = keccak256("np2");
        c.xSource = 0;
        vm.expectRevert(SealedBondLauncher.InvalidConfig.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.xSource = 2;
        vm.expectRevert(SealedBondLauncher.InvalidConfig.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        // a stale session proof is refused
        c.xSource = 1;
        vm.warp(uint256(xsTs) / 1000 + 31 days);
        vm.expectRevert(SealedBondLauncher.EthosAttestationStale.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    // ── account floors and the bond tier ────────────────────────────────────

    function _noPostLauncher(bytes32 salt, uint32 fl, uint32 po, uint256 stake, uint64 lock, bool reveal)
        internal
        returns (SealedBondLauncher l)
    {
        BondConfig memory c = _cfgBond(salt);
        c.xSource = 1;
        c.xTimestamp = xsTs;
        c.minFollowers = fl;
        c.minPosts = po;
        c.lockDuration = lock;
        c.revealOnBreak = reveal;
        bytes32[] memory pi = new bytes32[](18);
        pi[0] = bytes32(commitment);
        pi[1] = bytes32(uint256(uint160(creator)));
        pi[2] = bytes32(uint256(XCHECK_DOMAIN) >> 128);
        pi[3] = bytes32(uint256(XCHECK_DOMAIN) & type(uint128).max);
        pi[4] = bytes32(uint256(XCHECK_TYPEHASH) >> 128);
        pi[5] = bytes32(uint256(XCHECK_TYPEHASH) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(xChecker)));
        pi[7] = bytes32(xIdMax);
        pi[8] = bytes32(repId);
        pi[13] = bytes32(burnList.root());
        pi[14] = bytes32(uint256(1));
        pi[15] = bytes32(uint256(xsTs));
        pi[16] = bytes32(uint256(fl));
        pi[17] = bytes32(uint256(po));
        zk.setExpected(pi);
        uint256 v = factory.quoteCreationFee() + stake;
        vm.deal(creator, creator.balance + v);
        vm.startPrank(creator);
        l = SealedBondLauncher(payable(portal.newLauncher{value: v}(address(factory), abi.encode(c))));
        vm.stopPrank();
    }

    function test_accountFloors_shownAndPacked() public {
        SealedBondLauncher l = _noPostLauncher(keccak256("af1"), 1000, 10, 1 ether, 30 days, false);
        assertEq(l.minFollowers(), 1000);
        assertEq(l.minPosts(), 10);
        uint256 t = l.timeline();
        assertEq((t >> 179) & type(uint32).max, 1000);
        assertEq((t >> 211) & type(uint16).max, 10);
        assertEq(l.checkedAt(), xsTs / 1000, "checked when Reclaim attested");
        assertEq((t >> 227), (uint256(xsTs) / 1000 - 1_704_067_200) / 1 days);
        // floors can't be claimed on the post path, which can't see the counts
        BondConfig memory c = _cfgBond(keccak256("af2"));
        c.minFollowers = 10;
        uint256 fee = factory.quoteCreationFee();
        vm.prank(creator);
        vm.expectRevert(SealedBondLauncher.InvalidConfig.selector);
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
    }

    function test_bondTier_everyRuleMustPass() public {
        // Tier 2: aged account, floors met, 1 BNB stake, never broken; not on the line, so not Tier 1
        SealedBondLauncher l = _noPostLauncher(keccak256("t2"), 1000, 10, 1 ether, 30 days, false);
        assertEq(l.bondTier(), 2);
        assertEq((l.timeline() >> 177) & 3, 2);
        // followers alone never lift the tier: a small stake keeps it at 3
        assertEq(_noPostLauncher(keccak256("t3a"), 100_000, 10, 0.1 ether, 30 days, false).bondTier(), 3);
        // not active (no activity floor): 3
        assertEq(_noPostLauncher(keccak256("t3c"), 1000, 0, 1 ether, 30 days, false).bondTier(), 3);
        // floors too low: 3
        assertEq(_noPostLauncher(keccak256("t3b"), 50, 10, 1 ether, 30 days, false).bondTier(), 3);
        // no stake: no tier
        assertEq(_noPostLauncher(keccak256("t0"), 1000, 10, 0, 30 days, false).bondTier(), 0);
        // on the line, 90-day lock, but a New record: still 2
        SealedBondLauncher l1 = _noPostLauncher(keccak256("t1"), 1000, 10, 1 ether, 90 days, true);
        assertEq(l1.bondTier(), 2);
        // with a Proven record it reaches 1
        vm.mockCall(address(factory), abi.encodeWithSelector(factory.tierOf.selector, repId), abi.encode(uint8(1)));
        assertEq(l1.bondTier(), 1);
        // a Broken record drops every launch to 3
        vm.mockCall(address(factory), abi.encodeWithSelector(factory.tierOf.selector, repId), abi.encode(uint8(3)));
        assertEq(l1.bondTier(), 3);
        assertEq(l.bondTier(), 3);
    }

    function test_description_under4KB() public {
        SealedBondLauncher l = _newLauncher(factory, keccak256("s1"), 0);
        assertLt(bytes(l.description()).length, 4096);
    }

    // ── Flap-style tax form, dev share, callers ─────────────────────────────

    function test_taxForm_allSlots() public {
        taxNext = 4000; // private
        devTaxNext = 1500;
        burnNext = 1000;
        lpNext = 500; // Flap dividends get the other 3000
        SealedBondLauncher l = _launched(1 ether);
        assertEq(l.dividendTaxBps(), 3000);
        assertEq(portal.feeTypes(0), uint8(IPortalTypes.FeeSlotType.VAULT));
        assertEq(portal.feeBps(0), 5500, "vault slot carries private + dev share");
        assertEq(portal.feeTypes(1), uint8(IPortalTypes.FeeSlotType.DIVIDEND));
        assertEq(portal.feeBps(1), 3000);
        assertEq(portal.feeTypes(2), uint8(IPortalTypes.FeeSlotType.DEFLATION));
        assertEq(portal.feeBps(2), 1000);
        assertEq(portal.feeTypes(3), uint8(IPortalTypes.FeeSlotType.LP_BPS));
        assertEq(portal.feeBps(3), 500);
        IPortalTypes.FeeConfigVault memory fv = abi.decode(portal.lastFeeConfig(), (IPortalTypes.FeeConfigVault));
        (,, uint256 devShare, address deskAddr) = abi.decode(fv.vaultData, (uint256, uint256, uint256, address));
        assertEq(devShare, uint256(1500 * 10_000) / 5500, "dev share of the vault slot");
        assertEq(deskAddr, l.desk(), "the vault knows the desk that may pull the dev share");
    }

    function test_create_newLimits() public {
        uint256 fee = factory.quoteCreationFee();
        BondConfig memory c = _cfgBond(keccak256("s8"));
        vm.startPrank(creator);
        c.slashBps = 1999; // voucher share 1000 + 1000 is the floor
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "slashBps"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.slashBps = 3000;
        c.sellTaxBps = 1001;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "tax"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.sellTaxBps = 500;
        c.devTaxBps = 3001; // 7000 private + 3001
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "taxSplit"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        c.devTaxBps = 0;
        c.callerPotBps = 2001;
        vm.expectRevert(abi.encodeWithSelector(SealedBondLauncherFactory.OutOfRange.selector, "callerPotBps"));
        portal.newLauncher{value: fee}(address(factory), abi.encode(c));
        vm.stopPrank();
    }

    function test_devShare_paidAsItComesIn() public {
        SealedBondLauncher l = _launched(1 ether);
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        MockVault(payable(l.vault())).loadDevShare{value: 0.4 ether}();
        uint256 c0 = creator.balance;
        d.pullDevShare();
        assertEq(creator.balance - c0, 0.4 ether);
        // after a break only what is not yet paid goes to holders
        MockVault(payable(l.vault())).loadDevShare{value: 0.1 ether}();
        uint256 v0 = MockVault(payable(l.vault())).received();
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        assertEq(MockVault(payable(l.vault())).received() - v0, 1.1 ether, "stake + the unpaid share, kept in the vault");
        assertEq(MockVault(payable(l.vault())).devShareOwed(), 0);
        assertEq(d.devSharePaid(), 0.4 ether);
    }

    function test_devShare_heldUntilUnlock_countsMore() public {
        heldNext = true;
        SealedBondLauncher l = _launched(1 ether);
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        MockVault(payable(l.vault())).loadDevShare{value: 0.5 ether}();
        uint256 c0 = creator.balance;
        d.pullDevShare();
        assertEq(creator.balance, c0, "held, not paid");
        assertEq(d.devShareWaiting(), 0.5 ether);
        vm.warp(l.unlockAt());
        l.settle();
        assertEq(creator.balance - c0, 1.5 ether, "stake back + held share");
        // 1 BNB x 30 days, counted 1.5x
        assertEq(factory.reputationOf(repId).bnbDaysKept, 45 ether);
    }

    function test_devShare_heldGoesToHoldersOnBreak() public {
        heldNext = true;
        SealedBondLauncher l = _launched(1 ether);
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        MockVault(payable(l.vault())).loadDevShare{value: 0.5 ether}();
        d.pullDevShare();
        uint256 v0 = MockVault(payable(l.vault())).received();
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        assertEq(MockVault(payable(l.vault())).received() - v0, 1.5 ether, "stake + all of the held share");
        assertEq(d.devShareWaiting(), 0);
        // tax that comes in after the break stays in the vault for holders, with no round trip
        MockVault(payable(l.vault())).loadDevShare{value: 0.2 ether}();
        uint256 v1 = MockVault(payable(l.vault())).received();
        assertEq(d.pullDevShare(), 0);
        assertEq(MockVault(payable(l.vault())).received() - v1, 0.2 ether);
        assertEq(MockVault(payable(l.vault())).devShareOwed(), 0);
    }

    function test_callerPot_andCallsOpenAfterLaunch() public {
        potNext = 2000;
        SealedBondLauncher l = _launched(1 ether);
        SealedBondCalls cs = SealedBondCalls(payable(l.calls()));
        assertEq(IERC20Lite(l.token()).balanceOf(address(cs)), 20_000 ether);
        assertEq(cs.pot(), 20_000 ether);
        assertEq(IERC20Lite(l.token()).balanceOf(l.desk()), 80_000 ether);
        assertEq(cs.listPoster(), POSTER);
        vm.startPrank(alice);
        uint256 id = cs.call{value: 0.1 ether}(200, 0);
        vm.stopPrank();
        assertGt(cs.getCall(id).tokens, 0);
        // a dev break closes calls and lets anyone settle the open ones
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        vm.startPrank(bob);
        vm.expectRevert(SealedBondCalls.ClosedToCalls.selector);
        cs.call{value: 0.1 ether}(200, 0);
        cs.settleBroken(id, 0);
        vm.stopPrank();
        assertTrue(cs.getCall(id).broken);
    }

    function test_desk_onlyTheRightCallers() public {
        SealedBondLauncher l = _launched(1 ether);
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        vm.expectRevert(SealedBondDesk.NotLaunch.selector);
        d.breakAndSell(1, 0);
        vm.expectRevert(SealedBondDesk.NotLaunch.selector);
        d.releaseKept(0);
        vm.startPrank(creator);
        vm.expectRevert(SealedBondDesk.NotBroken.selector);
        d.sellEarly(1 ether, 0);
        vm.stopPrank();
        vm.startPrank(creator);
        _exit(l, att.xHandle, secret);
        vm.stopPrank();
        vm.startPrank(alice);
        vm.expectRevert(SealedBondDesk.NotCreator.selector);
        d.sellEarly(1 ether, 0);
        vm.stopPrank();
    }
}
