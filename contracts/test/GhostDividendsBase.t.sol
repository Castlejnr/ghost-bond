// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test} from "forge-std/Test.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {GhostRing} from "src/GhostRing.sol";
import {ERC20} from "@openzeppelin/token/ERC20/ERC20.sol";
import {Strings} from "@openzeppelin/utils/Strings.sol";

contract MockToken is ERC20 {
    constructor() ERC20("Ghost Test", "GHOST") {}

    function mint(address to, uint256 amt) external {
        _mint(to, amt);
    }
}

/// @dev Minimal stand-in for the Flap Trigger service.
contract MockTrigger {
    uint256 public fee = 0.001 ether;
    uint256 public count;
    mapping(uint256 => address) public requester;
    mapping(uint256 => uint64) public executeAfterOf;

    function getFee() external view returns (uint256) {
        return fee;
    }

    function requestTrigger(uint64 executeAfter) external payable returns (uint256 id) {
        require(msg.value >= fee, "fee");
        id = ++count;
        requester[id] = msg.sender;
        executeAfterOf[id] = executeAfter;
    }

    function fire(uint256 id) external {
        (bool ok, bytes memory ret) = requester[id].call(abi.encodeWithSignature("trigger(uint256)", id));
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }
}

abstract contract GhostDividendsTestBase is Test {
    using Strings for uint256;
    using Strings for address;

    uint256 constant NOTE = 1_000_000e18;

    MockToken token;
    GhostDividendsCore vault;
    MockTrigger trig;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");
    address relayer = makeAddr("relayer");
    address fresh = makeAddr("fresh-wallet");

    bytes32 constant MA = keccak256("alice-master");
    bytes32 constant MB = keccak256("bob-master");
    bytes32 constant MC = keccak256("carol-master");

    function setUp() public {
        vm.chainId(97);
        vm.warp(1_800_000_000);
        token = new MockToken();
        trig = new MockTrigger();
        vault = _deploy(address(0));
        for (uint256 i = 0; i < 3; i++) {
            address u = [alice, bob, carol][i];
            token.mint(u, 100 * NOTE);
            vm.startPrank(u);
            token.approve(address(vault), type(uint256).max);
            vm.stopPrank();
        }
    }

    /// @dev Deploy a factory wired to `trigger` and create one vault through the real entry point.
    function _deploy(address trigger) internal virtual returns (GhostDividendsCore v);

    // ── helpers ─────────────────────────────────────────────────────────────

    function _node(string[] memory args) internal returns (bytes memory) {
        string[] memory cmd = new string[](args.length + 4);
        cmd[0] = "node";
        cmd[1] = "--experimental-strip-types";
        cmd[2] = "--no-warnings";
        cmd[3] = "../sdk/cli.ts";
        for (uint256 i = 0; i < args.length; i++) {
            cmd[i + 4] = args[i];
        }
        return vm.ffi(cmd);
    }

    function _pubkeys(GhostDividendsCore v, bytes32 master, uint256 start, uint256 count)
        internal
        returns (uint256[] memory)
    {
        string[] memory a = new string[](5);
        a[0] = "pubkeys";
        a[1] = vm.toString(master);
        a[2] = address(v).toHexString();
        a[3] = start.toString();
        a[4] = count.toString();
        return abi.decode(_node(a), (uint256[]));
    }

    function _shield(GhostDividendsCore v, address who, bytes32 master, uint256 count) internal {
        uint256 start = v.notesOf(who).length;
        uint256[] memory keys = _pubkeys(v, master, start, count);
        vm.startPrank(who);
        v.shield(keys);
        vm.stopPrank();
    }

    struct Sig {
        uint256 c0;
        uint256[] s;
        uint256[2] ki;
    }

    function _csv(uint256[] memory xs) internal pure returns (string memory out) {
        for (uint256 i = 0; i < xs.length; i++) {
            out = string.concat(out, i == 0 ? "" : ",", xs[i].toString());
        }
    }

    function _sign(
        GhostDividendsCore v,
        uint256 epoch,
        uint256[] memory ring,
        uint256 pos,
        bytes32 master,
        uint256 noteIndex,
        address recipient,
        uint256 fee
    ) internal returns (Sig memory sig) {
        uint256[] memory pubs = new uint256[](ring.length * 2);
        for (uint256 i = 0; i < ring.length; i++) {
            (,,, uint256 px, uint256 py) = v.getNote(ring[i]);
            pubs[2 * i] = px;
            pubs[2 * i + 1] = py;
        }
        (,,,,,, uint256 hx, uint256 hy) = v.getEpoch(epoch);
        string[] memory a = new string[](13);
        a[0] = "sign";
        a[1] = block.chainid.toString();
        a[2] = address(v).toHexString();
        a[3] = epoch.toString();
        a[4] = recipient.toHexString();
        a[5] = fee.toString();
        a[6] = vm.toString(master);
        a[7] = noteIndex.toString();
        a[8] = hx.toString();
        a[9] = hy.toString();
        a[10] = pos.toString();
        a[11] = _csv(ring);
        a[12] = _csv(pubs);
        (uint256 c0, uint256[] memory s, uint256 ix, uint256 iy) =
            abi.decode(_node(a), (uint256, uint256[], uint256, uint256));
        sig.c0 = c0;
        sig.s = s;
        sig.ki = [ix, iy];
    }

    function _claim(GhostDividendsCore v, uint256 epoch, uint256[] memory ring, Sig memory sig, address recipient, uint256 fee)
        internal
    {
        vm.startPrank(relayer);
        v.claim(epoch, ring, sig.ki, sig.c0, sig.s, recipient, fee);
        vm.stopPrank();
    }

    function _range(uint256 from, uint256 to) internal pure returns (uint256[] memory r) {
        r = new uint256[](to - from);
        for (uint256 i = from; i < to; i++) {
            r[i - from] = i;
        }
    }

    function _pay(GhostDividendsCore v, uint256 amt) internal {
        vm.deal(address(this), amt);
        (bool ok,) = address(v).call{value: amt}("");
        assertTrue(ok);
    }

    function _close(GhostDividendsCore v) internal {
        vm.warp(block.timestamp + 1 hours);
        v.closeEpoch();
    }

    /// Notes 0,1 alice; 2 bob; 3,4 carol. Epoch 1 has no earners; epoch 2 splits 3 BNB over 5 notes.
    function _standardSetup() internal {
        _shield(vault, alice, MA, 2);
        _shield(vault, bob, MB, 1);
        _shield(vault, carol, MC, 2);
        _pay(vault, 1 ether);
        _close(vault); // epoch 1 → no earners, 1 BNB carried
        _pay(vault, 2 ether);
        _close(vault); // epoch 2 → 3 BNB / 5 notes
    }

    function _checkSolvency(GhostDividendsCore v) internal view {
        uint256 last = v.currentEpoch() - 1;
        (, uint256 perNote, uint256 eligible,, uint256 claimed,,,) = v.getEpoch(last);
        uint256 owed = v.pendingRevenue() + v.carryOver() + perNote * eligible - claimed;
        assertGe(address(v).balance, owed, "vault insolvent");
    }

    // ── tests ───────────────────────────────────────────────────────────────

    function test_coreWiring() public view {
        assertEq(vault.taxToken(), address(token));
        assertEq(vault.noteSize(), NOTE);
        assertEq(vault.epochLength(), 1 hours);
        assertEq(vault.currentEpoch(), 1);
    }

    function test_receiveGasUnder100k() public {
        vm.deal(address(this), 1 ether);
        uint256 g = gasleft();
        (bool ok,) = address(vault).call{value: 1 ether}("");
        uint256 used = g - gasleft();
        assertTrue(ok);
        assertLe(used, 100_000);
        assertEq(vault.pendingRevenue(), 1 ether);
    }

    function test_shieldPullsTokensAndQueuesNotes() public {
        _shield(vault, alice, MA, 3);
        assertEq(token.balanceOf(address(vault)), 3 * NOTE);
        assertEq(vault.noteCount(), 3);
        assertEq(vault.pendingNotes(), 3);
        assertEq(vault.activeNotes(), 0);
        (address owner, uint256 activeFrom,,,) = vault.getNote(0);
        assertEq(owner, alice);
        assertEq(activeFrom, 2);
    }

    function test_shieldRejectsOffCurveKey() public {
        uint256[] memory keys = new uint256[](2);
        keys[0] = 5;
        keys[1] = 5;
        vm.startPrank(alice);
        vm.expectRevert(bytes(unicode"Key not on curve / 公钥不在曲线上"));
        vault.shield(keys);
        vm.stopPrank();
    }

    function test_epochSplitAndCarry() public {
        _standardSetup();
        (uint256 rev1, uint256 per1, uint256 el1,,,,,) = vault.getEpoch(1);
        assertEq(rev1, 1 ether);
        assertEq(per1, 0);
        assertEq(el1, 0);
        (uint256 rev2, uint256 per2, uint256 el2,,,, uint256 hx, uint256 hy) = vault.getEpoch(2);
        assertEq(rev2, 3 ether);
        assertEq(el2, 5);
        assertEq(per2, 0.6 ether);
        assertTrue(GhostRing.isOnCurve(hx, hy));
        _checkSolvency(vault);
    }

    function test_ghostClaimPaysFreshWalletAndRelayer() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        // Alice signs with her second note (id 1, her index 1) at ring position 1.
        Sig memory sig = _sign(vault, 2, ring, 1, MA, 1, fresh, 0.01 ether);
        _claim(vault, 2, ring, sig, fresh, 0.01 ether);
        assertEq(fresh.balance, 0.59 ether);
        assertEq(relayer.balance, 0.01 ether);
        assertTrue(vault.isKeyImageUsed(sig.ki[0], sig.ki[1]));
        (,,, uint256 claims, uint256 claimed,,,) = vault.getEpoch(2);
        assertEq(claims, 1);
        assertEq(claimed, 0.6 ether);
        _checkSolvency(vault);
    }

    function test_everyNoteCanClaimOnce() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        bytes32[5] memory masters = [MA, MA, MB, MC, MC];
        uint256[5] memory idx = [uint256(0), 1, 0, 0, 1];
        for (uint256 i = 0; i < 5; i++) {
            address to = makeAddr(string.concat("payout-", i.toString()));
            Sig memory sig = _sign(vault, 2, ring, i, masters[i], idx[i], to, 0);
            _claim(vault, 2, ring, sig, to, 0);
            assertEq(to.balance, 0.6 ether);
        }
        assertEq(address(vault).balance, 0);
        _checkSolvency(vault);
    }

    function test_doubleClaimBlockedEvenWithNewRing() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        Sig memory sig = _sign(vault, 2, ring, 2, MB, 0, fresh, 0);
        _claim(vault, 2, ring, sig, fresh, 0);

        uint256[] memory ring2 = _range(1, 5); // different ring, different recipient, same note
        address other = makeAddr("other");
        Sig memory sig2 = _sign(vault, 2, ring2, 1, MB, 0, other, 0);
        vm.startPrank(relayer);
        vm.expectRevert(bytes(unicode"Already claimed / 已经领取过"));
        vault.claim(2, ring2, sig2.ki, sig2.c0, sig2.s, other, 0);
        vm.stopPrank();
    }

    function test_recipientCannotBeSwapped() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        Sig memory sig = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        address thief = makeAddr("thief");
        vm.startPrank(thief);
        vm.expectRevert(bytes(unicode"Invalid ring signature / 环签名无效"));
        vault.claim(2, ring, sig.ki, sig.c0, sig.s, thief, 0);
        // Raising the relayer fee is also rejected.
        vm.expectRevert(bytes(unicode"Invalid ring signature / 环签名无效"));
        vault.claim(2, ring, sig.ki, sig.c0, sig.s, fresh, 0.5 ether);
        vm.stopPrank();
    }

    function test_outsiderCannotClaim() public {
        _standardSetup();
        // Dave never shielded; he tries to sign with a key that isn't in the ring.
        uint256[] memory ring = _range(0, 5);
        bytes32 md = keccak256("dave");
        string[] memory a = new string[](5);
        a[0] = "pubkeys";
        a[1] = vm.toString(md);
        a[2] = address(vault).toHexString();
        a[3] = "0";
        a[4] = "1";
        _node(a);
        vm.expectRevert(); // signer refuses: secret does not match ring member
        this.signExternal(ring, md);
    }

    function signExternal(uint256[] memory ring, bytes32 master) external returns (Sig memory) {
        return _sign(vault, 2, ring, 0, master, 0, fresh, 0);
    }

    function test_ringMemberMustBeEligible() public {
        _standardSetup();
        _shield(vault, bob, MB, 1); // note 5, starts earning in epoch 4
        uint256[] memory ring = _range(0, 6);
        Sig memory sig = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        vm.startPrank(relayer);
        vm.expectRevert(bytes(unicode"Ring note not eligible / 环中份额不符合条件"));
        vault.claim(2, ring, sig.ki, sig.c0, sig.s, fresh, 0);
        vm.stopPrank();
    }

    function test_ringRules() public {
        _standardSetup();
        uint256[] memory tiny = _range(0, 2);
        Sig memory sig = _sign(vault, 2, tiny, 0, MA, 0, fresh, 0);
        vm.startPrank(relayer);
        vm.expectRevert(bytes(unicode"Bad ring size / 环大小无效"));
        vault.claim(2, tiny, sig.ki, sig.c0, sig.s, fresh, 0);
        uint256[] memory unsorted = new uint256[](4);
        unsorted[0] = 1;
        unsorted[1] = 0;
        unsorted[2] = 2;
        unsorted[3] = 3;
        vm.expectRevert(bytes(unicode"Ring must be sorted / 环必须递增排序"));
        vault.claim(2, unsorted, sig.ki, sig.c0, sig.s, fresh, 0);
        vm.stopPrank();
    }

    function test_unshieldStopsEarningAndReturnsTokens() public {
        _standardSetup();
        uint256 before = token.balanceOf(bob);
        vm.startPrank(bob);
        vault.unshield(2);
        vm.expectRevert(bytes(unicode"Already unshielded / 已经取出"));
        vault.unshield(2);
        vm.stopPrank();
        assertEq(token.balanceOf(bob) - before, NOTE);
        assertEq(vault.activeNotes(), 4);

        vm.startPrank(alice);
        vm.expectRevert(bytes(unicode"Not your note / 不是你的份额"));
        vault.unshield(3);
        vm.stopPrank();

        // Bob's exited note still counts for epoch 2 (he held through it) ...
        uint256[] memory ring = _range(0, 5);
        Sig memory sig = _sign(vault, 2, ring, 2, MB, 0, fresh, 0);
        _claim(vault, 2, ring, sig, fresh, 0);

        // ... but not for epoch 3.
        _pay(vault, 4 ether);
        _close(vault);
        (,, uint256 el3,,,,,) = vault.getEpoch(3);
        assertEq(el3, 4);
        Sig memory sig3 = _sign(vault, 3, ring, 0, MA, 0, fresh, 0);
        vm.startPrank(relayer);
        vm.expectRevert(bytes(unicode"Ring note not eligible / 环中份额不符合条件"));
        vault.claim(3, ring, sig3.ki, sig3.c0, sig3.s, fresh, 0);
        vm.stopPrank();
        _checkSolvency(vault);
    }

    function test_unclaimedRollsForwardAndOldEpochCloses() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        Sig memory sig = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        _claim(vault, 2, ring, sig, fresh, 0); // 1 of 5 claims 0.6
        _pay(vault, 1 ether);
        _close(vault); // epoch 3: 1 + 2.4 unclaimed = 3.4 over 5
        (uint256 rev3, uint256 per3,,,,,,) = vault.getEpoch(3);
        assertEq(rev3, 3.4 ether);
        assertEq(per3, 0.68 ether);

        Sig memory late = _sign(vault, 2, ring, 1, MA, 1, fresh, 0);
        vm.startPrank(relayer);
        vm.expectRevert(bytes(unicode"Epoch not claimable / 该周期不可领取"));
        vault.claim(2, ring, late.ki, late.c0, late.s, fresh, 0);
        vm.stopPrank();
        _checkSolvency(vault);
    }

    function test_keyImagesUnlinkableAcrossEpochs() public {
        _standardSetup();
        uint256[] memory ring = _range(0, 5);
        Sig memory s2 = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        _pay(vault, 1 ether);
        _close(vault);
        Sig memory s3 = _sign(vault, 3, ring, 0, MA, 0, fresh, 0);
        assertTrue(s2.ki[0] != s3.ki[0]); // fresh nullifier each epoch
        _claim(vault, 3, ring, s3, fresh, 0);
    }

    function test_closeEpochTiming() public {
        vm.expectRevert(bytes(unicode"Epoch not over yet / 周期尚未结束"));
        vault.closeEpoch();
    }

    function test_triggerServiceClosesEpochs() public {
        GhostDividendsCore v = _deploy(address(trig));
        vm.startPrank(alice);
        token.approve(address(v), type(uint256).max);
        vm.stopPrank();
        _pay(v, 0.1 ether);
        _shield(v, alice, MA, 1); // schedules the first close, fee taken from the pool
        assertTrue(v.hasPendingTrigger());
        assertEq(trig.count(), 1);
        assertEq(v.pendingRevenue(), 0.099 ether);

        vm.expectRevert(bytes(unicode"Only trigger service / 仅限触发服务"));
        v.trigger(1);

        vm.warp(block.timestamp + 2 hours); // late delivery is fine
        trig.fire(1);
        assertEq(v.currentEpoch(), 2);
        assertEq(trig.count(), 2); // next close scheduled

        vm.expectRevert(bytes(unicode"Unknown request / 未知请求"));
        trig.fire(1); // replay
    }

    function test_triggerKeepsSchedulingWhenRoundsPayOutEverything() public {
        GhostDividendsCore v = _deploy(address(trig));
        vm.startPrank(alice);
        token.approve(address(v), type(uint256).max);
        vm.stopPrank();
        _shield(v, alice, MA, 2); // no revenue yet, so nothing scheduled
        assertFalse(v.hasPendingTrigger());
        _pay(v, 0.1 ether);
        _close(v); // epoch 1: no earners, carried; schedules epoch 2's close
        assertEq(trig.count(), 1);

        vm.warp(block.timestamp + v.epochLength());
        trig.fire(1); // epoch 2 splits everything across 2 notes...
        assertEq(v.currentEpoch(), 3);
        assertEq(trig.count(), 2); // ...but its close kept back the fee for epoch 3's close
        (, uint256 perNote,,,,,,) = v.getEpoch(2);
        assertEq(perNote, (0.099 ether - 0.001 ether) / 2);

        // No new revenue: epoch 2's unclaimed shares roll forward and pay for the next closes.
        for (uint256 id = 2; id <= 4; id++) {
            vm.warp(block.timestamp + v.epochLength());
            trig.fire(id);
            assertEq(trig.count(), id + 1);
        }
        assertEq(v.currentEpoch(), 6);
    }

    /// Flap Trigger Service forwards at most 2,000,000 gas to the callback. A round close does a fixed
    /// amount of work (no loop over holders), so its cost must not grow with the number of notes.
    function _fireGas(uint256 notesEach) internal returns (uint256 used) {
        GhostDividendsCore v = _deploy(address(trig));
        address[3] memory who = [alice, bob, carol];
        bytes32[3] memory m = [MA, MB, MC];
        for (uint256 i = 0; i < 3; i++) {
            vm.prank(who[i]);
            token.approve(address(v), type(uint256).max);
            _shield(v, who[i], m[i], notesEach);
        }
        _pay(v, 1 ether);
        _close(v); // schedules the next close through the Trigger
        vm.warp(block.timestamp + v.epochLength());
        uint256 id = trig.count();
        uint256 g = gasleft();
        trig.fire(id);
        used = g - gasleft();
        assertEq(trig.count(), id + 1, "next close scheduled");
    }

    function test_triggerCloseGasFlatAndUnderCap() public {
        uint256 small = _fireGas(1);
        uint256 large = _fireGas(20);
        emit log_named_uint("round close via Trigger, 3 notes", small);
        emit log_named_uint("round close via Trigger, 60 notes", large);
        assertLt(large, 2_000_000, "under Flap's callback gas cap");
        assertLt(large, small + 20_000, "does not grow with holders");
    }

    /// With a weak Fiat–Shamir challenge (key image not hashed), a holder alone in a round could
    /// solve for a fresh key image on every try and claim again and again. The challenge binds it.
    function test_ringOfOneCannotMintSecondKeyImage() public {
        _shield(vault, alice, MA, 1);
        _pay(vault, 1 ether);
        _close(vault);
        _pay(vault, 0);
        _close(vault);
        uint256[] memory ring = _range(0, 1);
        Sig memory honest = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        _claim(vault, 2, ring, honest, fresh, 0);

        Sig memory forged = _sign(vault, 2, ring, 0, MA, 0, fresh, 0);
        string[] memory a = new string[](12);
        (,,,,,, uint256 hx, uint256 hy) = vault.getEpoch(2);
        a[0] = "forge1";
        a[1] = block.chainid.toString();
        a[2] = address(vault).toHexString();
        a[3] = "2";
        a[4] = fresh.toHexString();
        a[5] = "0";
        a[6] = vm.toString(MA);
        a[7] = "0";
        a[8] = hx.toString();
        a[9] = hy.toString();
        a[10] = "0";
        a[11] = "0";
        (forged.c0, forged.s, forged.ki[0], forged.ki[1]) = abi.decode(_node(a), (uint256, uint256[], uint256, uint256));
        assertTrue(forged.ki[0] != honest.ki[0], "forgery carries a new key image");
        vm.expectRevert(bytes(unicode"Invalid ring signature / 环签名无效"));
        _claim(vault, 2, ring, forged, fresh, 0);
    }

    function test_gasRing16And32() public {
        // 32 notes, ring sizes 16 and 32
        _shield(vault, alice, MA, 16);
        _shield(vault, carol, MC, 16);
        _pay(vault, 3.2 ether);
        _close(vault);
        _pay(vault, 0);
        _close(vault);
        uint256[] memory r16 = _range(0, 16);
        Sig memory a = _sign(vault, 2, r16, 5, MA, 5, fresh, 0);
        uint256 g = gasleft();
        _claim(vault, 2, r16, a, fresh, 0);
        emit log_named_uint("claim gas, ring 16", g - gasleft());
        uint256[] memory r32 = _range(0, 32);
        Sig memory b = _sign(vault, 2, r32, 20, MC, 4, fresh, 0);
        g = gasleft();
        _claim(vault, 2, r32, b, fresh, 0);
        emit log_named_uint("claim gas, ring 32", g - gasleft());
    }
}
