// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IPortalTypes, IPortal} from "src/flap/IPortal.sol";
import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {LauncherBase} from "src/flap/LauncherBase.sol";
import {Distribution, DistributionTarget} from "src/flap/Distribution.sol";
import {IStrategy} from "src/flap/IStrategy.sol";
import {LaunchExtensionHelper} from "src/flap/LaunchExtensionHelper.sol";
import {LauncherDescription} from "src/flap/LauncherHelper.sol";
import {IXGeneralVerifier, IBondProofVerifier} from "./interfaces/IBondInterfaces.sol";
import {IFlapTriggerServiceLite, ITriggerReceiverLite} from "./interfaces/IFlapTrigger.sol";

string constant BOND_TITLE_ZH = unicode"密封开发者担保发射";
string constant BOND_TITLE_EN = "Sealed Dev Bond launch";
string constant BOND_SUMMARY_ZH =
    unicode"开发者担保，喊单者押注，持有者持有，各方都能获益。开发者先用零知识证明绑定一个密封的 X 账号，之后才开放众筹。开发者代币锁定到解锁日；每次提前卖出都要把部分 BNB 分给担保人，第一次提前卖出会让开发者的押金和所有担保 BNB 归持有者。喊单者、KOL 和网红用自己的 BNB 锁定 2 至 10 倍的喊单：达到目标即从担保中获得奖励，提前离场则补偿喊单后买入的持有者。";
string constant BOND_SUMMARY_EN =
    "Devs bond, callers stake, holders hold, and all of them earn. The dev bonds a sealed X account with a zero-knowledge proof, then the raise opens. The dev's tokens stay locked until the unlock date; every early sale gives part of its BNB to vouchers, and the first one forfeits the dev's stake and every vouch to holders. Callers, KOLs and influencers lock their own BNB behind a 2x-10x call: hit it and earn from the bond, leave early and the holders who came in after the call are compensated.";

/// @notice Payload for `Portal.newLauncher(factory, abi.encode(BondConfig))`.
/// @param name         Token name.
/// @param symbol       Token symbol.
/// @param meta         Metadata IPFS CID.
/// @param salt         Launch salt, mined so the token address ends in `0x7777`.
/// @param targetRaise  BNB raised from backers before launch. All of it seeds the pool.
/// @param saleDuration Raise window in seconds. It starts when the bond is posted, not at creation.
/// @param bondBps      Dev's share of supply, held by this Launcher as the bond (100 = 1% .. 2000 = 20%).
/// @param lockDuration Seconds after launch before the dev's share unlocks without a reveal.
/// @param slashBps     Share of every early sale's BNB that goes to vouchers (to the vault if nobody vouched).
///                     At least voucherRewardBps + 1000, so breaking always pays the dev less than keeping.
/// @param noteSize     Ghost Dividends vault: tokens per note (18 decimals).
/// @param epochLength  Ghost Dividends vault: epoch length in seconds.
/// @param commitment   keccak256(secret ++ uint128 xId ++ address creator ++ keccak256(handle)) >> 8, the sealed
///                     X account (`secret` is fresh per launch, so two launches don't share a commitment).
/// @param xIdMax       Account-age bound: the bonded account's numeric ID is below it.
/// @param repId        keccak256(idSecret ++ uint128 xId) >> 8: the sealed account's track-record ID. The
///                     dev reuses idSecret across launches, so kept and broken bonds add up under one
///                     pseudonymous ID without naming the account.
/// @param ethosMinScore Optional (0 = none): the proof also shows that a Reclaim zkTLS attestor signed Ethos's
///                     score for the bonded X account and that it is at least this. The score stays private.
/// @param ethosTimestamp Time (ms) of that Reclaim attestation; must be under 30 days old at creation.
/// @param voucherRewardBps Share of the dev's bonded tokens paid to vouchers, pro rata, when the bond is kept
///                     (0 .. 3000). Nothing is paid if nobody vouched.
/// @param vaultTaxBps  The dev's choice of tax split: this share of the trading tax goes to the Ghost Dividends
///                     vault (private claims for shielded notes), the rest to Flap's own holder dividends in BNB.
///                     3000 .. 10000 (30% .. 100%); at 10000 the token has no Flap dividend slot.
/// @param xSource      How the X account was proved: 0 = Flap X Verifier attestation of the dev's 8-word code
///                     post; 1 = no post: the bond helper's X check, signed after the dev approved Sign in with X
///                     in X's own app (the helper reads the account once, signs only these values for the
///                     launch wallet, revokes X's access and stores nothing).
/// @param xTimestamp   xSource 1 only: time (ms) of that X check, under 30 days old at creation.
/// @param minFollowers xSource 1 only: a follower floor the account clears (the count stays private). 0 for none.
/// @param minPosts     xSource 1 only: 0, or 10 for the activity rule: 10+ own posts or replies in the 30 days
///                     before the check, the newest within 7 days and the 10th newest 14+ days before it.
/// @param revealOnBreak The dev's choice: true puts the X account itself on the line (an early exit must name it
///                     on-chain and burns it for future bonds) and is needed for the Trusted level. False: an
///                     early exit still costs the slash, the stake and every vouch and marks the sealed record
///                     Broken, but leaves no trace of the account.
/// @param buyTaxBps    Buy tax, in bps of each buy (Flap allows up to 1000 = 10%).
/// @param sellTaxBps   Sell tax, in bps of each sale (up to 1000).
/// @param taxDuration  Seconds after launch that the tax runs (the dev picks it, for example the bond length).
/// @param devTaxBps    The dev's share of the tax (part of the VAULT slot; the vault books it apart and the bond
///                     desk pulls it). Held until the unlock date or paid as it comes in, see `devShareHeld`.
/// @param burnTaxBps   Share of the tax burned (Flap's DEFLATION slot).
/// @param lpTaxBps     Share of the tax added to the pool's liquidity (Flap's LP slot). vaultTaxBps + devTaxBps +
///                     burnTaxBps + lpTaxBps <= 10000; the rest goes to Flap's holder dividends.
/// @param devShareHeld True: the dev's tax share waits until the unlock date and all of it goes to holders on a
///                     break (counts 1.5x on the record). False: paid as it comes in; only the unpaid part goes.
/// @param callerPotBps Share of the dev's bonded tokens set aside at launch for callers who hit their target
///                     (0 .. 2000).
/// @param burnedRoot   Root of the burned list (SealedBondBurnList) the proof shows the account is not on.
///                     Must be one of the list's last 64 roots.
/// @param proof        UltraHonk proof from circuits/sealed_bond, made by the dev with cli/bond.mjs.
///                     No valid sealed bond, no Launcher: it is checked when the Launcher is created.
struct BondConfig {
    string name;
    string symbol;
    string meta;
    bytes32 salt;
    uint256 targetRaise;
    uint256 saleDuration;
    uint16 bondBps;
    uint64 lockDuration;
    uint16 slashBps;
    uint256 noteSize;
    uint256 epochLength;
    uint256 commitment;
    uint256 xIdMax;
    uint256 repId;
    uint16 ethosMinScore;
    uint64 ethosTimestamp;
    uint16 voucherRewardBps;
    uint16 vaultTaxBps;
    uint8 xSource;
    uint64 xTimestamp;
    uint32 minFollowers;
    uint32 minPosts;
    bool revealOnBreak;
    uint16 buyTaxBps;
    uint16 sellTaxBps;
    uint32 taxDuration;
    uint16 devTaxBps;
    uint16 burnTaxBps;
    uint16 lpTaxBps;
    bool devShareHeld;
    uint16 callerPotBps;
    uint256 burnedRoot;
    bytes proof;
}

