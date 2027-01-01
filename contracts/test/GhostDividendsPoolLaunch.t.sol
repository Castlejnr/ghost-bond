// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {GhostDividendsTestBase} from "./GhostDividendsBase.t.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {GhostDividendsPoolVault, GhostDividendsPoolFactory} from "src/GhostDividendsPoolLaunch.sol";
import {IPortalTypes} from "src/flap/IPortal.sol";
import {Distribution, DistributionTarget} from "src/flap/Distribution.sol";

/// Pool Launch flavour (pl-v1): the Direct Launch Portal (Hub) calls
/// newVault(token, creator, launchKind, abi.encode(CreateTaxTokenParams, Distribution)).
contract GhostDividendsPoolLaunchTest is GhostDividendsTestBase {
    address constant HUB = 0x000042108465206185A077Edc3F3fd2b49060000;
    GhostDividendsPoolFactory factory;

    function _launchParams(address vaultFactory, bytes memory vaultData, address quote)
        internal
        pure
        returns (bytes memory)
    {
        IPortalTypes.CreateTaxTokenParams memory p;
        p.name = "Ghost";
        p.symbol = "GHOST";
        p.totalSupply = 1_000_000_000e18;
        p.quoteToken = quote;
        p.poolQuote = 1 ether;
        p.poolToken = 800_000_000e18;
        p.buyTaxRate = 300;
        p.sellTaxRate = 300;
        p.feeConfigs = new IPortalTypes.FeeConfig[](1);
        p.feeConfigs[0] = IPortalTypes.FeeConfig({
            feeType: IPortalTypes.FeeSlotType.VAULT,
            bps: 10000,
            configData: abi.encode(IPortalTypes.FeeConfigVault({vaultFactory: vaultFactory, vaultData: vaultData}))
        });
        Distribution memory d;
        d.target = DistributionTarget.NONE;
        return abi.encode(p, d);
    }

    function _deploy(address trigger) internal override returns (GhostDividendsCore v) {
        factory = new GhostDividendsPoolFactory(trigger);
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours), address(0));
        vm.startPrank(HUB);
        v = GhostDividendsCore(payable(factory.newVault(address(token), address(this), 0, lp)));
        vm.stopPrank();
    }

    function test_onlyHubCanCreate() public {
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours), address(0));
        vm.expectRevert(abi.encodeWithSignature("NotHub(address)", address(this)));
        factory.newVault(address(0xBEEF), address(this), 0, lp);
    }

    function test_rejectsErc20Quote() public {
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours), address(0xCAFE));
        vm.startPrank(HUB);
        vm.expectRevert(abi.encodeWithSignature("UnsupportedQuoteToken(address)", address(0xCAFE)));
        factory.newVault(address(0xBEEF), address(this), 0, lp);
        vm.stopPrank();
    }

    function test_rejectsBadVaultData() public {
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE), address(0));
        vm.startPrank(HUB);
        vm.expectRevert(bytes(unicode"Bad vault data / 金库参数无效"));
        factory.newVault(address(0xBEEF), address(this), 0, lp);
        vm.stopPrank();
    }

    function test_factoryRules() public view {
        assertEq(factory.factorySpecVersion(), "pl-v1");
        assertTrue(factory.isQuoteTokenSupported(address(0)));
        assertFalse(factory.isQuoteTokenSupported(address(1)));
        assertEq(factory.vaultDataSchema().fields.length, 4);
        assertEq(factory.tokenCreationPolicies().length, 1);
        assertEq(GhostDividendsPoolVault(payable(address(vault))).vaultUISchema().methods.length, 5);
    }

    function test_onlyGuardianUpgrades() public {
        address impl = address(new GhostDividendsPoolVault());
        vm.expectRevert(abi.encodeWithSignature("NotGuardian(address)", address(this)));
        factory.upgradeVaultImplementation(impl);
    }

    function _devShareVault(uint256 bps, address to) internal returns (GhostDividendsPoolVault v) {
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours, bps, to), address(0));
        vm.startPrank(HUB);
        v = GhostDividendsPoolVault(payable(factory.newVault(address(0xD0E5), address(this), 0, lp)));
        vm.stopPrank();
    }

    function _pay(address from, address to, uint256 amount) internal {
        vm.deal(from, amount);
        vm.prank(from);
        (bool ok,) = to.call{value: amount}("");
        assertTrue(ok);
    }

    /// No dev share: every wei goes to holders, as before (64-byte and 128-byte forms alike).
    function test_devShare_zeroKeepsEverythingForHolders() public {
        assertEq(vault.devShareBps(), 0);
        _pay(makeAddr("tax"), address(vault), 1 ether);
        assertEq(vault.pendingRevenue(), 1 ether);
        assertEq(vault.devShareOwed(), 0);
        GhostDividendsPoolVault v = _devShareVault(0, address(0));
        _pay(makeAddr("tax"), address(v), 1 ether);
        assertEq(v.pendingRevenue(), 1 ether);
        assertEq(v.devShareTo(), address(0));
    }

    /// 20% dev share: booked apart from the round, pulled only by the launcher, forfeits go to holders.
    function test_devShare_bookPullForfeit() public {
        address desk = makeAddr("bond-launcher");
        GhostDividendsPoolVault v = _devShareVault(2000, desk);
        _pay(makeAddr("tax"), address(v), 1 ether);
        assertEq(v.devShareOwed(), 0.2 ether);
        assertEq(v.pendingRevenue(), 0.8 ether);
        assertEq(v.totalReceived(), 1 ether);
        assertEq(v.totalDevShare(), 0.2 ether);

        // BNB from the launcher (forfeits, a returned share) goes wholly to holders
        _pay(desk, address(v), 0.5 ether);
        assertEq(v.pendingRevenue(), 1.3 ether);
        assertEq(v.devShareOwed(), 0.2 ether);

        vm.expectRevert(bytes(unicode"Not the dev share address / 非开发者份额地址"));
        v.pullDevShare();
        vm.expectRevert(bytes(unicode"Not the dev share address / 非开发者份额地址"));
        v.forfeitDevShare();

        uint256 before = desk.balance;
        vm.prank(desk);
        assertEq(v.pullDevShare(), 0.2 ether);
        assertEq(desk.balance - before, 0.2 ether);
        assertEq(v.devShareOwed(), 0);

        _pay(makeAddr("tax"), address(v), 1 ether);
        vm.prank(desk);
        assertEq(v.forfeitDevShare(), 0.2 ether);
        assertEq(v.devShareOwed(), 0);
        assertEq(v.pendingRevenue(), 1.3 ether + 1 ether); // 0.8 + 0.2 forfeited
        assertEq(address(v).balance, v.pendingRevenue());
    }

    /// Rounding stays with holders, and a launcher that can't receive keeps its share booked.
    function test_devShare_roundingAndFailedPull() public {
        GhostDividendsPoolVault v = _devShareVault(3333, address(new Refuser()));
        _pay(makeAddr("tax"), address(v), 7);
        assertEq(v.devShareOwed(), 2); // 7 * 3333 / 10000 = 2.33
        assertEq(v.pendingRevenue(), 5);
        vm.prank(v.devShareTo());
        vm.expectRevert(bytes(unicode"Dev share transfer failed / 开发者份额转账失败"));
        v.pullDevShare();
        assertEq(v.devShareOwed(), 2);
    }

    function test_devShare_limits() public {
        bytes memory lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours, uint256(10_000), address(1)), address(0));
        vm.startPrank(HUB);
        vm.expectRevert(bytes(unicode"Dev share too high / 开发者份额过高"));
        factory.newVault(address(0xD0E6), address(this), 0, lp);
        lp = _launchParams(address(factory), abi.encode(NOTE, 1 hours, uint256(1000), address(0)), address(0));
        vm.expectRevert(bytes(unicode"No dev share address / 缺少开发者份额地址"));
        factory.newVault(address(0xD0E7), address(this), 0, lp);
        lp = _launchParams(address(factory), abi.encodePacked(abi.encode(NOTE, 1 hours), uint256(1)), address(0));
        vm.expectRevert(bytes(unicode"Bad vault data / 金库参数无效"));
        factory.newVault(address(0xD0E8), address(this), 0, lp);
        vm.stopPrank();
    }

    /// A launcher (e.g. Sealed Dev Bond) can push penalty BNB in with a plain transfer;
    /// it is pooled and paid out exactly like tax.
    function test_extraInflowPaidLikeTax() public {
        _standardSetup();
        address launcher = makeAddr("sealed-dev-bond");
        vm.deal(launcher, 5 ether);
        vm.startPrank(launcher);
        (bool ok,) = address(vault).call{value: 5 ether}("");
        vm.stopPrank();
        assertTrue(ok);
        _close(vault);
        (uint256 rev,, uint256 el,,,,,) = vault.getEpoch(3);
        assertEq(el, 5);
        assertEq(rev, 5 ether + 3 ether); // penalty + all of epoch 2 unclaimed
    }
}

contract Refuser {
    receive() external payable {
        revert("no");
    }
}
