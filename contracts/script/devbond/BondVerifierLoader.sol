// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CommonBase} from "forge-std/Base.sol";
import {stdJson} from "forge-std/StdJson.sol";

/// @notice Deploys the bb-generated UltraHonk verifier from test/devbond/vectors/generated/verifier.linked.json
///         (made by devbond/verifier/link.mjs). Its external libraries go through the deterministic CREATE2
///         deployer with salt 0, so their addresses are fixed and already written into the verifier's code.
abstract contract BondVerifierLoader is CommonBase {
    using stdJson for string;

    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    string internal constant LINKED_VERIFIER = "test/devbond/vectors/generated/verifier.linked.json";
    /// @dev Runtime code of the deterministic deployer, for local test chains that lack it.
    bytes internal constant CREATE2_DEPLOYER_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";

    function _deployBondVerifier(bool allowEtch) internal returns (address verifier) {
        string memory j = vm.readFile(LINKED_VERIFIER);
        if (CREATE2_DEPLOYER.code.length == 0) {
            require(allowEtch, "no CREATE2 deployer on this chain");
            vm.etch(CREATE2_DEPLOYER, CREATE2_DEPLOYER_CODE);
        }
        uint256 n = j.readUint(".libCount");
        for (uint256 i; i < n; i++) {
            string memory k = string.concat(".libs[", vm.toString(i), "]");
            address at = j.readAddress(string.concat(k, ".address"));
            if (at.code.length == 0) {
                bytes memory init = j.readBytes(string.concat(k, ".initcode"));
                (bool ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(bytes32(0), init));
                require(ok && at.code.length > 0, "library deploy failed");
            }
        }
        bytes memory code = j.readBytes(".verifier");
        assembly {
            verifier := create(0, add(code, 32), mload(code))
        }
        require(verifier != address(0), "verifier deploy failed");
    }
}
