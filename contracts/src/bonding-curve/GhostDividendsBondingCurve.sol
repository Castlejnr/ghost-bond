// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {VaultBaseV2} from "./flap/VaultBaseV2.sol";
import {VaultFactoryBaseV2} from "./flap/VaultFactoryBaseV2.sol";
import {IVaultFactoryValidationV2} from "./flap/IVaultFactory.sol";
import {
    VaultUISchema,
    VaultMethodSchema,
    VaultDataSchema,
    FieldDescriptor,
    ApproveAction
} from "./flap/IVaultSchemasV1.sol";
import {GhostDividendsCore} from "../GhostDividendsCore.sol";
import {BeaconProxy} from "@openzeppelin/proxy/beacon/BeaconProxy.sol";
import {UpgradeableBeacon} from "@openzeppelin/proxy/beacon/UpgradeableBeacon.sol";

/// @title GhostDividendsVault (bonding-curve flavour)
/// @notice Ghost Dividends for tokens launched on the Flap bonding curve via
///         `VaultPortal.newTokenV6WithVault`. All logic lives in GhostDividendsCore.
contract GhostDividendsVault is GhostDividendsCore, VaultBaseV2 {
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address _taxToken, uint256 _noteSize, uint256 _epochLength, address _triggerService)
        external
        initializer
    {
        __GhostDividends_init(_taxToken, _noteSize, _epochLength, _triggerService);
    }

    function description() public view override returns (string memory) {
        if (_notes.length == 0) {
            return unicode"Ghost Dividends: shield tokens to earn tax dividends you can claim privately to any wallet. / 幽灵分红：存入代币赚取税收分红，可匿名领取到任意钱包。";
        }
        return unicode"Ghost Dividends: tax dividends are split per epoch and claimed with ring signatures, so payouts can't be traced to holders. / 幽灵分红：税收按周期分配，使用环签名领取，分红无法追溯到持有人。";
    }

    function vaultUISchema() public pure override returns (VaultUISchema memory schema) {
        schema.vaultType = "GhostDividendsVault";
        schema.description = unicode"Shield tokens in fixed-size notes to earn the token's tax as BNB dividends. "
            unicode"Claims use a ring signature, so the payout wallet can't be linked to the holder. / "
            unicode"以固定份额存入代币，赚取代币税收的 BNB 分红。领取使用环签名，领取钱包无法与持有人关联。";

        schema.methods = new VaultMethodSchema[](5);

        schema.methods[0].name = "vaultStatus";
        schema.methods[0].description = unicode"Current epoch, next close time, notes and pool. / 当前周期、下次结算时间、份额和资金池。";
        schema.methods[0].inputs = new FieldDescriptor[](0);
        schema.methods[0].outputs = new FieldDescriptor[](8);
        schema.methods[0].outputs[0] = FieldDescriptor("epoch", "uint256", "Current epoch", 0);
        schema.methods[0].outputs[1] = FieldDescriptor("nextCloseAt", "time", "Next epoch close", 0);
        schema.methods[0].outputs[2] = FieldDescriptor("earningNotes", "uint256", "Notes earning now", 0);
        schema.methods[0].outputs[3] = FieldDescriptor("waitingNotes", "uint256", "Notes earning from next epoch", 0);
        schema.methods[0].outputs[4] = FieldDescriptor("poolThisEpoch", "uint256", "BNB pooled for this epoch", 18);
        schema.methods[0].outputs[5] = FieldDescriptor("claimableEpoch", "uint256", "Epoch open for claims", 0);
        schema.methods[0].outputs[6] = FieldDescriptor("sharePerNote", "uint256", "BNB per note in that epoch", 18);
        schema.methods[0].outputs[7] = FieldDescriptor("claimsMade", "uint256", "Claims made in that epoch", 0);
        schema.methods[0].approvals = new ApproveAction[](0);

        schema.methods[1].name = "noteSize";
        schema.methods[1].description = unicode"Tokens per shielded note. / 每份额的代币数量。";
        schema.methods[1].inputs = new FieldDescriptor[](0);
        schema.methods[1].outputs = new FieldDescriptor[](1);
        schema.methods[1].outputs[0] = FieldDescriptor("noteSize", "uint256", "Tokens per note", 18);
        schema.methods[1].approvals = new ApproveAction[](0);

        schema.methods[2].name = "closeEpoch";
        schema.methods[2].description = unicode"Close the epoch once it is due (anyone can call). / 周期到期后结算（任何人可调用）。";
        schema.methods[2].inputs = new FieldDescriptor[](0);
        schema.methods[2].outputs = new FieldDescriptor[](0);
        schema.methods[2].approvals = new ApproveAction[](0);
        schema.methods[2].isWriteMethod = true;

        schema.methods[3].name = "unshield";
        schema.methods[3].description = unicode"Take a note's tokens back to its owner. / 取回份额代币到所有者。";
        schema.methods[3].inputs = new FieldDescriptor[](1);
        schema.methods[3].inputs[0] = FieldDescriptor("noteId", "uint256", "Note id", 0);
        schema.methods[3].outputs = new FieldDescriptor[](0);
        schema.methods[3].approvals = new ApproveAction[](0);
        schema.methods[3].isWriteMethod = true;

        schema.methods[4].name = "totalClaimed";
        schema.methods[4].description = unicode"BNB paid out through ghost claims. / 通过匿名领取支付的 BNB 总额。";
        schema.methods[4].inputs = new FieldDescriptor[](0);
        schema.methods[4].outputs = new FieldDescriptor[](1);
        schema.methods[4].outputs[0] = FieldDescriptor("total", "uint256", "Total BNB claimed", 18);
        schema.methods[4].approvals = new ApproveAction[](0);
    }
}

