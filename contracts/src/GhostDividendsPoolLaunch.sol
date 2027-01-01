// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {DirectLaunchVaultBase} from "src/flap/DirectLaunchVaultBase.sol";
import {DirectLaunchVaultFactoryBase} from "src/flap/DirectLaunchVaultFactoryBase.sol";
import {IPortalTypes} from "src/flap/IPortal.sol";
import {Distribution} from "src/flap/Distribution.sol";
import {
    VaultUISchema,
    VaultMethodSchema,
    VaultDataSchema,
    FieldDescriptor,
    ApproveAction,
    FactoryPolicy
} from "src/flap/IVaultSchemas.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {LibClone} from "solady/utils/LibClone.sol";
import {UpgradeableBeacon} from "solady/utils/UpgradeableBeacon.sol";

/// @title GhostDividendsPoolVault
/// @notice Ghost Dividends for tokens launched through Flap Pool Launch
///         (`launchTaxTokenV2`, spec pl-v1). All logic lives in GhostDividendsCore.
/// @dev    Fee disclosure (pl-v1 rule): no commission. 100% of this vault's tax
///         share is split between shielded notes; a relayer fee is paid only when a
///         claimer signs one into their own claim.
contract GhostDividendsPoolVault is GhostDividendsCore, DirectLaunchVaultBase {
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address _taxToken,
        uint256 _noteSize,
        uint256 _epochLength,
        address _triggerService,
        uint256 _devShareBps,
        address _devShareTo
    ) external initializer {
        __GhostDividends_init(_taxToken, _noteSize, _epochLength, _triggerService);
        _setDevShare(_devShareBps, _devShareTo);
    }

    function description() public view override returns (string memory) {
        if (_notes.length == 0) {
            return unicode"Ghost Dividends: shield tokens to earn tax dividends you can claim privately to any wallet. / 幽灵分红：存入代币赚取税收分红，可私密领取到任意钱包。";
        }
        return unicode"Ghost Dividends: public money, private claim. Tax is split per round and claimed with ring signatures, so a payout doesn't show which note it came from. / 幽灵分红：资金公开，领取私密。税收按轮分配，使用环签名领取，分红不会显示来自哪个份额。";
    }

    function vaultUISchema() public pure override returns (VaultUISchema memory schema) {
        schema.vaultType = "GhostDividendsVault";
        schema.description = unicode"Shield tokens in fixed-size notes to earn the token's tax as BNB dividends. "
            unicode"Claims use a ring signature, so the payout doesn't show which note it came from. / "
            unicode"以固定份额存入代币，赚取代币税收的 BNB 分红。领取使用环签名，分红不会显示来自哪个份额。";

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

/// @title GhostDividendsPoolFactory
/// @notice pl-v1 vault factory. The Direct Launch Portal (Hub) calls `newVault` during
///         `launchTaxTokenV2`; a Launcher (for example a Sealed Dev Bond launcher) can name
///         this factory in its VAULT fee slot with vaultData = abi.encode(noteSize, epochLength), or
///         abi.encode(noteSize, epochLength, devShareBps, devShareTo) to book a dev share of the tax.
contract GhostDividendsPoolFactory is DirectLaunchVaultFactoryBase {
    address public immutable beacon;
    address public immutable triggerService;

    event GhostVaultCreated(address indexed vault, address indexed token, address indexed creator);
    event FlapVaultImplementationUpgraded(address implementation);

    constructor(address _triggerService) {
        triggerService = _triggerService;
        beacon = address(new UpgradeableBeacon(address(this), address(new GhostDividendsPoolVault())));
    }

    function newVault(address token, address creator, uint8 launchKind, bytes calldata launchParams)
        external
        override
        onlyHub
        returns (address vault)
    {
        (IPortalTypes.CreateTaxTokenParams memory p, Distribution memory d, bytes memory vaultData) =
            _validateLaunch(token, creator, launchKind, launchParams);
        _requireNoReserveDistribution(d);
        require(p.quoteToken == address(0), unicode"Native BNB quote only / 仅支持 BNB 计价");
        uint256 noteSize;
        uint256 epochLength;
        uint256 devShareBps;
        address devShareTo;
        if (vaultData.length == 128) {
            (noteSize, epochLength, devShareBps, devShareTo) = abi.decode(vaultData, (uint256, uint256, uint256, address));
        } else {
            require(vaultData.length == 64, unicode"Bad vault data / 金库参数无效");
            (noteSize, epochLength) = abi.decode(vaultData, (uint256, uint256));
        }

        vault = LibClone.deployDeterministicERC1967BeaconProxy(beacon, bytes32(uint256(uint160(token))));
        GhostDividendsPoolVault(payable(vault)).initialize(
            token, noteSize, epochLength, triggerService, devShareBps, devShareTo
        );
        emit GhostVaultCreated(vault, token, creator);
    }

    function isQuoteTokenSupported(address quoteToken) public pure override returns (bool) {
        return quoteToken == address(0);
    }

    function vaultDataSchema() public pure override returns (VaultDataSchema memory schema) {
        schema.description = unicode"Creates a Ghost Dividends vault: holders shield tokens in fixed-size notes and claim the "
            unicode"token's tax as BNB dividends with ring signatures, to wallets that can't be linked to them. / "
            unicode"创建幽灵分红金库：持有人以固定份额存入代币，使用环签名将税收 BNB 分红领取到无法关联的钱包。";
        schema.fields = new FieldDescriptor[](4);
        schema.fields[0] = FieldDescriptor("noteSize", "uint256", "Tokens per shielded note", 18);
        schema.fields[1] = FieldDescriptor("epochLength", "uint256", "Seconds per dividend epoch (600 to 2592000)", 0);
        schema.fields[2] = FieldDescriptor("devShareBps", "uint256", "Dev's share of this vault's tax, bps (0 = none, below 10000)", 0);
        schema.fields[3] = FieldDescriptor("devShareTo", "address", "Address that holds the dev's share (a bond launcher); zero when none", 0);
        schema.isArray = false;
    }

    function tokenCreationPolicies() public pure override returns (FactoryPolicy[] memory policies) {
        policies = new FactoryPolicy[](1);
        policies[0] = FactoryPolicy({
            target: "quoteToken", operator: "eq", value: abi.encode(address(0)), description: "Native BNB quote only."
        });
    }

    function upgradeVaultImplementation(address newImplementation) external override onlyGuardian {
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
        emit FlapVaultImplementationUpgraded(newImplementation);
    }

    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }
}
