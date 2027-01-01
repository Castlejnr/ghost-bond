// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {SealedBondDesk} from "src/devbond/SealedBondDesk.sol";
import {SealedBondCalls} from "src/devbond/SealedBondCalls.sol";
import {SealedBondBurnList} from "src/devbond/SealedBondBurnList.sol";
import {Poseidon2Hasher} from "src/devbond/Poseidon2Hasher.sol";
import {SealedBondLauncherFactory} from "src/devbond/SealedBondLauncherFactory.sol";
import {BondVerifierLoader} from "script/devbond/BondVerifierLoader.sol";

interface IEip5267 {
    function eip712Domain()
        external
        view
        returns (bytes1, string memory, string memory, uint256, address, bytes32, uint256[] memory);

    function oracleKey() external view returns (address);
}

/// @notice Deploys the Sealed Dev Bond: the generated UltraHonk verifier and the Launcher factory.
/// @dev    Env (all optional):
///           GHOST_FACTORY    Ghost Dividends Pool Launch vault factory for the VAULT slot (zero = tax burned)
///           TRIGGER_SERVICE  Flap Trigger (default: BNB Testnet 0x560E…9Eb2)
///         The X Verifier's EIP-712 domain is read on-chain, so bond proofs are checked against the real one.
///
///   forge script script/DeploySealedBond.s.sol --rpc-url $BSC_TESTNET_RPC --broadcast --private-key $DEPLOYER_KEY
contract DeploySealedBond is Script, BondVerifierLoader {
    address constant HUB = 0x000042108465206185A077Edc3F3fd2b49060000;
    address constant GUARDIAN_TESTNET = 0x00004d58290854c5E9880F4b5B1993c6Ad8b0000;
    address constant X_VERIFIER_TESTNET = 0x236C4AF8e0674fB22a139DDE4C2A518CBA819932;
    address constant TRIGGER_TESTNET = 0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2;
    /// @dev Reclaim Protocol's public attestor (wss://attestor.reclaimprotocol.org), which signs the no-post X proof
    ///      and the Ethos score. It signs off-chain, so the same key works on any chain.
    address constant RECLAIM_ATTESTOR = 0x244897572368Eadf65bfBc5aec98D8e5443a9072;
    bytes32 constant TYPEHASH = keccak256("XGeneralProof(uint128 tweetId,string xHandle,uint128 xId,string substring)");
    bytes32 constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function run() external {
        require(block.chainid == 97, "BNB Testnet only");
        address ghost = vm.envOr("GHOST_FACTORY", address(0));
        address trigger = vm.envOr("TRIGGER_SERVICE", TRIGGER_TESTNET);

        (, string memory name, string memory version, uint256 chainId, address vc,,) =
            IEip5267(X_VERIFIER_TESTNET).eip712Domain();
        bytes32 domain =
            keccak256(abi.encode(DOMAIN_TYPEHASH, keccak256(bytes(name)), keccak256(bytes(version)), chainId, vc));
        vm.startBroadcast();
        address verifier = _deployBondVerifier(false);
        SealedBondBurnList burnList = new SealedBondBurnList(address(new Poseidon2Hasher()));
        SealedBondLauncherFactory factory = new SealedBondLauncherFactory(
            SealedBondLauncherFactory.Deps({
                hub: HUB,
                guardian: GUARDIAN_TESTNET,
                bondVerifier: verifier,
                xVerifier: X_VERIFIER_TESTNET,
                attestDomain: domain,
                attestTypeHash: TYPEHASH,
                ghostVaultFactory: ghost,
                triggerService: trigger,
                ethosAttestor: vm.envOr("ETHOS_ATTESTOR", RECLAIM_ATTESTOR),
                burnList: address(burnList),
                xCheckSigner: vm.envAddress("XCHECK_SIGNER"),
                deskImpl: address(new SealedBondDesk()),
                callsImpl: address(new SealedBondCalls()),
                listPoster: vm.envAddress("LIST_POSTER")
            })
        );
        burnList.bind(address(factory));
        vm.stopBroadcast();

        console.log("BondHonkVerifier:", verifier);
        console.log("SealedBondLauncherFactory:", address(factory));
        console.log("Launcher implementation:", factory.beaconImplementation());
        console.log("Ghost vault factory:", ghost);
        console.log("Trigger service:", trigger);
        console.log("Ethos and X attestor (Reclaim):", factory.ethosAttestor());
        console.log("Burned list:", address(burnList));
        console.log("Bond desk implementation:", factory.deskImpl());
        console.log("Calls implementation:", factory.callsImpl());
        console.log("Buyer list poster:", factory.listPoster());
        console.log("Poseidon2 hasher:", address(burnList.hasher()));
        console.log("X Verifier oracle:", IEip5267(X_VERIFIER_TESTNET).oracleKey());
        console.logBytes32(domain);
    }
}