/// @notice What every Launcher reads from its factory (fixed at factory construction).
interface ISealedBondFactoryConfig {
    function bondVerifier() external view returns (address);
    function xVerifier() external view returns (address);
    function attestDomain() external view returns (bytes32);
    function attestTypeHash() external view returns (bytes32);
    function ghostVaultFactory() external view returns (address);
    function triggerService() external view returns (address);
    function ethosAttestor() external view returns (address);
    function burnList() external view returns (address);
    function xCheckSigner() external view returns (address);
}

interface IBurnListLite {
    function isKnownRoot(uint256 root) external view returns (bool);
}

/// @notice The factory's track-record registry, written only by its own Launchers.
interface ISealedBondReputation {
    function recordLaunch(uint256 repId, uint256 stake) external;
    function recordKept(uint256 repId, uint256 stake, uint64 lockDuration, uint256 vouched, bool onTheLine, bool held)
        external;
    function newDesks() external returns (address desk, address calls);
    function listPoster() external view returns (address);
    function recordBroken(uint256 repId, uint256 stake, uint256 vouched, uint128 burnTag, uint32 burnLowIndex, bool burn)
        external;
    function reputationPacked(uint256 repId) external view returns (uint256);
}

interface IBondDeskLite {
    function initialize(address, address, address, address, address, uint64, uint16, uint16, bool) external;
    function breakAndSell(uint256 amount, uint256 minBnb) external;
    function releaseKept(uint256 voucherReward) external;
}

interface IBondCallsLite {
    function initialize(address, address, address, address, address, uint256) external;
}

interface IDividendRenounce {
    function renounceDividends() external;
}

interface ITaxTokenDividend {
    function dividendContract() external view returns (address);
}

interface ISealedBondTier {
    function tierOf(uint256 repId) external view returns (uint8);
}

