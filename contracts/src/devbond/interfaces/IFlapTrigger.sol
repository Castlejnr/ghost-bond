// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

/// @notice Subset of Flap's IFlapTriggerService (FlapVaultExample/src/flap/IFlapTriggerService.sol).
///         Execution happens some time AFTER `executeAfter`, never before; callback gas is capped (2M).
interface IFlapTriggerServiceLite {
    function getFee() external view returns (uint256);

    function requestTrigger(uint64 executeAfter) external payable returns (uint256 requestId);
}

interface ITriggerReceiverLite {
    function trigger(uint256 requestId) external;
}
