// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {GhostDividendsPoolFactory} from "src/GhostDividendsPoolLaunch.sol";

/// @notice Deploys the Ghost Dividends Pool Launch (pl-v1) vault factory.
/// @dev    TRIGGER_SERVICE (optional) wires the Flap Trigger service into every vault;
///         without it epochs are closed by anyone once due.
///
///   forge script script/DeployGhostDividends.s.sol --rpc-url $BSC_TESTNET_RPC --broadcast --private-key $DEPLOYER_KEY
contract DeployGhostDividends is Script {
    function run() external {
        address trigger = vm.envOr("TRIGGER_SERVICE", address(0));
        vm.startBroadcast();
        GhostDividendsPoolFactory factory = new GhostDividendsPoolFactory(trigger);
        vm.stopBroadcast();
        console.log("GhostDividendsPoolFactory:", address(factory));
        console.log("Beacon:", factory.beacon());
        console.log("Vault implementation:", factory.beaconImplementation());
        console.log("Trigger service:", trigger);
    }
}