/// @title SealedBondLauncher
/// @notice A Pool Launch Launcher where the dev stakes a sealed, Flap-verified X account.
///
///   1-2. BONDED  Dev creates the Launcher through `Portal.newLauncher` with a ZK proof: "Flap's X
///                Verifier attested a tweet from an X account older than <date>, and `commitment` hides
///                that account". The proof is checked in `initialize`, so a Launcher without a valid
///                sealed bond cannot exist. `msg.value` = salt-lock fee + Trigger fee + optional BNB stake.
///                The raise opens at once.
///   3. LAUNCHED  The contribution that fills `targetRaise` launches the token on Flap's Pool Launch,
///                with the Ghost Dividends vault in the VAULT slot. Half the supply seeds the pool, the
///                rest comes back here: backers' share + the dev's bond share.
///   4a. KEPT     After the unlock date anyone (or Flap's Trigger) calls `settle`: the dev gets the bond
///                tokens and stake back. The X account is never revealed.
///   4b. BROKEN   Before the unlock date the dev's tokens can only leave through `earlyExit`, which must
///                open the commitment (secret, account ID, handle). The contract checks it and writes the X
///                account on-chain. The bond proof already tied the commitment to Flap's X Verifier
///                attestation, so no post or attestation is needed again. The stake and every vouch go to the Ghost
///                Dividends vault (holders). The dev's tokens wait in the desk: every sale before the unlock date
///                gives `slashBps` of its BNB to vouchers, the rest to the dev.
///
///   There is no key holder and no committee: breaking the rule and revealing are the same transaction.
///   Limit (stated in the UI): it cannot see tokens the dev buys or sells from other wallets.
///
///   Track record: the proof also fixes `repId`, a pseudonymous ID for the sealed account. The factory keeps
///   a record per repId (launches, bonds kept, bonds broken, BNB-days kept, vouched BNB returned or lost), so a
///   dev who keeps bonds builds a visible history while staying sealed.
///   Vouches: anyone but the dev can lock BNB behind a launch while the raise is open, until it ends. Kept:
///   vouchers take it back plus `voucherRewardBps` of the dev's tokens, pro rata. Broken: it goes with the
///   dev's stake to the vault (holders). Vouchers share the dev's risk and reward.
contract SealedBondLauncher is LauncherBase, Initializable, IStrategy, ITriggerReceiverLite {
    /// @notice The activity rule's post count (see BondConfig.minPosts).
    uint32 public constant ACTIVE_POSTS = 10;
    /// @dev EIP-712 type of the bond helper's X check, and its domain (name "Ghost Bond X check", version 1, BNB testnet).
    bytes32 internal constant XCHECK_TYPEHASH = keccak256(
        "XCheck(address wallet,uint256 xId,bytes32 handleHash,uint32 followers,uint64 post1At,uint64 post10At,uint64 checkedAt)"
    );
    bytes32 internal constant XCHECK_DOMAIN = keccak256(
        abi.encode(
            keccak256("EIP712Domain(string name,string version,uint256 chainId)"),
            keccak256("Ghost Bond X check"),
            keccak256("1"),
            uint256(97)
        )
    );

    using SafeTransferLib for address;

    enum Phase {
        BONDED,
        LAUNCHED,
        KEPT,
        BROKEN,
        FAILED
    }

    uint256 public constant TOTAL_SUPPLY = 1_000_000 ether;
    uint256 public constant POOL_TOKEN = TOTAL_SUPPLY / 2;
    uint256 public constant DISTRIBUTED_TOKEN = TOTAL_SUPPLY - POOL_TOKEN;
    /// @dev X's Snowflake epoch (ms). Snowflake IDs: id >> 22 = ms since this epoch.
    uint256 internal constant X_EPOCH_MS = 1288834974657;
    /// @dev Bonded accounts must be at least this old when the bond is posted.
    uint256 public constant MIN_ACCOUNT_AGE = 30 days;

    address public hub;
    address public factory;
    address public creator;
    bytes32 public launchSalt;
    uint256 public targetRaise;
    uint256 public saleDuration;
    uint256 public saleDeadline;
    uint16 public bondBps;
    uint64 public lockDuration;
    uint16 public slashBps;
    uint256 public noteSize;
    uint256 public epochLength;

    string public name;
    string public symbol;
    string public meta;

    Phase public phase;

    // bond
    uint256 public commitment;
    uint256 public xIdMax;
    uint256 public repId;
    /// @notice Ethos score the dev proved, as a floor (0 = no Ethos claim).
    uint16 public ethosMinScore;
    uint16 public voucherRewardBps;
    /// @notice Share of the trading tax the dev chose to send to the Ghost Dividends vault; the rest goes to Flap's dividends.
    uint16 public vaultTaxBps;
    /// @notice 0 = bonded through a code post and Flap's X Verifier, 1 = no post (Reclaim X session).
    uint8 public xSource;
    /// @notice True if the dev chose to have an early exit name the X account on-chain.
    bool public revealOnBreak;
    /// @notice Follower and post floors the sealed account was proved to clear (no-post proof only).
    uint32 public minFollowers;
    uint32 public minPosts;
    /// @notice When the account was last checked: the oldest Reclaim attestation used, else the creation time.
    uint64 public checkedAt;
    /// @notice The dev's BNB stake when the bond was posted (stake itself goes to 0 once paid out).
    uint256 public bondedStake;
    /// @notice Dev tokens set aside for vouchers when the bond was kept.
    uint256 public voucherRewardPool;
    uint256 public stake;
    uint256 internal triggerFeeReserved;
    uint256 public triggerRequestId;
    uint64 public unlockAt;

    // reveal (set only on an early exit)
    string public revealedHandle;
    uint128 public revealedXId;

    // raise
    uint256 public raised;
    mapping(address account => uint256 amount) public contributions;
    bool public launching;
    bool internal distributionInitialized;

    // after launch
    address public token;
    address public pool;
    address public vault;
    uint256 public bondTokens;
    /// @notice Tokens backers share pro rata; grows when an early exit is slashed.
    uint256 public backerPool;
    /// @notice BNB backers share pro rata when the vault refused the forfeited stake.
    uint256 public backerBnbPool;
    mapping(address account => uint256 amount) public claimed;
    mapping(address account => uint256 amount) public claimedBnb;

    // Flap-style tax form, the dev share and the callers
    uint16 public buyTaxBps;
    uint16 public sellTaxBps;
    uint32 public taxDuration;
    uint16 public devTaxBps;
    uint16 public burnTaxBps;
    uint16 public lpTaxBps;
    uint16 public callerPotBps;
    bool public devShareHeld;
    /// @notice Holds the dev's bonded tokens and tax share (early sales, release, dev share).
    address public desk;
    /// @notice Locked calls by callers, KOLs and influencers.
    address public calls;

    // vouches: BNB others lock behind this launch
    uint256 public vouched;
    uint256 public voucherCount;
    mapping(address account => uint256 amount) public vouches;

    event BondPosted(uint256 commitment, uint256 xIdMax, uint256 stake, uint256 saleDeadline);
    event Contributed(address indexed account, uint256 amount);
    event Launched(address indexed token, address indexed pool, address indexed vault, uint64 unlockAt);
    event Claimed(address indexed account, uint256 tokens, uint256 bnb);
    event Refunded(address indexed account, uint256 amount);
    event BondKept(uint256 tokens, uint256 stake, uint256 voucherReward);
    event BondBroken(string xHandle, uint128 xId, uint256 tokensToDev, uint256 tokensSlashed, uint256 stakeForfeited);
    event TriggerScheduled(uint256 requestId, uint64 executeAfter);
    event Vouched(address indexed voucher, uint256 amount, uint256 total);
    event VouchReturned(address indexed voucher, uint256 amount, uint256 rewardTokens);

    error InvalidConfig();
    error WrongPhase(Phase phase);
    error NotCreator();
    error BadBondProof();
    error OracleMismatch();
    error AccountTooNew();
    error SaleClosed();
    error ZeroContribution();
    error TargetExceeded();
    error LaunchInProgress();
    error UnauthorizedDistribution();
    error NothingToClaim();
    error RefundUnavailable();
    error NothingToRefund();
    error EthTransferFailed();
    error TooEarly();
    error TooLate();
    error WrongSecret();
    error RevealPromised();
    error NotTrigger();
    error CreatorCannotVouch();
    error VouchClosed();
    error NothingToWithdraw();
    error EthosUnavailable();
    /// @dev The factory has no X check signer.
    error XCheckUnavailable();
    error EthosAttestationStale();
    error UnknownBurnedRoot();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address hub_, address creator_, BondConfig calldata c) external payable initializer {
        if (hub_ == address(0) || creator_ == address(0)) revert InvalidConfig();
        hub = hub_;
        factory = msg.sender;
        creator = creator_;
        launchSalt = c.salt;
        targetRaise = c.targetRaise;
        saleDuration = c.saleDuration;
        bondBps = c.bondBps;
        lockDuration = c.lockDuration;
        slashBps = c.slashBps;
        noteSize = c.noteSize;
        epochLength = c.epochLength;
        name = c.name;
        symbol = c.symbol;
        meta = c.meta;

        if (!IBurnListLite(_cfg().burnList()).isKnownRoot(c.burnedRoot)) revert UnknownBurnedRoot();
        _checkBond(c, c.proof);
        xSource = c.xSource;
        revealOnBreak = c.revealOnBreak;
        minFollowers = c.minFollowers;
        minPosts = c.minPosts;
        {
            uint64 t = uint64(block.timestamp);
            if (c.xSource == 1 && c.xTimestamp / 1000 < t) t = c.xTimestamp / 1000;
            if (c.ethosMinScore > 0 && c.ethosTimestamp / 1000 < t) t = c.ethosTimestamp / 1000;
            checkedAt = t;
        }
        ethosMinScore = c.ethosMinScore;
        voucherRewardBps = c.voucherRewardBps;
        vaultTaxBps = c.vaultTaxBps;
        buyTaxBps = c.buyTaxBps;
        sellTaxBps = c.sellTaxBps;
        taxDuration = c.taxDuration;
        devTaxBps = c.devTaxBps;
        burnTaxBps = c.burnTaxBps;
        lpTaxBps = c.lpTaxBps;
        callerPotBps = c.callerPotBps;
        devShareHeld = c.devShareHeld;
        commitment = c.commitment;
        xIdMax = c.xIdMax;
        repId = c.repId;

        uint256 saltFee = IPortal(hub_).SALT_LOCK_FEE();
        uint256 trigFee = triggerFee();
        if (msg.value < saltFee + trigFee) revert InvalidConfig();
        triggerFeeReserved = trigFee;
        stake = msg.value - saltFee - trigFee;
        bondedStake = stake;
        IPortal(hub_).lockSalt{value: saltFee}(c.salt, uint8(IPortalTypes.LaunchKind.DIRECT_V2_POOL_TAX));

        phase = Phase.BONDED;
        saleDeadline = block.timestamp + c.saleDuration;
        emit BondPosted(c.commitment, c.xIdMax, stake, saleDeadline);
    }

    function _getHub() internal view override returns (address) {
        return hub;
    }

    function _cfg() internal view returns (ISealedBondFactoryConfig) {
        return ISealedBondFactoryConfig(factory);
    }

    /// @notice Trigger fee reserved at creation (0 without a Trigger service).
    function triggerFee() public view returns (uint256 fee) {
        address trig = _cfg().triggerService();
        if (trig == address(0)) return 0;
        try IFlapTriggerServiceLite(trig).getFee() returns (uint256 f) {
            fee = f;
        } catch {}
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1-2. The sealed bond
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Public inputs, in circuit order: commitment, creator, domain_hi, domain_lo, type_hi, type_lo,
    ///      oracle_addr, x_id_max, rep_id, ethos_on, min_score, ethos_attestor, ethos_timestamp, burned_root. The oracle key is
    ///      read live from Flap's X Verifier; the Reclaim attestor is fixed in the factory.
    function _checkBond(BondConfig calldata c, bytes calldata proof) internal view {
        uint256 xIdMax_ = c.xIdMax;
        uint16 ethosMin = c.ethosMinScore;
        uint64 ethosTs = c.ethosTimestamp;
        if (xIdMax_ > maxXIdForMinAge()) revert AccountTooNew();
        if (
            c.xSource > 1 || (c.xSource == 0 && (c.xTimestamp != 0 || c.minFollowers != 0 || c.minPosts != 0))
                || (c.minPosts != 0 && c.minPosts != ACTIVE_POSTS)
        ) {
            revert InvalidConfig();
        }
        ISealedBondFactoryConfig cfg = _cfg();
        // the signer and the EIP-712 domain/type the circuit checks: Flap's X Verifier for the post path, the bond
        // helper's Sign in with X check for the no-post path
        address signer;
        bytes32 d;
        bytes32 t;
        if (c.xSource == 1) {
            signer = cfg.xCheckSigner();
            if (signer == address(0)) revert XCheckUnavailable();
            d = XCHECK_DOMAIN;
            t = XCHECK_TYPEHASH;
        } else {
            signer = IXGeneralVerifier(cfg.xVerifier()).oracleKey();
            if (signer == address(0)) revert OracleMismatch();
            d = cfg.attestDomain();
            t = cfg.attestTypeHash();
        }
        bytes32[] memory pi = new bytes32[](18);
        pi[0] = bytes32(c.commitment);
        pi[1] = bytes32(uint256(uint160(creator)));
        pi[2] = bytes32(uint256(d) >> 128);
        pi[3] = bytes32(uint256(d) & type(uint128).max);
        pi[4] = bytes32(uint256(t) >> 128);
        pi[5] = bytes32(uint256(t) & type(uint128).max);
        pi[6] = bytes32(uint256(uint160(signer)));
        pi[7] = bytes32(xIdMax_);
        pi[8] = bytes32(c.repId);
        if (ethosMin > 0) {
            address att = cfg.ethosAttestor();
            if (att == address(0)) revert EthosUnavailable();
            pi[11] = bytes32(uint256(uint160(att)));
            _fresh(ethosTs);
            pi[9] = bytes32(uint256(1));
            pi[10] = bytes32(uint256(ethosMin));
            pi[12] = bytes32(uint256(ethosTs));
        } else if (ethosTs != 0) {
            revert InvalidConfig();
        }
        pi[13] = bytes32(c.burnedRoot);
        if (c.xSource == 1) {
            _fresh(c.xTimestamp);
            pi[14] = bytes32(uint256(1));
            pi[15] = bytes32(uint256(c.xTimestamp));
            pi[16] = bytes32(uint256(c.minFollowers));
            pi[17] = bytes32(uint256(c.minPosts));
        }
        if (!IBondProofVerifier(cfg.bondVerifier()).verify(proof, pi)) revert BadBondProof();
    }

    /// @dev A Reclaim attestation (ms timestamp) must be under 30 days old.
    function _fresh(uint64 tsMs) internal view {
        uint256 nowMs = block.timestamp * 1000;
        if (tsMs > nowMs || nowMs - tsMs > 30 days * 1000) revert EthosAttestationStale();
    }

    /// @notice Largest account-ID bound accepted now: accounts created at least MIN_ACCOUNT_AGE ago.
    function maxXIdForMinAge() public view returns (uint256) {
        uint256 cutoffMs = (block.timestamp - MIN_ACCOUNT_AGE) * 1000;
        if (cutoffMs <= X_EPOCH_MS) return 0;
        return (cutoffMs - X_EPOCH_MS) << 22;
    }

    /// @notice keccak256(secret ++ creator ++ burnTag ++ accountHash) >> 8, as in the circuit.
    function commitmentOf(bytes32 secret, uint128 xId, address creator_, string memory xHandle)
        public
        pure
        returns (uint256)
    {
        return _commit(secret, creator_, burnTagOf(xId), accountHashOf(xId, xHandle));
    }

    function _commit(bytes32 secret, address creator_, uint128 tag, bytes32 accountHash) internal pure returns (uint256) {
        return uint256(keccak256(abi.encodePacked(secret, creator_, tag, accountHash))) >> 8;
    }

    /// @notice The account's tag on the burned list (first 15 bytes of keccak256(xId ++ 0xb0)): the same for
    ///         every identity secret, so a burned account can't bond again, and it names nobody.
    function burnTagOf(uint128 xId) public pure returns (uint128) {
        return uint128(uint256(keccak256(abi.encodePacked(xId, bytes1(0xb0)))) >> 136);
    }

    function accountHashOf(uint128 xId, string memory xHandle) public pure returns (bytes32) {
        return keccak256(abi.encodePacked(xId, keccak256(bytes(xHandle))));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Raise and launch
    // ─────────────────────────────────────────────────────────────────────────

    function contribute() external payable {
        if (launching) revert LaunchInProgress();
        if (phase != Phase.BONDED) revert WrongPhase(phase);
        if (block.timestamp >= saleDeadline) revert SaleClosed();
        if (msg.value == 0) revert ZeroContribution();
        if (raised + msg.value > targetRaise) revert TargetExceeded();

        raised += msg.value;
        contributions[msg.sender] += msg.value;
        emit Contributed(msg.sender, msg.value);

        if (raised == targetRaise) _launch();
    }

    /// @notice After a missed raise: backers take their BNB back, the dev takes the stake back.
    function refund() external {
        if (phase == Phase.BONDED && block.timestamp >= saleDeadline && raised < targetRaise) {
            phase = Phase.FAILED;
        }
        if (phase != Phase.FAILED) revert RefundUnavailable();
        uint256 amount = contributions[msg.sender];
        contributions[msg.sender] = 0;
        if (msg.sender == creator) {
            amount += stake + triggerFeeReserved;
            stake = 0;
            triggerFeeReserved = 0;
        }
        if (amount == 0) revert NothingToRefund();
        _sendBnb(msg.sender, amount);
        emit Refunded(msg.sender, amount);
    }

    function _launch() private {
        (desk, calls) = ISealedBondReputation(factory).newDesks();
        IPortalTypes.CreateTaxTokenParams memory p = _buildParams();
        Distribution memory dist = Distribution({
            target: DistributionTarget.EXPLICIT,
            strategy: address(this),
            amount: uint128(DISTRIBUTED_TOKEN),
            configData: ""
        });
        IPortalTypes.CreatorBuyParams memory creatorBuy;

        launching = true;
        (address token_, address pool_) = IPortal(hub).launchTaxTokenV2{value: targetRaise}(p, dist, creatorBuy);
        launching = false;

        token = token_;
        pool = pool_;
        (vault,) = IPortal(hub).getLaunchVault(token_);
        bondTokens = (TOTAL_SUPPLY * bondBps) / 10_000;
        backerPool = DISTRIBUTED_TOKEN - bondTokens;
        unlockAt = uint64(block.timestamp) + lockDuration;
        phase = Phase.LAUNCHED;
        uint256 pot = (bondTokens * callerPotBps) / 10_000;
        IBondDeskLite(desk).initialize(
            address(this), creator, token_, pool_, vault, unlockAt, slashBps, voucherRewardBps, devShareHeld
        );
        IBondCallsLite(calls).initialize(address(this), token_, pool_, vault, ISealedBondReputation(factory).listPoster(), pot);
        // The bond's tokens wait in the desk, the caller pot in the calls contract.
        token_.safeTransfer(desk, bondTokens - pot);
        if (pot > 0) token_.safeTransfer(calls, pot);
        try ITaxTokenDividend(token_).dividendContract() returns (address d) {
            if (d != address(0)) try IDividendRenounce(d).renounceDividends() {} catch {}
        } catch {}
        emit Launched(token_, pool_, vault, unlockAt);
        ISealedBondReputation(factory).recordLaunch(repId, stake);

        _scheduleSettle();
    }

    function _scheduleSettle() private {
        address trig = _cfg().triggerService();
        uint256 fee = triggerFeeReserved;
        if (trig == address(0)) return;
        triggerFeeReserved = 0;
        // A Trigger failure must never block the launch: fall back to a manual `settle`.
        try IFlapTriggerServiceLite(trig).requestTrigger{value: fee}(unlockAt) returns (uint256 id) {
            triggerRequestId = id;
            emit TriggerScheduled(id, unlockAt);
        } catch {
            stake += fee;
        }
    }

    /// @inheritdoc IStrategy
    function initializeDistribution(address token_, uint256 amount, bytes calldata, bytes32) external override onlyHub {
        if (!launching || distributionInitialized) revert UnauthorizedDistribution();
        if (token_ == address(0) || amount != DISTRIBUTED_TOKEN) revert InvalidConfig();
        distributionInitialized = true;
        token = token_;
        token_.safeTransferFrom(msg.sender, address(this), amount);
        emit FlapDistributionInitialized(token_, amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Vouches
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Lock BNB behind this dev until the bond ends. Open while the raise is open, so every voucher
    ///         carries the whole lock. Kept: take it back with `withdrawVouch`, plus a share of the dev's tokens.
    ///         Missed raise: take it back. Broken: it goes to the vault (holders) with the dev's stake.
    function vouch() external payable {
        if (msg.sender == creator) revert CreatorCannotVouch();
        if (msg.value == 0) revert ZeroContribution();
        if (launching || phase != Phase.BONDED || block.timestamp >= saleDeadline) revert VouchClosed();
        if (vouches[msg.sender] == 0) voucherCount += 1;
        vouches[msg.sender] += msg.value;
        vouched += msg.value;
        emit Vouched(msg.sender, msg.value, vouched);
    }

    /// @notice After a kept bond or a missed raise: take your vouch back (and, if kept, your token reward).
    function withdrawVouch() external {
        if (phase == Phase.BONDED && block.timestamp >= saleDeadline && raised < targetRaise) phase = Phase.FAILED;
        if (phase != Phase.KEPT && phase != Phase.FAILED) revert WrongPhase(phase);
        uint256 amount = vouches[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        uint256 reward = phase == Phase.KEPT ? voucherRewardOf(msg.sender) : 0;
        vouches[msg.sender] = 0;
        if (reward > 0) token.safeTransfer(msg.sender, reward);
        _sendBnb(msg.sender, amount);
        emit VouchReturned(msg.sender, amount, reward);
    }

    /// @notice Tokens a voucher receives if the bond is (or was) kept.
    function voucherRewardOf(address account) public view returns (uint256) {
        if (vouched == 0) return 0;
        uint256 rewardTotal = phase == Phase.KEPT ? voucherRewardPool : (bondTokens * voucherRewardBps) / 10_000;
        return (vouches[account] * rewardTotal) / vouched;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Backers
    // ─────────────────────────────────────────────────────────────────────────

    function claimable(address account) public view returns (uint256 tokens, uint256 bnb) {
        if (phase < Phase.LAUNCHED || phase == Phase.FAILED) return (0, 0);
        uint256 c = contributions[account];
        tokens = (c * backerPool) / targetRaise - claimed[account];
        bnb = (c * backerBnbPool) / targetRaise - claimedBnb[account];
    }

    function claim() external {
        (uint256 tokens, uint256 bnb) = claimable(msg.sender);
        if (tokens == 0 && bnb == 0) revert NothingToClaim();
        claimed[msg.sender] += tokens;
        claimedBnb[msg.sender] += bnb;
        if (tokens > 0) token.safeTransfer(msg.sender, tokens);
        if (bnb > 0) _sendBnb(msg.sender, bnb);
        emit Claimed(msg.sender, tokens, bnb);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4a. Kept
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice After the unlock date: release the dev's tokens and stake. Callable by anyone.
    function settle() public {
        if (phase != Phase.LAUNCHED) revert WrongPhase(phase);
        if (block.timestamp < unlockAt) revert TooEarly();
        phase = Phase.KEPT;
        uint256 reward = vouched > 0 ? (bondTokens * voucherRewardBps) / 10_000 : 0;
        voucherRewardPool = reward;
        uint256 s = stake;
        stake = 0;
        ISealedBondReputation(factory).recordKept(repId, s, lockDuration, vouched, revealOnBreak, devShareHeld);
        IBondDeskLite(desk).releaseKept(reward);
        if (s > 0) _sendBnb(creator, s);
        emit BondKept(bondTokens - reward, s, reward);
    }

    /// @notice Flap Trigger callback, scheduled at launch for `unlockAt`.
    function trigger(uint256 requestId) external override {
        if (msg.sender != _cfg().triggerService() || requestId != triggerRequestId) revert NotTrigger();
        if (phase == Phase.LAUNCHED && block.timestamp >= unlockAt) settle();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4b. Broken: the only early way out is a reveal
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Take the dev's tokens before the unlock date. Publishes the bonded X account.
    /// @dev The bond proof showed at creation that `commitment` hides the account Flap's X Verifier attested,
    ///      so opening the commitment is enough: no post or attestation is needed now.
    /// @param xHandle  Lowercase X handle the X Verifier attested.
    /// @param xId      X numeric user ID the X Verifier attested.
    /// @param secret   This launch's bond secret (it opens `commitment`).
    /// @param burnLowIndex The burned-list leaf just below `xId` (`SealedBondBurnList.findLow`): the account goes
    ///                 on the list so it cannot start a fresh track record.
    /// @notice Early exit that names the X account on-chain. Any dev can use it; a dev who chose
    ///         `revealOnBreak` can use only this one.
    /// @param amount   Bonded tokens to sell in this first early sale (more can follow through the desk).
    /// @param minBnb   Slippage floor for that sale.
    function earlyExit(
        string calldata xHandle,
        uint128 xId,
        bytes32 secret,
        uint32 burnLowIndex,
        uint256 amount,
        uint256 minBnb
    ) external {
        uint128 tag = burnTagOf(xId);
        _openExit(secret, tag, accountHashOf(xId, xHandle));
        revealedHandle = xHandle;
        revealedXId = xId;
        _break(tag, burnLowIndex, xHandle, xId, amount, minBnb);
    }

    /// @notice Early exit that names nobody and leaves no trace of the account: it takes no account data at
    ///         all, so there is nothing on-chain to check a suspected account against. The slash, the stake and
    ///         every vouch are lost all the same and the sealed record shows Broken. The account is not burned,
    ///         so it could bond again, but only from a fresh record at New. Not open to a dev who chose
    ///         `revealOnBreak`.
    function earlyExitSealed(uint256 amount, uint256 minBnb) external {
        if (revealOnBreak) revert RevealPromised();
        _enterExit();
        _break(0, 0, "", 0, amount, minBnb);
    }

    function _openExit(bytes32 secret, uint128 tag, bytes32 accountHash) internal {
        _enterExit();
        if (_commit(secret, creator, tag, accountHash) != commitment) revert WrongSecret();
    }

    function _enterExit() internal {
        if (msg.sender != creator) revert NotCreator();
        if (phase != Phase.LAUNCHED) revert WrongPhase(phase);
        if (block.timestamp >= unlockAt) revert TooLate();
        phase = Phase.BROKEN;
    }

    /// @dev The first early sale breaks the bond: record it, forfeit the stake and every vouch to the vault, then
    ///      sell through the desk, which splits each early sale's BNB between vouchers and the dev.
    function _break(
        uint128 tag,
        uint32 burnLowIndex,
        string memory xHandle,
        uint128 xId,
        uint256 amount,
        uint256 minBnb
    ) internal {
        uint256 st = stake;
        uint256 vouchLost = vouched;
        ISealedBondReputation(factory).recordBroken(repId, st, vouchLost, tag, burnLowIndex, tag != 0);
        stake = 0;
        // Vouches stay counted in `vouched` for the record; nothing is withdrawable after a break.
        st += vouchLost;
        if (st > 0) {
            bool ok;
            if (vault != address(0)) (ok,) = vault.call{value: st, gas: 200_000}("");
            if (!ok) backerBnbPool += st;
        }
        IBondDeskLite(desk).breakAndSell(amount, minBnb);
        emit BondBroken(xHandle, xId, amount, 0, st);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views for the UI
    // ─────────────────────────────────────────────────────────────────────────

    function phaseCode() external view returns (uint256) {
        return uint256(phase);
    }

    function isBroken() external view returns (bool) {
        return phase == Phase.BROKEN;
    }

    /// @notice phase (bits 0-7) | saleDeadline (8-71) | unlockAt (72-135) | ethosMinScore (136-151)
    ///         | voucherRewardBps (152-167) | xSource (168-175) | revealOnBreak (176) | bondTier (177-178)
    ///         | minFollowers (179-210, capped) | minPosts (211-226, capped at 65535) | checkedAt in days since
    ///         2024-01-01 (227-255), one read for the UI.
    function timeline() external view returns (uint256 t) {
        t = uint256(phase) | (uint256(uint64(saleDeadline)) << 8) | (uint256(unlockAt) << 72)
            | (uint256(ethosMinScore) << 136) | (uint256(voucherRewardBps) << 152) | (uint256(xSource) << 168)
            | (revealOnBreak ? uint256(1) << 176 : 0) | (uint256(bondTier()) << 177) | (uint256(minFollowers) << 179);
        uint256 mp = minPosts > type(uint16).max ? type(uint16).max : minPosts;
        uint256 day = checkedAt > 1_704_067_200 ? (checkedAt - 1_704_067_200) / 1 days : 0;
        t |= (mp << 211) | (day << 227);
    }

    // ── Bond tier: a badge earned only when every rule on its list passes (like Pinksale's SAFU), worked out
    //    from this bond's own settings, proofs and the sealed record, never from a list anyone keeps.
    uint256 internal constant ONE_YEAR = 365 days;

    /// @notice 0 none, 3 Bonded, 2 Backed, 1 Proven team (1 is the highest, as in team-ranking tiers).
    ///         Tier 3: a BNB stake and a lock of at least 30 days.
    ///         Tier 2: tier 3, plus an account at least a year old, a record never broken, a stake of at least
    ///                 0.5 BNB, and either 100+ followers with the activity rule, or an Ethos floor of 1200.
    ///                 Followers never decide on their own: every other rule must pass too.
    ///         Tier 1: tier 2, plus the X account on the line, a Proven or Trusted record, a stake of at least
    ///                 1 BNB and a lock of at least 90 days.
    function bondTier() public view returns (uint8) {
        if (bondedStake == 0 || lockDuration < 30 days) return 0;
        uint8 rec = ISealedBondTier(factory).tierOf(repId);
        bool aged = xIdMax <= _maxXIdForAge(ONE_YEAR);
        bool account = (minFollowers >= 100 && minPosts >= ACTIVE_POSTS) || ethosMinScore >= 1200;
        if (!aged || rec == 3 || bondedStake < 0.5 ether || !account) return 3;
        if (!revealOnBreak || (rec != 1 && rec != 2) || bondedStake < 1 ether || lockDuration < 90 days) return 2;
        return 1;
    }

    function _maxXIdForAge(uint256 age) internal view returns (uint256) {
        if (block.timestamp <= age) return 0;
        uint256 cutoffMs = (block.timestamp - age) * 1000;
        if (cutoffMs <= X_EPOCH_MS) return 0;
        return (cutoffMs - X_EPOCH_MS) << 22;
    }

    /// @notice The sealed account's track record, packed (see SealedBondLauncherFactory.reputationPacked).
    function reputation() external view returns (uint256) {
        return ISealedBondReputation(factory).reputationPacked(repId);
    }

    /// @notice BNB lost by the dev and vouchers if the bond breaks now.
    function bnbAtRisk() external view returns (uint256) {
        if (phase != Phase.BONDED && phase != Phase.LAUNCHED) return 0;
        return stake + vouched;
    }

    function expectedToken() external view returns (address) {
        return token;
    }

    function _description() internal view override returns (LauncherDescription memory d) {
        d.name = name;
        d.symbol = symbol;
        d.quoteToken = address(0);
        d.targetRaise = targetRaise;
        d.poolTokenRatio = (POOL_TOKEN * 1e18) / TOTAL_SUPPLY;
        d.titleZh = BOND_TITLE_ZH;
        d.titleEn = BOND_TITLE_EN;
        d.summaryZh = BOND_SUMMARY_ZH;
        d.summaryEn = BOND_SUMMARY_EN;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Launch parameters
    // ─────────────────────────────────────────────────────────────────────────

    function _buildParams() private view returns (IPortalTypes.CreateTaxTokenParams memory p) {
        p.name = name;
        p.symbol = symbol;
        p.meta = meta;
        p.totalSupply = TOTAL_SUPPLY;
        p.salt = launchSalt;
        p.quoteToken = address(0);
        p.dexId = 0;
        p.poolQuote = targetRaise;
        p.poolToken = POOL_TOKEN;
        p.buyTaxRate = buyTaxBps;
        p.sellTaxRate = sellTaxBps;
        p.taxDuration = taxDuration;
        p.antiFarmerDuration = 1 days;
        p.feeConfigs = _feeConfigs();
        p.exemptAddrs = new address[](0);
        (p.extensionID, p.extensionData) = LaunchExtensionHelper.encodeCreator(creator);
    }

    /// @notice Lowest share of the tax a dev can send to the Ghost Dividends vault (30%). The dev picks the
    ///         split at launch (`vaultTaxBps`); the rest goes to Flap's own holder dividends, paid in BNB.
    uint16 public constant MIN_VAULT_TAX_BPS = 3_000;

    /// @notice Share of the tax that goes to Flap's own holder dividends: whatever the other slots leave.
    function dividendTaxBps() public view returns (uint16) {
        return 10_000 - vaultTaxBps - devTaxBps - burnTaxBps - lpTaxBps;
    }

    /// @notice Flap dividends count balances of at least 0.01% of supply (Flap allows 0.001%–0.1%).
    uint256 public constant DIVIDEND_MIN_BALANCE = TOTAL_SUPPLY / 10_000;

    /// @dev VAULT slot first, then Flap's DIVIDEND slot in the quote token (BNB). The portal excludes
    ///      the vault from Flap dividends, so shielded tokens earn the private share and unshielded
    ///      tokens earn the public one. At vaultTaxBps 10000 there is no DIVIDEND slot. Without a vault
    ///      factory configured (local tests), all tax is burned.
    function _feeConfigs() private view returns (IPortalTypes.FeeConfig[] memory fees) {
        address gv = _cfg().ghostVaultFactory();
        if (gv == address(0)) {
            fees = new IPortalTypes.FeeConfig[](1);
            fees[0] = IPortalTypes.FeeConfig({feeType: IPortalTypes.FeeSlotType.DEFLATION, bps: 10_000, configData: ""});
            return fees;
        }
        uint16 pub = dividendTaxBps();
        uint16 v = vaultTaxBps + devTaxBps;
        fees = new IPortalTypes.FeeConfig[](1 + (pub > 0 ? 1 : 0) + (burnTaxBps > 0 ? 1 : 0) + (lpTaxBps > 0 ? 1 : 0));
        // The dev's share rides in the VAULT slot (Flap allows no MARKETING slot beside a vault): the vault books
        // devTaxBps / (vaultTaxBps + devTaxBps) of its tax apart, and only the desk can pull it.
        fees[0] = IPortalTypes.FeeConfig({
            feeType: IPortalTypes.FeeSlotType.VAULT,
            bps: v,
            configData: abi.encode(
                IPortalTypes.FeeConfigVault({
                    vaultFactory: gv,
                    // Without a dev share the vault gets its usual (noteSize, epochLength).
                    vaultData: devTaxBps == 0
                        ? abi.encode(noteSize, epochLength)
                        : abi.encode(noteSize, epochLength, (uint256(devTaxBps) * 10_000) / v, desk)
                })
            )
        });
        uint256 i = 1;
        if (pub > 0) {
            fees[i++] = IPortalTypes.FeeConfig({
                feeType: IPortalTypes.FeeSlotType.DIVIDEND,
                bps: pub,
                configData: abi.encode(
                    IPortalTypes.FeeConfigDividend({dividendToken: address(0), minimumShareBalance: DIVIDEND_MIN_BALANCE})
                )
            });
        }
        if (burnTaxBps > 0) {
            fees[i++] = IPortalTypes.FeeConfig({feeType: IPortalTypes.FeeSlotType.DEFLATION, bps: burnTaxBps, configData: ""});
        }
        if (lpTaxBps > 0) {
            fees[i] = IPortalTypes.FeeConfig({feeType: IPortalTypes.FeeSlotType.LP_BPS, bps: lpTaxBps, configData: ""});
        }
    }

    function _sendBnb(address to, uint256 amount) private {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert EthTransferFailed();
    }
}
