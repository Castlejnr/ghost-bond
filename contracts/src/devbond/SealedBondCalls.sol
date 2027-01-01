// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ReentrancyGuard} from "solady/utils/ReentrancyGuard.sol";
import {MerkleProofLib} from "solady/utils/MerkleProofLib.sol";
import {BondPoolLib} from "./BondPoolLib.sol";

/// @notice What the calls contract reads from its launch.
interface IBondLaunchLite {
    function phaseCode() external view returns (uint256);
}

interface IDividendRenounceLite {
    function renounceDividends() external;
}

interface ITaxTokenDividendLite {
    function dividendContract() external view returns (address);
}

/// @title SealedBondCalls
/// @notice Locked calls for one Sealed Dev Bond launch. Callers, KOLs and influencers put their own BNB behind a
///         call and pick a target, 2x to 10x. The BNB buys the token and the tokens stay locked here.
///
///   - Hit: once the pool's price, averaged over at least 30 minutes, reaches the target, the caller gets the
///     tokens back plus a reward from the caller pot, at once. The pot is a share of the dev's bonded tokens set
///     aside at launch, so nothing the dev does later can take a paid reward back.
///   - Reward: weight = BNB staked x seconds locked x (target - 1). A hit takes
///     potLeft x weight / (its weight + the weights of every other open call right now), so the pot never runs dry.
///   - Leave early: the only way to sell before the target. The locked tokens are sold. If nobody bought after the
///     call, the caller keeps everything the sale brings. Otherwise the caller keeps 90% of the stake when the sale
///     brings at least the stake, or a cut sliding from 90% down to 50% of the sale as the loss grows, and the rest
///     goes to the wallets that bought after the call and sold none of it before the exit.
///   - Dev breaks first: an open call counts as broken and anyone can settle it the same way.
///   - No deadline: a call stays open until it hits, leaves, or the dev breaks.
///
///   The buyer list is built off-chain from the pool's public trades by the list poster and posted as a Merkle
///   root that anyone can rebuild and check. If it is not posted within 3 days, the buyers' part goes to the
///   Ghost Dividends vault for all holders.
contract SealedBondCalls is Initializable, ReentrancyGuard {
    using SafeTransferLib for address;
    using BondPoolLib for BondPoolLib.Pool;

    uint256 public constant MIN_CALL = 0.01 ether;
    uint16 public constant MIN_TARGET = 200; // 2x, in hundredths
    uint16 public constant MAX_TARGET = 1000; // 10x
    uint256 public constant CHECK_MIN = 30 minutes;
    uint256 public constant CHECK_MAX = 2 hours;
    uint256 public constant LIST_WINDOW = 3 days;

    uint8 internal constant OPEN = 1;
    uint8 internal constant HIT = 2;
    uint8 internal constant LEFT = 3; // sold, waiting for the buyer list
    uint8 internal constant SETTLED = 4; // sold and split

    /// @dev Launch phases (SealedBondLauncher.Phase): LAUNCHED 1, KEPT 2, BROKEN 3.
    uint256 internal constant PHASE_LAUNCHED = 1;
    uint256 internal constant PHASE_KEPT = 2;
    uint256 internal constant PHASE_BROKEN = 3;

    struct Call {
        address caller;
        uint16 target; // hundredths: 200 = 2x
        uint8 status;
        bool broken; // settled because the dev broke first
        uint64 start;
        uint64 leftAt;
        uint128 stake; // BNB
        uint128 tokens; // tokens locked
        uint256 entryPrice; // UQ112x112 BNB per token paid, tax included
        uint256 reward; // tokens paid on a hit
        uint256 proceeds; // BNB from the sale when leaving
        uint256 buyersPart; // BNB for the buyer list
        bytes32 buyersRoot;
        uint256 buyersWeight;
    }

    struct Check {
        uint256 cumulative;
        uint64 at;
    }

    struct Record {
        uint32 calls;
        uint32 hits;
        uint32 left;
        uint32 broken;
    }

    address public launch;
    address public token;
    address public vault;
    address public listPoster;
    BondPoolLib.Pool internal _pool;

    /// @notice Tokens left in the caller pot.
    uint256 public pot;
    Call[] internal _calls;
    mapping(uint256 id => Check) public checks;
    mapping(uint256 id => mapping(address buyer => bool)) public buyerClaimed;
    mapping(address caller => Record) public records;

    /// @dev Sum over open calls of stake x (target - 100), and of stake x (target - 100) x start, so the total open
    ///      weight at time t is t x weightRate - weightStart.
    uint256 public weightRate;
    uint256 public weightStart;

    event Called(uint256 indexed id, address indexed caller, uint16 target, uint256 stake, uint256 tokens);
    event CheckStarted(uint256 indexed id, uint64 at);
    event CallHit(uint256 indexed id, address indexed caller, uint256 tokens, uint256 reward);
    event CallLeft(uint256 indexed id, address indexed caller, uint256 proceeds, bool broken);
    event BuyersPosted(uint256 indexed id, bytes32 root, uint256 weight, uint256 callerCut, uint256 buyersPart);
    event BuyerPaid(uint256 indexed id, address indexed buyer, uint256 amount);

    error NotOpen();
    error BadTarget();
    error TooSmall();
    error ClosedToCalls();
    error NotCaller();
    error CheckNotReady();
    error TargetNotReached();
    error NotBroken();
    error NotPoster();
    error NotWaiting();
    error ListWindowOpen();
    error ListWindowClosed();
    error BadProof();
    error AlreadyClaimed();
    error NotLaunch();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Set up by the launch right after the token exists; the launch then sends the pot tokens here.
    function initialize(address launch_, address token_, address pair_, address vault_, address poster_, uint256 pot_)
        external
        initializer
    {
        launch = launch_;
        token = token_;
        vault = vault_;
        listPoster = poster_;
        pot = pot_;
        _pool = BondPoolLib.load(pair_, token_);
        // Tokens locked here must not earn Flap's holder dividends; their slice goes to real holders.
        try ITaxTokenDividendLite(token_).dividendContract() returns (address d) {
            if (d != address(0)) try IDividendRenounceLite(d).renounceDividends() {} catch {}
        } catch {}
    }

    receive() external payable {}

    // ─────────────────────────────────────────────────────────────────────────
    // Calls
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Lock BNB behind a call. The BNB buys the token at once; the tokens stay here.
    /// @param target    Target in hundredths of the entry price: 200 (2x) to 1000 (10x).
    /// @param minTokens Slippage floor for the buy.
    function call(uint16 target, uint256 minTokens) external payable nonReentrant returns (uint256 id) {
        if (target < MIN_TARGET || target > MAX_TARGET) revert BadTarget();
        if (msg.value < MIN_CALL) revert TooSmall();
        uint256 ph = IBondLaunchLite(launch).phaseCode();
        if (ph != PHASE_LAUNCHED && ph != PHASE_KEPT) revert ClosedToCalls();

        uint256 got = _pool.buy(msg.value, minTokens);
        id = _calls.length;
        _calls.push(
            Call({
                caller: msg.sender,
                target: target,
                status: OPEN,
                broken: false,
                start: uint64(block.timestamp),
                leftAt: 0,
                stake: uint128(msg.value),
                tokens: uint128(got),
                entryPrice: (msg.value << 112) / got,
                reward: 0,
                proceeds: 0,
                buyersPart: 0,
                buyersRoot: bytes32(0),
                buyersWeight: 0
            })
        );
        uint256 rate = msg.value * (target - 100);
        weightRate += rate;
        weightStart += rate * block.timestamp;
        records[msg.sender].calls += 1;
        emit Called(id, msg.sender, target, msg.value, got);
    }

    /// @notice Start the price check for a call: the average price is measured from now. Anyone may start it; a
    ///         running check can only be restarted once it is too old to use.
    function startCheck(uint256 id) external {
        Call storage c = _calls[id];
        if (c.status != OPEN) revert NotOpen();
        Check storage k = checks[id];
        if (k.at != 0 && block.timestamp <= k.at + CHECK_MAX) revert CheckNotReady();
        k.cumulative = _pool.cumulative();
        k.at = uint64(block.timestamp);
        emit CheckStarted(id, k.at);
    }

    /// @notice Pay a call whose target the pool's average price reached over the running check (30 min to 2 h).
    ///         Anyone may call it; tokens and reward go to the caller.
    function hit(uint256 id) external nonReentrant {
        Call storage c = _calls[id];
        if (c.status != OPEN) revert NotOpen();
        Check memory k = checks[id];
        if (k.at == 0 || block.timestamp < k.at + CHECK_MIN || block.timestamp > k.at + CHECK_MAX) {
            revert CheckNotReady();
        }
        uint256 avg = (_pool.cumulative() - k.cumulative) / (block.timestamp - k.at);
        if (avg * 100 < c.entryPrice * c.target) revert TargetNotReached();

        uint256 w = _weight(c);
        uint256 total = block.timestamp * weightRate - weightStart; // includes this call
        uint256 reward = total == 0 ? 0 : (pot * w) / total;
        _close(c);
        c.status = HIT;
        c.reward = reward;
        pot -= reward;
        records[c.caller].hits += 1;
        token.safeTransfer(c.caller, uint256(c.tokens) + reward);
        emit CallHit(id, c.caller, c.tokens, reward);
    }

    /// @notice Leave a call before its target: the locked tokens are sold. The split waits for the buyer list.
    function leave(uint256 id, uint256 minBnb) external nonReentrant {
        Call storage c = _calls[id];
        if (msg.sender != c.caller) revert NotCaller();
        _sellOut(id, c, minBnb, false);
    }

    /// @notice After the dev broke the bond, settle a call that had not hit. Anyone may call it.
    function settleBroken(uint256 id, uint256 minBnb) external nonReentrant {
        if (IBondLaunchLite(launch).phaseCode() != PHASE_BROKEN) revert NotBroken();
        _sellOut(id, _calls[id], minBnb, true);
    }

    function _sellOut(uint256 id, Call storage c, uint256 minBnb, bool broken) internal {
        if (c.status != OPEN) revert NotOpen();
        _close(c);
        c.status = LEFT;
        c.broken = broken;
        c.leftAt = uint64(block.timestamp);
        c.proceeds = _pool.sell(c.tokens, minBnb);
        if (broken) records[c.caller].broken += 1;
        else records[c.caller].left += 1;
        emit CallLeft(id, c.caller, c.proceeds, broken);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Buyer list
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Post the buyer list for a call that was left: wallets that bought after the call and sold or sent
    ///         none of it before the exit, each weighted by BNB bought x seconds held. Leaf =
    ///         keccak256(abi.encode(this, id, buyer, weight)). Weight 0 means nobody qualifies: the caller keeps
    ///         all of the sale.
    function postBuyers(uint256 id, bytes32 root, uint256 weight) external nonReentrant {
        if (msg.sender != listPoster) revert NotPoster();
        Call storage c = _calls[id];
        if (c.status != LEFT) revert NotWaiting();
        if (block.timestamp > c.leftAt + LIST_WINDOW) revert ListWindowClosed();
        c.status = SETTLED;
        uint256 cut = weight == 0 ? c.proceeds : callerCut(c.stake, c.proceeds);
        c.buyersRoot = root;
        c.buyersWeight = weight;
        c.buyersPart = c.proceeds - cut;
        if (cut > 0) c.caller.safeTransferETH(cut);
        emit BuyersPosted(id, root, weight, cut, c.buyersPart);
    }

    /// @notice No list within 3 days: the caller takes their cut and the buyers' part goes to the vault.
    function expireList(uint256 id) external nonReentrant {
        Call storage c = _calls[id];
        if (c.status != LEFT) revert NotWaiting();
        if (block.timestamp <= c.leftAt + LIST_WINDOW) revert ListWindowOpen();
        c.status = SETTLED;
        uint256 cut = callerCut(c.stake, c.proceeds);
        uint256 rest = c.proceeds - cut;
        if (cut > 0) c.caller.safeTransferETH(cut);
        if (rest > 0) _toVault(rest);
        emit BuyersPosted(id, bytes32(0), 0, cut, 0);
    }

    /// @notice A listed buyer takes their share, paid to the buying wallet.
    function claimBuyer(uint256 id, address buyer, uint256 weight, bytes32[] calldata proof) external nonReentrant {
        Call storage c = _calls[id];
        if (c.status != SETTLED || c.buyersWeight == 0) revert NotWaiting();
        if (buyerClaimed[id][buyer]) revert AlreadyClaimed();
        bytes32 leaf = keccak256(abi.encode(address(this), id, buyer, weight));
        if (!MerkleProofLib.verifyCalldata(proof, c.buyersRoot, leaf)) revert BadProof();
        buyerClaimed[id][buyer] = true;
        uint256 amount = (c.buyersPart * weight) / c.buyersWeight;
        buyer.safeTransferETH(amount);
        emit BuyerPaid(id, buyer, amount);
    }

    /// @notice What a caller keeps when leaving with buyers on the list: 90% of the stake if the sale brings at
    ///         least the stake; otherwise a cut sliding from 90% (sale = stake) to 50% (sale = 0) of the sale.
    function callerCut(uint256 stake_, uint256 proceeds) public pure returns (uint256) {
        if (proceeds >= stake_) return (stake_ * 9) / 10;
        return proceeds / 2 + (2 * proceeds * proceeds) / (5 * stake_);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internals and views
    // ─────────────────────────────────────────────────────────────────────────

    function _weight(Call storage c) internal view returns (uint256) {
        return uint256(c.stake) * (c.target - 100) * (block.timestamp - c.start);
    }

    function _close(Call storage c) internal {
        uint256 rate = uint256(c.stake) * (c.target - 100);
        weightRate -= rate;
        weightStart -= rate * c.start;
    }

    function _toVault(uint256 amount) internal {
        // If the vault refuses, the BNB stays here rather than blocking the caller's cut.
        vault.call{value: amount, gas: 200_000}("");
    }

    function callCount() external view returns (uint256) {
        return _calls.length;
    }

    function getCall(uint256 id) external view returns (Call memory) {
        return _calls[id];
    }

    /// @notice The reward a call would take if it hit now.
    function rewardIfHitNow(uint256 id) external view returns (uint256) {
        Call storage c = _calls[id];
        if (c.status != OPEN) return 0;
        uint256 total = block.timestamp * weightRate - weightStart;
        return total == 0 ? 0 : (pot * _weight(c)) / total;
    }

    function pool() external view returns (address) {
        return _pool.pair;
    }
}
