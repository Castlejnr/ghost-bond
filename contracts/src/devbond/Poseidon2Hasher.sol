// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {LibPoseidon2Yul} from "./lib/LibPoseidon2Yul.sol";

/// @notice Poseidon2 over BN254 (t = 4), the same hash as Noir's `poseidon::poseidon2::Poseidon2::hash`,
///         behind an external interface so the burned list stays under the contract size limit.
contract Poseidon2Hasher {
    function hash_2(uint256 x, uint256 y) external pure returns (uint256) {
        return LibPoseidon2Yul.hash_2(x, y);
    }

    function hash_3(uint256 x, uint256 y, uint256 z) external pure returns (uint256) {
        return LibPoseidon2Yul.hash_3(x, y, z);
    }
}
