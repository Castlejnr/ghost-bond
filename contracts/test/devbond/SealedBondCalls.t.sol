// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {LibClone} from "solady/utils/LibClone.sol";
import {ERC20} from "solady/tokens/ERC20.sol";
import {SealedBondCalls} from "src/devbond/SealedBondCalls.sol";

contract MockWBNB is ERC20 {
    function name() public pure override returns (string memory) {
        return "WBNB";
    }

    function symbol() public pure override returns (string memory) {
        return "WBNB";
    }

    function deposit() external payable {
        _mint(msg.sender, msg.value);
    }

    function withdraw(uint256 a) external {
        _burn(msg.sender, a);
        payable(msg.sender).transfer(a);
    }
}

/// @dev A taxed token: transfers to or from the pair pay `taxBps`, kept by the token.
contract MockTaxToken is ERC20 {
    address public pair;
    uint256 public taxBps;

    function name() public pure override returns (string memory) {
        return "T";
    }

    function symbol() public pure override returns (string memory) {
        return "T";
    }

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }

    function setPair(address p, uint256 bps) external {
        pair = p;
        taxBps = bps;
    }

    function _afterTokenTransfer(address from, address to, uint256 amount) internal override {
        if (taxBps == 0 || pair == address(0) || (from != pair && to != pair) || from == address(this) || to == address(this)) return;
        if (from == address(0) || to == address(0)) return;
        uint256 tax = (amount * taxBps) / 10_000;
        if (tax > 0) _transfer(to, address(this), tax);
    }
}

/// @dev A minimal Uniswap V2 pair (0.3% fee, cumulative prices).
contract MockPair {
    address public token0;
    address public token1;
    uint112 internal r0;
    uint112 internal r1;
    uint32 internal last;
    uint256 public price0CumulativeLast;
    uint256 public price1CumulativeLast;

    constructor(address a, address b) {
        (token0, token1) = a < b ? (a, b) : (b, a);
    }

    function getReserves() external view returns (uint112, uint112, uint32) {
        return (r0, r1, last);
    }

    function _update(uint256 b0, uint256 b1) internal {
        uint32 t = uint32(block.timestamp);
        uint32 e = t - last;
        if (e > 0 && r0 != 0 && r1 != 0) {
            price0CumulativeLast += ((uint256(r1) << 112) / r0) * e;
            price1CumulativeLast += ((uint256(r0) << 112) / r1) * e;
        }
        r0 = uint112(b0);
        r1 = uint112(b1);
        last = t;
    }

    function sync() external {
        _update(ERC20(token0).balanceOf(address(this)), ERC20(token1).balanceOf(address(this)));
    }

    function swap(uint256 o0, uint256 o1, address to, bytes calldata) external {
        if (o0 > 0) ERC20(token0).transfer(to, o0);
        if (o1 > 0) ERC20(token1).transfer(to, o1);
        uint256 b0 = ERC20(token0).balanceOf(address(this));
        uint256 b1 = ERC20(token1).balanceOf(address(this));
        uint256 in0 = b0 > r0 - o0 ? b0 - (r0 - o0) : 0;
        uint256 in1 = b1 > r1 - o1 ? b1 - (r1 - o1) : 0;
        require(in0 > 0 || in1 > 0, "no input");
        uint256 a0 = b0 * 1000 - in0 * 3;
        uint256 a1 = b1 * 1000 - in1 * 3;
        require(a0 * a1 >= uint256(r0) * r1 * 1_000_000, "K");
        _update(b0, b1);
    }
}

contract MockLaunch {
    uint256 public phaseCode = 1;

    function setPhase(uint256 p) external {
        phaseCode = p;
    }
}

