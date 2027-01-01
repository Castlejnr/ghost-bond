// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {IPortal} from "src/flap/IPortal.sol";
import {SealedBondLauncher, BondConfig} from "src/devbond/SealedBondLauncher.sol";
import {SealedBondLauncherFactory} from "src/devbond/SealedBondLauncherFactory.sol";

/// @notice The real Ghost Bond launch on BNB Testnet, in one go: create the Sealed Dev Bond Launcher through the
///         Portal with the dev's bond proof, then (unless FILL_RAISE=false) fill the raise, which launches the
///         Pool Launch token with the Ghost Dividends vault in its VAULT slot.
///
///         Env: LAUNCHER_FACTORY (the Sealed Dev Bond factory to launch on), BOND_FILE (the dev's bond-proof.json,
///         made for the wallet that runs this script), optional LAUNCH_FILE (default script/launch.json),
///         optional FILL_RAISE (default true).
///         Flap must have switched the Launcher factory on (Portal.setLauncherFactoryMultiplier) first.
contract LaunchGhostBond is Script {
    using stdJson for string;

    address internal constant PORTAL = 0x000042108465206185A077Edc3F3fd2b49060000;
    address internal constant TOKEN_IMPL = 0x7777c57ff7dc441c1715b2e36fa581c48B782222;

    struct Result {
        address launcher;
        address token;
        address vault;
    }

    function run() external returns (Result memory r) {
        address factory = vm.envAddress("LAUNCHER_FACTORY");
        string memory launch = vm.readFile(vm.envOr("LAUNCH_FILE", string("script/launch.json")));
        string memory bond = vm.readFile(vm.envString("BOND_FILE"));
        r = go(factory, launch, bond, msg.sender, vm.envOr("FILL_RAISE", true));
    }

    /// @dev Also called by the fork dry run, with the same files.
    function go(address factory, string memory launch, string memory bond, address dev, bool fill)
        public
        returns (Result memory r)
    {
        require(dev == bond.readAddress(".creator"), "bond-proof.json was made for another wallet: make it for the launch wallet");
        BondConfig memory c = config(launch, bond);
        c.salt = mineSalt(keccak256(abi.encode(dev, block.timestamp, c.commitment)));
        uint256 stake = launch.readUint(".stake");
        uint256 fee = SealedBondLauncherFactory(factory).quoteCreationFee();
        uint256 need = fee + stake + (fill ? c.targetRaise : 0);
        console.log("Launch wallet", dev);
        console.log("Needs (wei, before gas)", need);
        console.log("Has   (wei)", dev.balance);
        require(dev.balance > need, "the launch wallet doesn't hold enough tBNB for the stake, fees and raise");

        vm.startBroadcast(dev);
        r.launcher = IPortal(PORTAL).newLauncher{value: fee + stake}(factory, abi.encode(c));
        if (fill) SealedBondLauncher(payable(r.launcher)).contribute{value: c.targetRaise}();
        vm.stopBroadcast();

        console.log("Launcher", r.launcher);
        if (fill) {
            r.token = SealedBondLauncher(payable(r.launcher)).token();
            (r.vault,) = IPortal(PORTAL).getLaunchVault(r.token);
            console.log("Token", r.token);
            console.log("Ghost Dividends vault", r.vault);
        }
    }

    function config(string memory launch, string memory bond) public pure returns (BondConfig memory c) {
        c.name = launch.readString(".name");
        c.symbol = launch.readString(".symbol");
        c.meta = launch.readString(".meta");
        c.targetRaise = launch.readUint(".targetRaise");
        c.saleDuration = launch.readUint(".saleDuration");
        c.bondBps = uint16(launch.readUint(".bondBps"));
        c.lockDuration = uint64(launch.readUint(".lockDuration"));
        c.slashBps = uint16(launch.readUint(".slashBps"));
        c.noteSize = launch.readUint(".noteSize");
        c.epochLength = launch.readUint(".epochLength");
        c.voucherRewardBps = uint16(launch.readUint(".voucherRewardBps"));
        c.vaultTaxBps = uint16(launch.readUint(".vaultTaxBps"));
        c.revealOnBreak = launch.readBool(".revealOnBreak");
        c.buyTaxBps = uint16(launch.readUint(".buyTaxBps"));
        c.sellTaxBps = uint16(launch.readUint(".sellTaxBps"));
        c.taxDuration = uint32(launch.readUint(".taxDuration"));
        c.devTaxBps = uint16(launch.readUint(".devTaxBps"));
        c.burnTaxBps = uint16(launch.readUint(".burnTaxBps"));
        c.lpTaxBps = uint16(launch.readUint(".lpTaxBps"));
        c.devShareHeld = launch.readBool(".devShareHeld");
        c.callerPotBps = uint16(launch.readUint(".callerPotBps"));
        c.commitment = bond.readUint(".commitment");
        c.xIdMax = bond.readUint(".xIdMax");
        c.repId = bond.readUint(".repId");
        c.ethosMinScore = uint16(bond.readUint(".ethosMinScore"));
        c.ethosTimestamp = uint64(bond.readUint(".ethosTimestamp"));
        c.xSource = uint8(bond.readUint(".xSource"));
        c.xTimestamp = uint64(bond.readUint(".xTimestamp"));
        c.minFollowers = uint32(bond.readUint(".minFollowers"));
        c.minPosts = uint32(bond.readUint(".minPosts"));
        c.burnedRoot = bond.readUint(".burnedRoot");
        c.proof = bond.readBytes(".proof");
    }

    /// @dev The Portal requires the token address (an EIP-1167 clone of TOKEN_IMPL, CREATE2 from the Portal) to end
    ///      in 0x7777. Mined in reused scratch memory.
    function mineSalt(bytes32 seed) public pure returns (bytes32 salt) {
        bytes32 codeHash = keccak256(
            abi.encodePacked(hex"3d602d80600a3d3981f3363d3d373d3d3d363d73", TOKEN_IMPL, hex"5af43d82803e903d91602b57fd5bf3")
        );
        address portal = PORTAL;
        uint256 i = uint256(seed) & ~uint256(type(uint64).max);
        uint256 found;
        assembly {
            let ptr := mload(0x40)
            mstore8(ptr, 0xff)
            mstore(add(ptr, 0x01), shl(96, portal))
            mstore(add(ptr, 0x35), codeHash)
            for {} 1 { i := add(i, 1) } {
                mstore(add(ptr, 0x15), i)
                if eq(and(keccak256(ptr, 0x55), 0xffff), 0x7777) {
                    found := i
                    break
                }
            }
        }
        salt = bytes32(found);
    }
}
