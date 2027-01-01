// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {LibClone} from "solady/utils/LibClone.sol";
import {UpgradeableBeacon} from "solady/utils/UpgradeableBeacon.sol";
import {LauncherFactoryBase} from "src/flap/LauncherFactoryBase.sol";
import {LauncherDataSchema, FieldDescriptor} from "src/flap/IVaultSchemas.sol";
import {SealedBondLauncher, BondConfig, ISealedBondFactoryConfig, ISealedBondReputation} from "./SealedBondLauncher.sol";
import {IPortal} from "src/flap/IPortal.sol";
import {IFlapTriggerServiceLite} from "./interfaces/IFlapTrigger.sol";

interface IBurnList {
    function burn(uint128 tag, uint32 lowIndex) external returns (bool);
}

/// @title SealedBondLauncherFactory
/// @notice Launcher factory for `SealedBondLauncher` (Flap Pool Launch, spec lf-v1).
///
///         Fixed at construction (no owner, no setters):
///           - bondVerifier:      UltraHonk verifier for circuits/sealed_bond;
///           - xVerifier:         Flap's XGeneralVerifier (the oracle key is read live from it);
///           - attestDomain/TypeHash: the X Verifier's EIP-712 domain separator and XGeneralProof typehash
///                                on this chain, the public inputs every bond proof is checked against;
///           - ghostVaultFactory: the Ghost Dividends Pool Launch vault factory put in the VAULT slot;
///           - triggerService:    Flap's Trigger (zero = settle is manual only).
///
///         Upgrades: Guardian only, through the beacon.
///
///         Track record: every Launcher this factory made reports its bond's outcome here, keyed by the sealed
///         account's `repId` (proved in the bond proof, so nobody else can post under it). Only this factory's
///         Launchers can write. The record never names the account.
contract SealedBondLauncherFactory is LauncherFactoryBase, ISealedBondFactoryConfig, ISealedBondReputation {
    address public immutable hub;
    address public immutable guardian;
    address public immutable beacon;
    address public immutable override bondVerifier;
    address public immutable override xVerifier;
    bytes32 public immutable override attestDomain;
    bytes32 public immutable override attestTypeHash;
    address public immutable override ghostVaultFactory;
    address public immutable override triggerService;
    /// @notice Reclaim zkTLS attestor trusted for Ethos score attestations (zero = Ethos claims off).
    address public immutable override ethosAttestor;
    /// @notice Signer of the bond helper's Sign in with X checks (no-post X proof); 0 turns that path off.
    address public immutable override xCheckSigner;
    /// @notice X accounts revealed by broken bonds; every bond proof shows its account is not on it.
    address public immutable override burnList;
    /// @notice Implementations cloned for every launch: the bond desk and the locked-calls contract.
    address public immutable deskImpl;
    address public immutable callsImpl;
    /// @notice Posts each left call's buyer list (built from the pool's public trades).
    address public immutable override listPoster;

    uint256 public constant MIN_TARGET = 0.01 ether;
    uint256 public constant MAX_TARGET = 10_000 ether;
    uint256 public constant MAX_SALE_DURATION = 30 days;
    uint16 public constant MIN_BOND_BPS = 100;
    uint16 public constant MAX_BOND_BPS = 2000;
    uint64 public constant MIN_LOCK = 1 hours; // short minimum so the testnet demo can show both endings
    uint64 public constant MAX_LOCK = 730 days;
    uint16 public constant MAX_SLASH_BPS = 5000;
    uint16 public constant MAX_ETHOS_SCORE = 2800;
    uint16 public constant MAX_TAX_BPS = 1000; // Flap's cap per side
    uint16 public constant MAX_CALLER_POT_BPS = 2000;
    uint16 public constant MIN_SLASH_OVER_VOUCHER_BPS = 1000;

    error ZeroAddress();
    error OutOfRange(string field);
    error EmptyField();
    error InvalidData();
    error NotLauncher();

    /// @notice Track record of one sealed account.
    /// @param launches     bonds that reached launch
    /// @param kept         bonds held to the unlock date
    /// @param broken       bonds broken early (each one revealed the account)
    /// @param active       launched bonds not yet ended
    /// @param bnbDaysKept  sum of stake x lock days over kept bonds, in wei-days (1e18 = 1 BNB held 1 day)
    /// @param vouchedKept  BNB others vouched behind kept bonds (returned to them)
    /// @param vouchedLost  BNB others vouched behind broken bonds (sent to holders)
    struct Reputation {
        uint32 launches;
        uint32 kept;
        uint32 broken;
        uint32 active;
        uint256 bnbDaysKept;
        uint256 vouchedKept;
        uint256 vouchedLost;
        uint32 keptOnTheLine; // kept bonds whose dev chose to have an early exit name the X account
    }

    mapping(address launcher => bool) public isLauncher;
    mapping(uint256 repId => Reputation) internal _rep;

    uint8 public constant TIER_NEW = 0;
    uint8 public constant TIER_PROVEN = 1;
    uint8 public constant TIER_TRUSTED = 2;
    uint8 public constant TIER_BURNED = 3;
    uint256 public constant PROVEN_BNB_DAYS = 1 ether; // e.g. 0.1 BNB kept for 10 days
    uint256 public constant TRUSTED_BNB_DAYS = 30 ether; // e.g. 1 BNB kept for 30 days
    uint32 public constant TRUSTED_KEPT = 3;

    event ReputationUpdated(uint256 indexed repId, address indexed launcher, uint8 tier);

    event SealedBondLauncherCreated(address indexed launcher, address indexed creator, bytes32 launchSalt);
    event FlapLauncherImplementationUpgraded(address implementation);

    struct Deps {
        address hub;
        address guardian;
        address bondVerifier;
        address xVerifier;
        bytes32 attestDomain;
        bytes32 attestTypeHash;
        address ghostVaultFactory;
        address triggerService;
        address ethosAttestor;
        address burnList;
        address xCheckSigner;
        address deskImpl;
        address callsImpl;
        address listPoster;
    }

    constructor(Deps memory d) {
        if (
            d.hub == address(0) || d.guardian == address(0) || d.bondVerifier == address(0) || d.xVerifier == address(0)
                || d.burnList == address(0)
        ) {
            revert ZeroAddress();
        }
        hub = d.hub;
        guardian = d.guardian;
        bondVerifier = d.bondVerifier;
        xVerifier = d.xVerifier;
        attestDomain = d.attestDomain;
        attestTypeHash = d.attestTypeHash;
        ghostVaultFactory = d.ghostVaultFactory;
        triggerService = d.triggerService;
        ethosAttestor = d.ethosAttestor;
        burnList = d.burnList;
        xCheckSigner = d.xCheckSigner;
        deskImpl = d.deskImpl;
        callsImpl = d.callsImpl;
        listPoster = d.listPoster;
        beacon = address(new UpgradeableBeacon(address(this), address(new SealedBondLauncher())));
    }

    function _getHub() internal view override returns (address) {
        return hub;
    }

    function _getGuardian() internal view override returns (address) {
        return guardian;
    }

    function _newLauncher(address creator, bytes calldata data) internal override returns (address launcher) {
        BondConfig memory c = abi.decode(data, (BondConfig));
        if (keccak256(abi.encode(c)) != keccak256(data)) revert InvalidData();
        if (bytes(c.name).length == 0 || bytes(c.symbol).length == 0 || c.salt == bytes32(0)) revert EmptyField();
        if (bytes(c.name).length > 64 || bytes(c.symbol).length > 16) revert OutOfRange("name/symbol");
        if (c.targetRaise < MIN_TARGET || c.targetRaise > MAX_TARGET) revert OutOfRange("targetRaise");
        if (c.saleDuration == 0 || c.saleDuration > MAX_SALE_DURATION) revert OutOfRange("saleDuration");
        if (c.bondBps < MIN_BOND_BPS || c.bondBps > MAX_BOND_BPS) revert OutOfRange("bondBps");
        if (c.lockDuration < MIN_LOCK || c.lockDuration > MAX_LOCK) revert OutOfRange("lockDuration");
        if (c.slashBps > MAX_SLASH_BPS || c.slashBps < c.voucherRewardBps + MIN_SLASH_OVER_VOUCHER_BPS) {
            revert OutOfRange("slashBps");
        }
        if (c.buyTaxBps > MAX_TAX_BPS || c.sellTaxBps > MAX_TAX_BPS) revert OutOfRange("tax");
        if (uint256(c.vaultTaxBps) + c.devTaxBps + c.burnTaxBps + c.lpTaxBps > 10_000) revert OutOfRange("taxSplit");
        if (c.callerPotBps > MAX_CALLER_POT_BPS) revert OutOfRange("callerPotBps");
        if (c.ethosMinScore > MAX_ETHOS_SCORE) revert OutOfRange("ethosMinScore");
        if (c.voucherRewardBps > 3000) revert OutOfRange("voucherRewardBps");
        if (c.vaultTaxBps < 3000 || c.vaultTaxBps > 10_000) revert OutOfRange("vaultTaxBps");
        if (ghostVaultFactory != address(0)) {
            if (c.noteSize == 0) revert OutOfRange("noteSize");
            if (c.epochLength < 600 || c.epochLength > 2_592_000) revert OutOfRange("epochLength");
        }

        launcher = LibClone.deployDeterministicERC1967BeaconProxy(beacon, c.salt);
        isLauncher[launcher] = true;
        SealedBondLauncher(payable(launcher)).initialize{value: msg.value}(hub, creator, c);
        emit SealedBondLauncherCreated(launcher, creator, c.salt);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Track record
    // ─────────────────────────────────────────────────────────────────────────

    modifier onlyLauncher() {
        if (!isLauncher[msg.sender]) revert NotLauncher();
        _;
    }

    function recordLaunch(uint256 repId, uint256) external override onlyLauncher {
        Reputation storage r = _rep[repId];
        r.launches += 1;
        r.active += 1;
        emit ReputationUpdated(repId, msg.sender, tierOf(repId));
    }

    /// @dev A bond whose dev held their tax share until the unlock date counts 1.5x.
    function recordKept(uint256 repId, uint256 stake, uint64 lockDuration, uint256 vouched, bool onTheLine, bool held)
        external
        override
        onlyLauncher
    {
        Reputation storage r = _rep[repId];
        r.kept += 1;
        if (onTheLine) r.keptOnTheLine += 1;
        if (r.active > 0) r.active -= 1;
        uint256 days_ = (stake * lockDuration) / 1 days;
        r.bnbDaysKept += held ? (days_ * 3) / 2 : days_;
        r.vouchedKept += vouched;
        emit ReputationUpdated(repId, msg.sender, tierOf(repId));
    }

    /// @dev Only a break that named the account burns it: a sealed break carries no account data, so that a
    ///      suspected account can't be checked against the list.
    function recordBroken(uint256 repId, uint256, uint256 vouched, uint128 burnTag, uint32 burnLowIndex, bool burn)
        external
        override
        onlyLauncher
    {
        if (burn) IBurnList(burnList).burn(burnTag, burnLowIndex);
        Reputation storage r = _rep[repId];
        r.broken += 1;
        if (r.active > 0) r.active -= 1;
        r.vouchedLost += vouched;
        emit ReputationUpdated(repId, msg.sender, tierOf(repId));
    }

    /// @notice A launch's bond desk and locked-calls contract, made just before it launches.
    function newDesks() external override onlyLauncher returns (address desk, address calls) {
        desk = LibClone.clone(deskImpl);
        calls = LibClone.clone(callsImpl);
    }

    function reputationOf(uint256 repId) external view returns (Reputation memory) {
        return _rep[repId];
    }

    /// @notice Worked out only from bond history written by this factory's own Launchers, never from a list
    ///         anyone keeps. New (no kept bond with weight), Proven (kept bonds worth at least 1 BNB-day),
    ///         Trusted (3+ kept bonds and at least 30 BNB-days, at least one of them with the X account itself
    ///         on the line, never broken), Broken (broke a bond).
    function tierOf(uint256 repId) public view returns (uint8) {
        Reputation storage r = _rep[repId];
        if (r.broken > 0) return TIER_BURNED;
        if (r.kept >= TRUSTED_KEPT && r.bnbDaysKept >= TRUSTED_BNB_DAYS && r.keptOnTheLine >= 1) return TIER_TRUSTED;
        if (r.kept >= 1 && r.bnbDaysKept >= PROVEN_BNB_DAYS) return TIER_PROVEN;
        return TIER_NEW;
    }

    /// @notice One uint256 for UIs: tier (bits 0-7) | launches (8-39) | kept (40-71) | broken (72-103)
    ///         | active (104-135) | bnbDaysKept in milli-BNB-days (136-183) | vouchedKept in milli-BNB (184-239)
    ///         | keptOnTheLine (240-255).
    function reputationPacked(uint256 repId) external view override returns (uint256 p) {
        Reputation storage r = _rep[repId];
        uint256 days_ = r.bnbDaysKept / 1e15;
        if (days_ > type(uint48).max) days_ = type(uint48).max;
        uint256 vk = r.vouchedKept / 1e15;
        if (vk > type(uint56).max) vk = type(uint56).max;
        p = uint256(tierOf(repId)) | (uint256(r.launches) << 8) | (uint256(r.kept) << 40) | (uint256(r.broken) << 72)
            | (uint256(r.active) << 104) | (days_ << 136) | (vk << 184)
            | (uint256(r.keptOnTheLine > type(uint16).max ? type(uint16).max : r.keptOnTheLine) << 240);
    }

    /// @notice Minimum `msg.value` for `Portal.newLauncher`: salt-lock fee + Trigger fee. Anything above it
    ///         is the dev's BNB stake (returned when the bond is kept, sent to the vault when it is broken).
    function quoteCreationFee() external view returns (uint256 fee) {
        fee = IPortal(hub).SALT_LOCK_FEE();
        if (triggerService != address(0)) {
            try IFlapTriggerServiceLite(triggerService).getFee() returns (uint256 f) {
                fee += f;
            } catch {}
        }
    }

    function upgradeVaultImplementation(address newImplementation) external override onlyGuardian {
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
        emit FlapLauncherImplementationUpgraded(newImplementation);
    }

    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }

    function launcherDataSchema() external pure override returns (LauncherDataSchema memory schema) {
        schema.description =
            "Sealed Dev Bond launch: the dev bonds a sealed, Flap-verified X account with a zero-knowledge proof before the raise opens. The dev's token share is locked until the unlock date; taking it out early reveals the X account on-chain, gives part of it to backers and sends the dev's BNB stake, plus any BNB others vouched, to the Ghost Dividends vault; a kept bond pays vouchers a share of the dev's tokens. Each sealed account builds a track record of bonds kept and broken without being named, and can privately prove an Ethos score floor through a Reclaim zkTLS attestation. Backers fund the pool; if the target is missed, contributions are refunded.";
        FieldDescriptor[] memory f = new FieldDescriptor[](33);
        f[0] = FieldDescriptor("name", "string", "Token name", 0);
        f[1] = FieldDescriptor("symbol", "string", "Token symbol", 0);
        f[2] = FieldDescriptor("meta", "metadata", "Token details", 0);
        f[3] = FieldDescriptor("salt", "bytes32", "Vanity-mined launch salt", 0);
        f[4] = FieldDescriptor("targetRaise", "amount:BNB", "BNB raised from backers (seeds the pool)", 18);
        f[5] = FieldDescriptor("saleDuration", "uint256", "Raise window in seconds, from the bond (max 30 days)", 0);
        f[6] = FieldDescriptor("bondBps", "uint16", "Dev's bonded share of supply in bps (100-2000)", 0);
        f[7] = FieldDescriptor("lockDuration", "uint64", "Lock after launch in seconds (1 hour to 730 days)", 0);
        f[8] = FieldDescriptor("slashBps", "uint16", "Share of every early sale's BNB to vouchers, bps (voucher share + 1000 up to 5000)", 0);
        f[9] = FieldDescriptor("noteSize", "uint256", "Ghost Dividends: tokens per note", 18);
        f[10] = FieldDescriptor("epochLength", "uint256", "Ghost Dividends: epoch length in seconds (600-2592000)", 0);
        f[11] = FieldDescriptor("commitment", "uint256", "Sealed bond commitment (from bond-proof.json)", 0);
        f[12] = FieldDescriptor("xIdMax", "uint256", "Account-age bound (from bond-proof.json)", 0);
        f[13] = FieldDescriptor("repId", "uint256", "Sealed track-record ID (from bond-proof.json)", 0);
        f[14] = FieldDescriptor("ethosMinScore", "uint16", "Ethos score floor proved privately, 0 = none (from bond-proof.json)", 0);
        f[15] = FieldDescriptor("ethosTimestamp", "uint64", "Reclaim attestation time in ms (from bond-proof.json)", 0);
        f[16] = FieldDescriptor("voucherRewardBps", "uint16", "Share of dev tokens to vouchers when the bond is kept, bps (0-3000)", 0);
        f[17] = FieldDescriptor("vaultTaxBps", "uint16", "Tax share to the private Ghost Dividends vault, bps (3000-10000); the rest goes to Flap dividends", 0);
        f[18] = FieldDescriptor("xSource", "uint8", "0 = 8-word code post (Flap X Verifier), 1 = no post (Reclaim X session)", 0);
        f[19] = FieldDescriptor("xTimestamp", "uint64", "No-post proof: Reclaim attestation time in ms", 0);
        f[20] = FieldDescriptor("minFollowers", "uint32", "No-post proof: follower floor the account clears", 0);
        f[21] = FieldDescriptor("minPosts", "uint32", "No-post proof: post-count floor the account clears", 0);
        f[22] = FieldDescriptor("revealOnBreak", "bool", "Put the X account itself on the line: an early exit names it (needed for Trusted)", 0);
        f[23] = FieldDescriptor("buyTaxBps", "uint16", "Buy tax, bps (up to 1000 = 10%)", 0);
        f[24] = FieldDescriptor("sellTaxBps", "uint16", "Sell tax, bps (up to 1000 = 10%)", 0);
        f[25] = FieldDescriptor("taxDuration", "uint32", "How long the tax runs after launch, seconds", 0);
        f[26] = FieldDescriptor("devTaxBps", "uint16", "Dev's share of the tax, bps (paid through the bond)", 0);
        f[27] = FieldDescriptor("burnTaxBps", "uint16", "Share of the tax burned, bps", 0);
        f[28] = FieldDescriptor("lpTaxBps", "uint16", "Share of the tax added to liquidity, bps", 0);
        f[29] = FieldDescriptor("devShareHeld", "bool", "Hold the dev's tax share until the unlock date (counts 1.5x on the record)", 0);
        f[30] = FieldDescriptor("callerPotBps", "uint16", "Share of the bonded tokens set aside for callers who hit their target, bps (0-2000)", 0);
        f[31] = FieldDescriptor("burnedRoot", "uint256", "Burned-list root the proof was made against (from bond-proof.json)", 0);
        f[32] = FieldDescriptor("proof", "bytes", "Zero-knowledge bond proof (from bond-proof.json)", 0);
        schema.fields = f;
    }
}