contract SealedBondCallsTest is Test {
    MockWBNB wbnb;
    MockTaxToken tok;
    MockPair pair;
    MockLaunch launch;
    SealedBondCalls calls;
    address vault = address(0xBA17);
    address poster = address(0x9057);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);

    uint256 constant POT = 50_000 ether;

    function setUp() public {
        vm.warp(1_800_000_000);
        wbnb = new MockWBNB();
        tok = new MockTaxToken();
        pair = new MockPair(address(wbnb), address(tok));
        launch = new MockLaunch();
        // Pool: 500k tokens vs 10 BNB.
        tok.mint(address(pair), 500_000 ether);
        vm.deal(address(this), 100 ether);
        wbnb.deposit{value: 10 ether}();
        wbnb.transfer(address(pair), 10 ether);
        pair.sync();
        tok.setPair(address(pair), 300); // 3% each way

        address impl = address(new SealedBondCalls());
        calls = SealedBondCalls(payable(LibClone.clone(impl)));
        tok.mint(address(calls), POT);
        calls.initialize(address(launch), address(tok), address(pair), vault, poster, POT);
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
    }

    /// @dev Someone buys `bnb` worth, pushing the price up.
    function _pump(uint256 bnb) internal {
        address whale = address(0x3A1E);
        vm.deal(whale, bnb);
        vm.startPrank(whale);
        wbnb.deposit{value: bnb}();
        wbnb.transfer(address(pair), bnb);
        (uint112 a, uint112 b,) = pair.getReserves();
        bool tokIs0 = pair.token0() == address(tok);
        (uint256 rT, uint256 rB) = tokIs0 ? (uint256(a), uint256(b)) : (uint256(b), uint256(a));
        uint256 out = (bnb * 997 * rT) / (rB * 1000 + bnb * 997);
        if (tokIs0) pair.swap(out, 0, whale, "");
        else pair.swap(0, out, whale, "");
        vm.stopPrank();
    }

    function test_callBuysAndLocks() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        SealedBondCalls.Call memory c = calls.getCall(id);
        assertEq(c.caller, alice);
        assertEq(c.stake, 1 ether);
        assertGt(c.tokens, 0);
        assertEq(tok.balanceOf(address(calls)), POT + c.tokens);
        (uint32 n,,,) = calls.records(alice);
        assertEq(n, 1);
    }

    function test_rejects() public {
        vm.startPrank(alice);
        vm.expectRevert(SealedBondCalls.TooSmall.selector);
        calls.call{value: 0.009 ether}(200, 0);
        vm.expectRevert(SealedBondCalls.BadTarget.selector);
        calls.call{value: 1 ether}(199, 0);
        vm.expectRevert(SealedBondCalls.BadTarget.selector);
        calls.call{value: 1 ether}(1001, 0);
        vm.stopPrank();
        launch.setPhase(3);
        vm.prank(alice);
        vm.expectRevert(SealedBondCalls.ClosedToCalls.selector);
        calls.call{value: 1 ether}(200, 0);
    }

    function test_hitPaysTokensAndWholePotWhenAlone() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        uint256 locked = calls.getCall(id).tokens;
        _pump(8 ether); // price well past 2x
        vm.warp(block.timestamp + 1 hours);
        calls.startCheck(id);
        vm.expectRevert(SealedBondCalls.CheckNotReady.selector);
        calls.hit(id);
        vm.warp(block.timestamp + 31 minutes);
        calls.hit(id);
        assertEq(tok.balanceOf(alice), locked + POT); // alone: the whole pot
        assertEq(calls.pot(), 0);
        (, uint32 hits,,) = calls.records(alice);
        assertEq(hits, 1);
    }

    function test_hitBelowTargetReverts() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(300, 0);
        _pump(2 ether);
        calls.startCheck(id);
        vm.warp(block.timestamp + 40 minutes);
        vm.expectRevert(SealedBondCalls.TargetNotReached.selector);
        calls.hit(id);
    }

    function test_quickPumpCannotClaim() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        calls.startCheck(id);
        vm.warp(block.timestamp + 29 minutes);
        _pump(10 ether); // a buy that doubles the pool a minute before the check ends
        vm.warp(block.timestamp + 1 minutes);
        vm.expectRevert(SealedBondCalls.TargetNotReached.selector);
        calls.hit(id);
    }

    function test_rewardSplitByWeight() public {
        vm.prank(alice);
        uint256 a = calls.call{value: 1 ether}(200, 0); // weight rate 1 x 100
        vm.prank(bob);
        calls.call{value: 1 ether}(300, 0); // weight rate 1 x 200
        // Both open for the same time: alice's share of the pot = 100 / (100 + 200) = 1/3.
        _pump(10 ether);
        calls.startCheck(a);
        vm.warp(block.timestamp + 31 minutes);
        uint256 before = tok.balanceOf(alice);
        uint256 locked = calls.getCall(a).tokens;
        calls.hit(a);
        uint256 reward = tok.balanceOf(alice) - before - locked;
        assertApproxEqRel(reward, POT / 3, 0.01e18);
        assertEq(calls.pot(), POT - reward);
    }

    function test_leaveNobodyAfterKeepsAll() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        vm.prank(alice);
        calls.leave(id, 0);
        uint256 p = calls.getCall(id).proceeds;
        uint256 before = alice.balance;
        vm.prank(poster);
        calls.postBuyers(id, bytes32(0), 0);
        assertEq(alice.balance - before, p);
    }

    function test_leaveInProfitSplitsWithBuyers() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(500, 0);
        _pump(5 ether);
        vm.prank(alice);
        calls.leave(id, 0);
        SealedBondCalls.Call memory c = calls.getCall(id);
        assertGt(c.proceeds, 1 ether);

        // Two buyers: bob weight 3, carol weight 1.
        address carol = address(0xCA201);
        bytes32 lb = keccak256(abi.encode(address(calls), id, bob, uint256(3)));
        bytes32 lc = keccak256(abi.encode(address(calls), id, carol, uint256(1)));
        bytes32 root = lb < lc ? keccak256(abi.encodePacked(lb, lc)) : keccak256(abi.encodePacked(lc, lb));
        uint256 before = alice.balance;
        vm.prank(poster);
        calls.postBuyers(id, root, 4);
        assertEq(alice.balance - before, 0.9 ether);
        uint256 part = c.proceeds - 0.9 ether;

        bytes32[] memory pb = new bytes32[](1);
        pb[0] = lc;
        uint256 bb = bob.balance;
        calls.claimBuyer(id, bob, 3, pb);
        assertEq(bob.balance - bb, (part * 3) / 4);
        vm.expectRevert(SealedBondCalls.AlreadyClaimed.selector);
        calls.claimBuyer(id, bob, 3, pb);
        bytes32[] memory pc = new bytes32[](1);
        pc[0] = lb;
        vm.expectRevert(SealedBondCalls.BadProof.selector);
        calls.claimBuyer(id, carol, 2, pc);
        calls.claimBuyer(id, carol, 1, pc);
        assertEq(carol.balance, part / 4);
    }

    function test_callerCutSlides() public view {
        assertEq(calls.callerCut(1 ether, 2 ether), 0.9 ether);
        assertEq(calls.callerCut(1 ether, 1 ether), 0.9 ether);
        assertEq(calls.callerCut(1 ether, 0.5 ether), 0.25 ether + 0.1 ether); // 70% of 0.5
        assertEq(calls.callerCut(1 ether, 0), 0);
    }

    function test_listExpiresToVault() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        vm.prank(alice);
        calls.leave(id, 0);
        uint256 p = calls.getCall(id).proceeds;
        vm.expectRevert(SealedBondCalls.ListWindowOpen.selector);
        calls.expireList(id);
        vm.warp(block.timestamp + 3 days + 1);
        vm.prank(poster);
        vm.expectRevert(SealedBondCalls.ListWindowClosed.selector);
        calls.postBuyers(id, bytes32(0), 0);
        uint256 before = alice.balance;
        calls.expireList(id);
        uint256 cut = calls.callerCut(1 ether, p);
        assertEq(alice.balance - before, cut);
        assertEq(vault.balance, p - cut);
    }

    function test_devBreakSettlesOpenCalls() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        vm.expectRevert(SealedBondCalls.NotBroken.selector);
        calls.settleBroken(id, 0);
        launch.setPhase(3);
        vm.prank(bob);
        calls.settleBroken(id, 0);
        SealedBondCalls.Call memory c = calls.getCall(id);
        assertTrue(c.broken);
        (,,, uint32 broken) = calls.records(alice);
        assertEq(broken, 1);
        vm.prank(alice);
        vm.expectRevert(SealedBondCalls.NotOpen.selector);
        calls.leave(id, 0);
    }

    function test_onlyCallerLeaves_onlyPosterPosts() public {
        vm.prank(alice);
        uint256 id = calls.call{value: 1 ether}(200, 0);
        vm.prank(bob);
        vm.expectRevert(SealedBondCalls.NotCaller.selector);
        calls.leave(id, 0);
        vm.prank(alice);
        calls.leave(id, 0);
        vm.prank(bob);
        vm.expectRevert(SealedBondCalls.NotPoster.selector);
        calls.postBuyers(id, bytes32(0), 0);
    }

    receive() external payable {}
}