/// @title GhostDividendsFactory
/// @notice Beacon-backed factory the Flap VaultPortal calls to create a Ghost Dividends vault for a new token.
contract GhostDividendsFactory is VaultFactoryBaseV2 {
    address public immutable beacon;
    /// @notice Flap Trigger service wired into every vault (zero = manual closes only).
    address public immutable triggerService;

    constructor(address _triggerService) {
        GhostDividendsVault impl = new GhostDividendsVault();
        beacon = address(new UpgradeableBeacon(address(impl)));
        triggerService = _triggerService;
    }

    /// @param vaultData ABI-encoded `(uint256 noteSize, uint256 epochLength)`.
    function newVault(address taxToken, address, address, bytes calldata vaultData)
        external
        override
        returns (address vault)
    {
        require(msg.sender == _getVaultPortal(), unicode"Only VaultPortal / 仅限 VaultPortal 调用");
        (uint256 noteSize, uint256 epochLength) = abi.decode(vaultData, (uint256, uint256));
        vault = address(
            new BeaconProxy(
                beacon,
                abi.encodeCall(GhostDividendsVault.initialize, (taxToken, noteSize, epochLength, triggerService))
            )
        );
    }

    function isQuoteTokenSupported(address quoteToken) external pure override returns (bool supported) {
        supported = quoteToken == address(0);
    }

    function upgradeVaultImplementation(address newImplementation) external {
        require(msg.sender == _getGuardian(), unicode"Only Guardian / 仅限 Guardian");
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
    }

    function lockVaultUpgrades() external {
        require(msg.sender == _getGuardian(), unicode"Only Guardian / 仅限 Guardian");
        UpgradeableBeacon(beacon).renounceOwnership();
    }

    function isVaultUpgradesLocked() external view returns (bool) {
        return UpgradeableBeacon(beacon).owner() == address(0);
    }

    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }

    function _validateBeforeLaunch(IVaultFactoryValidationV2.LaunchValidationDataV1 memory data)
        internal
        pure
        override
        returns (bool success, string memory reason)
    {
        if (data.quoteToken != address(0)) {
            return (false, "Ghost Dividends supports native BNB only.");
        }
        if (data.vaultBps == 0) {
            return (false, "Ghost Dividends needs a tax share sent to the vault.");
        }
        return (true, "");
    }

    function vaultDataSchema() public pure override returns (VaultDataSchema memory schema) {
        schema.description = unicode"Creates a Ghost Dividends vault: holders shield tokens in fixed-size notes and claim the "
            unicode"token's tax as BNB dividends with ring signatures, to wallets that can't be linked to them. / "
            unicode"创建幽灵分红金库：持有人以固定份额存入代币，使用环签名将税收 BNB 分红领取到无法关联的钱包。";
        schema.fields = new FieldDescriptor[](2);
        schema.fields[0] = FieldDescriptor("noteSize", "uint256", "Tokens per shielded note", 18);
        schema.fields[1] = FieldDescriptor("epochLength", "uint256", "Seconds per dividend epoch (600 to 2592000)", 0);
        schema.isArray = false;
    }
}
