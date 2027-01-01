// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";
import {DevBondForkBase} from "test/devbond/fork/ForkBase.sol";
import {DevBondForkAddresses} from "test/devbond/fork/ForkAddresses.sol";
import {SealedBondLauncher, BondConfig} from "src/devbond/SealedBondLauncher.sol";
import {SealedBondLauncherFactory} from "src/devbond/SealedBondLauncherFactory.sol";
import {SealedBondDesk} from "src/devbond/SealedBondDesk.sol";
import {SealedBondCalls} from "src/devbond/SealedBondCalls.sol";
import {SealedBondBurnList} from "src/devbond/SealedBondBurnList.sol";
import {Poseidon2Hasher} from "src/devbond/Poseidon2Hasher.sol";
import {MockXVerifier, MockBondVerifier} from "test/devbond/mocks/Mocks.sol";
import {GhostDividendsPoolFactory} from "src/GhostDividendsPoolLaunch.sol";

/// @notice The Sealed Dev Bond against the LIVE Pool Launch Portal on BNB Testnet (nothing of Flap's mocked
///         except the X Verifier oracle key, which is swapped for the stand-in key that signed the test vector).
///         Needs BSC_TESTNET_RPC_URL; skipped without it.
contract SealedBondBSCTestForkTest is DevBondForkBase {
    using stdJson for string;

    address constant XVERIFIER = 0x236C4AF8e0674fB22a139DDE4C2A518CBA819932;
    address constant TRIGGER_TESTNET = 0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2;
    bytes32 constant TYPEHASH = keccak256("XGeneralProof(uint128 tweetId,string xHandle,uint128 xId,string substring)");

    SealedBondLauncherFactory factory;
    MockBondVerifier zk;
    address dev;
    bytes32 secret;
    uint256 commitment;
    uint256 xIdMax;
    uint256 repId;
    SealedBondBurnList burnList;
    string handle;
    uint128 tweetId;
    uint128 xId;
    bytes sig;

    function _addrs() internal pure override returns (DevBondForkAddresses.Addrs memory) {
        return DevBondForkAddresses.bscTest();
    }

    function _setUpBond(bool withTrigger) internal {
        _setUpBond(withTrigger, address(0));
    }

    function _setUpBond(bool withTrigger, address ghost) internal {
        string memory j = vm.readFile("test/devbond/vectors/mock-attestation.json");
        dev = j.readAddress(".creator");
        secret = j.readBytes32(".secret");
        commitment = uint256(j.readBytes32(".commitment"));
        xIdMax = vm.parseUint(j.readString(".xIdMax"));
        repId = uint256(j.readBytes32(".repId"));
        handle = j.readString(".attestation.xHandle");
        tweetId = uint128(vm.parseUint(j.readString(".attestation.tweetId")));
        xId = uint128(vm.parseUint(j.readString(".attestation.xId")));
        sig = j.readBytes(".signature");

        // The real X Verifier's oracle key cannot sign our vector, so stand in for it (same address, chain 97).
        MockXVerifier xv = new MockXVerifier(j.readAddress(".oracle"));
        vm.etch(XVERIFIER, address(xv).code);

        zk = new MockBondVerifier();
        bytes32 d = MockXVerifier(XVERIFIER).domainSeparator();
        burnList = new SealedBondBurnList(address(new Poseidon2Hasher()));
        bytes32[] memory pi = new bytes32[](18);
        pi[0] = bytes32(commitment);
        pi[1] = bytes32(uint256(uint160(dev)));
        pi[2] = bytes32(uint256(d) >> 128);
        pi[3] = bytes32(uint256(d) & type(uint128).max);
        pi[4] = bytes32(uint256(TYPEHASH) >> 128);
        pi[5] = bytes32(uint256(TYPEHASH) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(MockXVerifier(XVERIFIER).oracleKey())));
        pi[7] = bytes32(xIdMax);
        pi[8] = bytes32(repId);
        pi[13] = bytes32(burnList.root());
        zk.setExpected(pi);

        factory = new SealedBondLauncherFactory(
            SealedBondLauncherFactory.Deps({
                hub: portalAddr,
                guardian: guardian,
                bondVerifier: address(zk),
                xVerifier: XVERIFIER,
                attestDomain: d,
                attestTypeHash: TYPEHASH,
                ghostVaultFactory: ghost,
                triggerService: withTrigger && TRIGGER_TESTNET.code.length > 0 ? TRIGGER_TESTNET : address(0),
                ethosAttestor: address(0),
                burnList: address(burnList),
                xCheckSigner: address(0),
                deskImpl: address(new SealedBondDesk()),
                callsImpl: address(new SealedBondCalls()),
                listPoster: address(0x9057)
            })
        );
        burnList.bind(address(factory));
        _openLauncherFactory(address(factory));
        _unpause();
        vm.deal(dev, 5 ether);
    }

    function _config(bytes32 seed, uint256 target) internal returns (BondConfig memory c) {
        c.name = "Sealed Bond Fork";
        c.symbol = "SEALF";
        c.meta = "bafkreig4y5nwb4izyilbbmiydumvkld446d4k7j4ohg3x3q2lfel3fo4yq";
        c.salt = _mineSalt(seed);
        c.targetRaise = target;
        c.saleDuration = 1 days;
        c.bondBps = 1000;
        c.lockDuration = 7 days;
        c.slashBps = 3000;
        c.noteSize = 1000 ether;
        c.epochLength = 1 days;
        c.commitment = commitment;
        c.xIdMax = xIdMax;
        c.repId = repId;
        c.voucherRewardBps = 1000;
        c.vaultTaxBps = 7000;
        c.buyTaxBps = 300;
        c.sellTaxBps = 500;
        c.taxDuration = 30 days;
        c.callerPotBps = 1000;
        c.burnedRoot = burnList.root();
        c.proof = "ok";
    }

    function _create(BondConfig memory c, uint256 stake) internal returns (SealedBondLauncher l) {
        uint256 value = factory.quoteCreationFee() + stake;
        vm.startPrank(dev);
        l = SealedBondLauncher(payable(portal.newLauncher{value: value}(address(factory), abi.encode(c))));
        vm.stopPrank();
    }

    function _fill(SealedBondLauncher l, uint256 target) internal {
        vm.startPrank(alice);
        l.contribute{value: target * 3 / 10}();
        vm.stopPrank();
        vm.startPrank(bob);
        l.contribute{value: target - target * 3 / 10}();
        vm.stopPrank();
    }

    function test_fork_brokenBond_revealOnRealPortal() public {
        _setUpBond(false);
        SealedBondLauncher l = _create(_config("sealed-broken", 10 ether), 0.5 ether);
        assertEq(portal.getLauncher(address(l)).launcherFactory, address(factory), "Portal recorded the Launcher");
        _fill(l, 10 ether);
        assertEq(uint256(l.phase()), 1, "launched");
        address token = l.token();
        assertEq(uint16(uint160(token)), 0x7777, "vanity token");
        assertEq(IERC20(token).balanceOf(address(l)), l.DISTRIBUTED_TOKEN() - l.bondTokens(), "backers' reserve held by the Launcher");
        assertEq(IERC20(token).balanceOf(l.desk()), l.bondTokens() - l.bondTokens() * l.callerPotBps() / 10_000, "bond in the desk");

        vm.startPrank(alice);
        l.claim();
        vm.stopPrank();
        assertEq(IERC20(token).balanceOf(alice), l.backerPool() * 3 / 10, "alice 30% of backers' pool");

        uint256 vaultBefore = l.vault().balance;
        uint256 devBnb = dev.balance;
        vm.startPrank(dev);
        // the first early sale breaks the bond: half the bond is sold into the live pool
        l.earlyExit(handle, xId, secret, 0, l.bondTokens() / 4, 0);
        vm.stopPrank();
        assertEq(uint256(l.phase()), 3, "broken");
        assertEq(l.revealedHandle(), handle, "handle on-chain");
        SealedBondDesk d = SealedBondDesk(payable(l.desk()));
        assertGt(d.earlyProceeds(), 0, "sold into the real pool");
        assertEq(dev.balance - devBnb, d.earlyProceeds() - d.earlyProceeds() * 3000 / 10_000, "dev got 70% of the sale");
        assertEq(IERC20(token).balanceOf(dev), 0, "dev never held bonded tokens early");
        // no vault slot in this fork run (tax burned), so the stake goes to backers in BNB
        if (l.vault() == address(0)) assertEq(l.backerBnbPool(), 0.5 ether, "stake to backers");
        else assertGe(l.vault().balance - vaultBefore, 0.5 ether, "stake to vault");

        // real trading still works after the reveal
        _generateTaxAndDispatch(token);
    }

    function test_fork_keptBond_neverRevealed() public {
        _setUpBond(true);
        SealedBondLauncher l = _create(_config("sealed-kept", 10 ether), 0.2 ether);
        address carol = address(0xCA201);
        vm.deal(carol, 1 ether);
        vm.startPrank(carol);
        l.vouch{value: 0.3 ether}();
        vm.stopPrank();
        _fill(l, 10 ether);
        vm.warp(l.unlockAt());
        uint256 before = dev.balance;
        if (l.triggerRequestId() != 0) {
            // the release runs as Flap Trigger Service's callback, which gets at most 2,000,000 gas
            uint256 rid = l.triggerRequestId(); // read before the prank, which applies to the next call only
            uint256 g = gasleft();
            vm.prank(TRIGGER_TESTNET);
            l.trigger{gas: 2_000_000}(rid);
            emit log_named_uint("gas: release as the Trigger callback (cap 2,000,000)", g - gasleft());
            assertLt(g - gasleft(), 1_000_000, "release stays well under the Trigger callback cap");
        } else {
            l.settle();
        }
        vm.startPrank(carol);
        l.withdrawVouch();
        vm.stopPrank();
        assertEq(carol.balance, 1 ether, "vouch returned");
        assertEq(IERC20(l.token()).balanceOf(carol), l.bondTokens() / 10, "voucher gets 10% of the dev's bond");
        SealedBondLauncherFactory.Reputation memory rp = factory.reputationOf(repId);
        assertEq(rp.kept, 1, "track record: kept");
        assertEq(rp.vouchedKept, 0.3 ether, "track record: vouch returned");
        assertEq(uint256(l.phase()), 2, "kept");
        assertEq(
            IERC20(l.token()).balanceOf(dev),
            l.bondTokens() - l.bondTokens() / 10 - l.bondTokens() * l.callerPotBps() / 10_000,
            "dev got the bond less the voucher reward and the caller pot"
        );
        assertGe(dev.balance - before, 0.2 ether, "stake returned");
        assertEq(bytes(l.revealedHandle()).length, 0, "never revealed");
    }

    /// @notice The whole entry on one token: Sealed Dev Bond Launcher + Ghost Dividends vault in the VAULT slot.
    function test_fork_withGhostVault_taxAndForfeitReachTheVault() public {
        GhostDividendsPoolFactory ghost = new GhostDividendsPoolFactory(address(0));
        _setUpBond(false, address(ghost));
        SealedBondLauncher l = _create(_config("sealed-ghost", 10 ether), 0.5 ether);
        address carol = address(0xCA201);
        vm.deal(carol, 1 ether);
        vm.startPrank(carol);
        l.vouch{value: 0.4 ether}();
        vm.stopPrank();
        _fill(l, 10 ether);
        (address vault, address vf) = portal.getLaunchVault(l.token());
        assertEq(vf, address(ghost), "Ghost factory made the vault");
        assertEq(l.vault(), vault, "launcher knows its vault");

        uint256 v0 = vault.balance;
        _generateTaxAndDispatch(l.token());
        assertGt(vault.balance, v0, "tax reached the Ghost vault");

        uint256 v1 = vault.balance;
        vm.startPrank(dev);
        l.earlyExit(handle, xId, secret, 0, 0, 0);
        vm.stopPrank();
        assertGe(vault.balance - v1, 0.9 ether, "forfeited stake and vouch paid to holders' vault");
        assertEq(factory.tierOf(repId), factory.TIER_BURNED(), "track record: broke a bond");
        assertEq(l.backerBnbPool(), 0, "nothing stranded");
    }

    /// @notice Smallest raise the live Portal accepts for this supply split, to size the testnet demo.
    /// @notice The dev's tax split on the live Portal: 100% private (no Flap dividend slot) launches and the tax
    ///         reaches the Ghost vault; 40/60 launches with both slots.
    function test_fork_devChoosesTaxSplit_allPrivate() public {
        GhostDividendsPoolFactory ghost = new GhostDividendsPoolFactory(address(0));
        _setUpBond(false, address(ghost));
        BondConfig memory c = _config("sealed-all-private", 10 ether);
        c.vaultTaxBps = 10_000;
        SealedBondLauncher l = _create(c, 0.1 ether);
        _fill(l, 10 ether);
        (address vault,) = portal.getLaunchVault(l.token());
        uint256 v0 = vault.balance;
        _generateTaxAndDispatch(l.token());
        assertGt(vault.balance, v0, "all-private: tax reached the Ghost vault");
        assertEq(l.dividendTaxBps(), 0);
    }

    function test_fork_devChoosesTaxSplit_fortySixty() public {
        GhostDividendsPoolFactory ghost = new GhostDividendsPoolFactory(address(0));
        _setUpBond(false, address(ghost));
        BondConfig memory c2 = _config("sealed-forty-private", 10 ether);
        c2.vaultTaxBps = 4000;
        SealedBondLauncher l2 = _create(c2, 0.1 ether);
        _fill(l2, 10 ether);
        (address vault2,) = portal.getLaunchVault(l2.token());
        uint256 w0 = vault2.balance;
        _generateTaxAndDispatch(l2.token());
        assertGt(vault2.balance, w0, "40% private: tax reached the Ghost vault");
        assertEq(l2.dividendTaxBps(), 6000);
    }

    function test_fork_minimumRaise() public {
        _setUpBond(false);
        uint256[7] memory targets = [uint256(1 ether), 1.25 ether, 1.5 ether, 1.75 ether, 2 ether, 2.5 ether, 3 ether];
        for (uint256 i; i < targets.length; i++) {
            uint256 snap = vm.snapshot();
            SealedBondLauncher l = _create(_config(keccak256(abi.encode("min", i)), targets[i]), 0);
            vm.deal(alice, targets[i] + 1 ether);
            vm.startPrank(alice);
            (bool ok,) = address(l).call{value: targets[i]}(abi.encodeWithSignature("contribute()"));
            vm.stopPrank();
            emit log_named_decimal_uint(ok ? "launch OK at raise (BNB)" : "launch refused at raise (BNB)", targets[i], 18);
            vm.revertTo(snap);
        }
    }

    /// @notice For BNB Chain Support: the live Portal's creation floor for this launch, the exact revert below it,
    ///         and what a lower factory multiplier (Flap's own setting) would bring it down to. Spends nothing.
    function test_fork_probeCreationFloor() public {
        address liveFactory = 0x98ee617b93044BB65b24d9b793b9086E986E0779;
        (bool en, uint16 mult) = portal.launcherFactoryMultiplier(liveFactory);
        emit log_named_address("portal", portalAddr);
        emit log_named_uint("live: creation paused flag", portal.featureFlags() & 1);
        emit log_named_uint("live: our launcher factory enabled", en ? 1 : 0);
        emit log_named_uint("live: our launcher factory multiplier bps", mult);
        emit log_named_decimal_uint("live: SALT_LOCK_FEE (BNB)", portal.SALT_LOCK_FEE(), 18);
        _setUpBond(false);
        emit log_string("launch: totalSupply 1,000,000 tokens, poolToken 500,000 (50% of supply), quote = native tBNB, poolQuote = the raise");
        uint16[3] memory mults = [uint16(10_000), 5_000, 2_000];
        for (uint256 k; k < mults.length; k++) {
            vm.prank(admin);
            portal.setLauncherFactoryMultiplier(address(factory), mults[k], true);
            uint256 lo = 0.01 ether;
            uint256 hi = 4 ether;
            bytes memory lastRevert;
            while (hi - lo > 0.01 ether) {
                uint256 mid = (lo + hi) / 2;
                (bool ok, bytes memory ret) = _tryLaunch(mid, k);
                if (ok) hi = mid;
                else (lo, lastRevert) = (mid, ret);
            }
            emit log_named_uint("multiplier bps", mults[k]);
            emit log_named_decimal_uint("  smallest raise that launches (BNB, 0.01 step)", hi, 18);
            emit log_named_decimal_uint("  largest raise refused (BNB)", lo, 18);
            emit log_named_bytes("  revert data at the refused raise", lastRevert);
        }
    }

    function _tryLaunch(uint256 target, uint256 k) internal returns (bool ok, bytes memory ret) {
        uint256 snap = vm.snapshot();
        SealedBondLauncher l = _create(_config(keccak256(abi.encode("floor", k, target)), target), 0);
        vm.deal(alice, target + 1 ether);
        vm.prank(alice);
        (ok, ret) = address(l).call{value: target}(abi.encodeWithSignature("contribute()"));
        vm.revertTo(snap);
    }

    function _split(bytes memory sg) internal pure returns (bytes32 r, bytes32 s_, uint8 v) {
        assembly {
            r := mload(add(sg, 32))
            s_ := mload(add(sg, 64))
            v := byte(0, mload(add(sg, 96)))
        }
    }

    /// @notice Locked calls on the live Portal's pool: a call buys and locks, leaving sells it back, and the buyer
    ///         list splits the sale.
    function test_fork_lockedCall_buysLocksAndLeaves() public {
        GhostDividendsPoolFactory ghost = new GhostDividendsPoolFactory(address(0));
        _setUpBond(false, address(ghost));
        SealedBondLauncher l = _create(_config("sealed-calls", 10 ether), 0.2 ether);
        _fill(l, 10 ether);
        SealedBondCalls cs = SealedBondCalls(payable(l.calls()));
        assertEq(cs.pot(), l.bondTokens() * l.callerPotBps() / 10_000, "caller pot set aside");
        address kol = address(0x4B01);
        vm.deal(kol, 2 ether);
        vm.startPrank(kol);
        uint256 id = cs.call{value: 1 ether}(200, 0);
        vm.stopPrank();
        uint256 locked = cs.getCall(id).tokens;
        assertGt(locked, 0, "the call bought the token on the live pool");
        emit log_named_uint("tokens locked for 1 BNB", locked);
        vm.warp(block.timestamp + 2 days); // past the anti-farmer window
        vm.startPrank(kol);
        cs.leave(id, 0);
        vm.stopPrank();
        uint256 p = cs.getCall(id).proceeds;
        assertGt(p, 0, "sold back into the live pool");
        emit log_named_uint("BNB back from the sale", p);
        uint256 k0 = kol.balance;
        vm.prank(address(0x9057));
        cs.postBuyers(id, bytes32(0), 0);
        assertEq(kol.balance - k0, p, "nobody bought after the call: the caller keeps all of it");
    }
}
