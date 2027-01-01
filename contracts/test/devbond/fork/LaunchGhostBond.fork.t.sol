// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";
import {Strings} from "@openzeppelin/utils/Strings.sol";
import {DevBondForkBase, ITaxTokenLike, ITaxProcessorLike} from "test/devbond/fork/ForkBase.sol";
import {DevBondForkAddresses} from "test/devbond/fork/ForkAddresses.sol";
import {SealedBondLauncher} from "src/devbond/SealedBondLauncher.sol";
import {SealedBondLauncherFactory} from "src/devbond/SealedBondLauncherFactory.sol";
import {IBondProofVerifier} from "src/devbond/interfaces/IBondInterfaces.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {LaunchGhostBond} from "script/LaunchGhostBond.s.sol";

interface IBurnRoot {
    function root() external view returns (uint256);
}

/// @notice Dry run of the real Ghost Bond launch against the DEPLOYED factories on the live BNB Testnet Portal,
///         with script/LaunchGhostBond.s.sol and script/launch.json exactly as the real run uses them.
///         Two stand-ins only: the admin prank that switches the Launcher factory on (Flap's step) and a mocked bond
///         verifier (the real proof comes from the dev's own X check). Then: tax flows in, a holder shields, a
///         round closes and pays, and a private claim pays a fresh wallet.
contract LaunchGhostBondDryRun is DevBondForkBase {
    using Strings for uint256;
    using Strings for address;

    address constant OPERATOR = 0xAd61041024cd2Cc9eaDBFc4f06B571B7d3A2af6d;
    address constant GHOST_FACTORY = 0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45;
    bytes32 constant MASTER = keccak256("dry-run holder ghost key");

    function _addrs() internal pure override returns (DevBondForkAddresses.Addrs memory) {
        return DevBondForkAddresses.bscTest();
    }

    function test_dryRun_realLaunchInOneGo() public {
        address factory = vm.envOr("LAUNCHER_FACTORY", address(0x98ee617b93044BB65b24d9b793b9086E986E0779));
        SealedBondLauncherFactory f = SealedBondLauncherFactory(factory);
        // The launch config gained the tax form and the caller pot: a factory deployed before that can't read it.
        // Until the next launcher redeploy (it waits on the X check keys) this test has nothing to run against.
        try f.listPoster() returns (address) {}
        catch {
            emit log("deployed launcher factory predates the caller bond; redeploy first");
            vm.skip(true);
        }
        assertEq(f.ghostVaultFactory(), GHOST_FACTORY, "launcher factory points at the fixed vault factory");
        (bool enabled,) = portal.launcherFactoryMultiplier(factory);
        emit log_named_uint("live: launcher factory switched on by Flap", enabled ? 1 : 0);
        emit log_named_decimal_uint("live: launch wallet balance (tBNB)", OPERATOR.balance, 18);

        // Stand-in 1: Flap switches the Launcher factory on.
        vm.prank(admin);
        portal.setLauncherFactoryMultiplier(factory, 10_000, true);
        // Stand-in 2: the bond proof (the real one comes from the dev's X check).
        vm.mockCall(f.bondVerifier(), abi.encodeWithSelector(IBondProofVerifier.verify.selector), abi.encode(true));

        string memory launch = vm.readFile("script/launch.json");
        string memory bond = string.concat(
            '{"creator":"', OPERATOR.toHexString(),
            '","commitment":"0x1d2b3c","repId":"0x5e6f70","ethosMinScore":0,"ethosTimestamp":"0","xSource":0,',
            '"xTimestamp":"0","minFollowers":0,"minPosts":0,"burnedRoot":"',
            IBurnRoot(f.burnList()).root().toString(), '","xIdMax":"1000","proof":"0x00"}'
        );
        vm.deal(OPERATOR, 3 ether);
        LaunchGhostBond s = new LaunchGhostBond();
        uint256 before = OPERATOR.balance;
        LaunchGhostBond.Result memory r = s.go(factory, launch, bond, OPERATOR, true);
        emit log_named_decimal_uint("launch cost: stake + fees + raise (tBNB, gas not counted)", before - OPERATOR.balance, 18);

        SealedBondLauncher l = SealedBondLauncher(payable(r.launcher));
        assertEq(uint256(l.phase()), 1, "launched");
        assertEq(uint16(uint160(r.token)), 0x7777, "vanity token");
        (, address vf) = portal.getLaunchVault(r.token);
        assertEq(vf, GHOST_FACTORY, "the token's vault came from the Ghost Dividends factory");
        assertGt(l.triggerRequestId(), 0, "bond release scheduled with Flap Trigger");
        emit log_named_address("token", r.token);
        emit log_named_address("vault", r.vault);

        GhostDividendsCore v = GhostDividendsCore(payable(r.vault));
        // A holder buys and shields two notes in round 1 (after the launch's anti-sniper window, as a real buyer would).
        vm.warp(vm.getBlockTimestamp() + 601);
        vm.roll(block.number + 20);
        vm.startPrank(trader);
        _buy(r.token, 1 ether);
        IERC20(r.token).approve(address(v), type(uint256).max);
        v.shield(_pubkeys(v, 0, 2));
        vm.stopPrank();
        uint256 e1 = v.currentEpoch();
        vm.warp(vm.getBlockTimestamp() + v.epochLength() + 1);
        v.closeEpoch(); // closes the round the notes were shielded in

        // Round 2: trading tax flows in (70% to this vault, 30% to Flap's dividends).
        uint256 b0 = address(v).balance;
        _generateTaxAndDispatch(r.token);
        assertGt(address(v).balance, b0, "tax reached the Ghost Dividends vault");
        emit log_named_decimal_uint("tax into the vault in round 2 (tBNB)", address(v).balance - b0, 18);
        vm.warp(vm.getBlockTimestamp() + v.epochLength() + 1);
        v.closeEpoch();
        uint256 e2 = e1 + 1;
        (, uint256 perNote, uint256 eligible,,,,,) = v.getEpoch(e2);
        assertEq(eligible, 2, "both notes earned");
        assertGt(perNote, 0, "round 2 paid each note");

        // A private claim of note 0 to a brand-new wallet, sent by anyone.
        uint256[] memory ring = new uint256[](2);
        ring[0] = 0;
        ring[1] = 1;
        address fresh = address(uint160(0xF2E5));
        (uint256 c0, uint256[] memory sv, uint256 ix, uint256 iy) = _sign(v, e2, ring, 0, 0, fresh);
        vm.prank(bob);
        v.claim(e2, ring, [ix, iy], c0, sv, fresh, 0);
        assertEq(fresh.balance, perNote, "the fresh wallet got one note's share");
        vm.expectRevert();
        vm.prank(bob);
        v.claim(e2, ring, [ix, iy], c0, sv, fresh, 0);
    }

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

    function _pubkeys(GhostDividendsCore v, uint256 start, uint256 count) internal returns (uint256[] memory) {
        string[] memory a = new string[](5);
        a[0] = "pubkeys";
        a[1] = vm.toString(MASTER);
        a[2] = address(v).toHexString();
        a[3] = start.toString();
        a[4] = count.toString();
        return abi.decode(_node(a), (uint256[]));
    }

    function _sign(GhostDividendsCore v, uint256 epoch, uint256[] memory ring, uint256 pos, uint256 noteIndex, address to)
        internal
        returns (uint256 c0, uint256[] memory s, uint256 ix, uint256 iy)
    {
        string memory ids;
        string memory pubs;
        for (uint256 i = 0; i < ring.length; i++) {
            (,,, uint256 px, uint256 py) = v.getNote(ring[i]);
            ids = string.concat(ids, i == 0 ? "" : ",", ring[i].toString());
            pubs = string.concat(pubs, i == 0 ? "" : ",", px.toString(), ",", py.toString());
        }
        (,,,,,, uint256 hx, uint256 hy) = v.getEpoch(epoch);
        string[] memory a = new string[](13);
        a[0] = "sign";
        a[1] = block.chainid.toString();
        a[2] = address(v).toHexString();
        a[3] = epoch.toString();
        a[4] = to.toHexString();
        a[5] = "0";
        a[6] = vm.toString(MASTER);
        a[7] = noteIndex.toString();
        a[8] = hx.toString();
        a[9] = hy.toString();
        a[10] = pos.toString();
        a[11] = ids;
        a[12] = pubs;
        (c0, s, ix, iy) = abi.decode(_node(a), (uint256, uint256[], uint256, uint256));
    }
}
