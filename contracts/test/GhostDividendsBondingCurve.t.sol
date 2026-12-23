// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {GhostDividendsTestBase} from "./GhostDividendsBase.t.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {GhostDividendsVault, GhostDividendsFactory} from "src/bonding-curve/GhostDividendsBondingCurve.sol";

/// Bonding-curve flavour: the VaultPortal calls newVault(taxToken, quote, creator, vaultData).
contract GhostDividendsBondingCurveTest is GhostDividendsTestBase {
    address constant VAULT_PORTAL_TESTNET = 0x027e3704fC5C16522e9393d04C60A3ac5c0d775f;
    GhostDividendsFactory factory;

    function _deploy(address trigger) internal override returns (GhostDividendsCore v) {
        factory = new GhostDividendsFactory(trigger);
        vm.startPrank(VAULT_PORTAL_TESTNET);
        v = GhostDividendsCore(
            payable(factory.newVault(address(token), address(0), address(this), abi.encode(NOTE, 1 hours)))
        );
        vm.stopPrank();
    }

    function test_onlyPortalCanCreate() public {
        vm.expectRevert(bytes(unicode"Only VaultPortal / 仅限 VaultPortal 调用"));
        factory.newVault(address(token), address(0), address(this), abi.encode(NOTE, 1 hours));
    }

    function test_factoryRules() public view {
        assertTrue(factory.isQuoteTokenSupported(address(0)));
        assertFalse(factory.isQuoteTokenSupported(address(1)));
        assertEq(factory.vaultDataSchema().fields.length, 2);
        assertEq(GhostDividendsVault(payable(address(vault))).vaultUISchema().methods.length, 5);
        assertTrue(bytes(GhostDividendsVault(payable(address(vault))).description()).length > 0);
    }
}
