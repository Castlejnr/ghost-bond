// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ReentrancyGuard} from "solady/utils/ReentrancyGuard.sol";
import {BondPoolLib} from "./BondPoolLib.sol";

/// @notice The launch facts the desk reads.
interface IBondVouchesLite {
    function vouched() external view returns (uint256);
    function vouches(address account) external view returns (uint256);
}

/// @notice The Ghost Dividends vault's dev share: the launch's part of the tax, booked apart from holders' rounds.
interface IVaultDevShareLite {
    function pullDevShare() external returns (uint256);
    function forfeitDevShare() external returns (uint256);
}

interface IDividendRenounceLite2 {
    function renounceDividends() external;
}

interface ITaxTokenDividendLite2 {
    function dividendContract() external view returns (address);
}

/// @title SealedBondDesk
/// @notice Holds the dev's bonded tokens and the dev's share of the tax for one Sealed Dev Bond launch.
///
///   - Kept (after the unlock date): the launch calls `releaseKept`; vouchers' reward tokens go back to the
///     launch for `withdrawVouch`, the rest and any held tax share go to the dev.
///   - Broken: before the unlock date the dev's tokens can only leave by being sold here. Every early sale sends
///     `slashBps` of its BNB to the vouchers (to the vault if nobody vouched) and the rest to the dev. The first
///     sale breaks the bond; the launch records it and forfeits the stake and every vouch to the vault. Tokens
///     still unsold at the unlock date are released to the dev with no penalty.
///   - Dev share of the tax, in the mode the dev picked at launch: held here until the unlock date (all of it
///     goes to holders on a break), or paid out as it comes in (only the unpaid part goes on a break).
contract SealedBondDesk is Initializable, ReentrancyGuard {
    using SafeTransferLib for address;
    using BondPoolLib for BondPoolLib.Pool;

    address public launch;
    address public creator;
    address public token;
    address public vault;
    uint64 public unlockAt;
    uint16 public slashBps;
    uint16 public voucherRewardBps;
    /// @notice True: the dev's tax share waits here until the unlock date. False: it is paid out as it comes in.
    bool public devShareHeld;
    bool public broken;
    bool public settled;
    BondPoolLib.Pool internal _pool;

    /// @notice Dev's tax share waiting here (held mode, or anything not yet forwarded).
    uint256 public devShareWaiting;
    uint256 public devSharePaid;
    /// @notice BNB from early-sale penalties, shared by vouchers pro rata to their vouch.
    uint256 public voucherPenaltyTotal;
    mapping(address voucher => uint256) public penaltyClaimed;
    uint256 public earlySold;
    uint256 public earlyProceeds;

    event EarlySale(uint256 tokens, uint256 bnb, uint256 toVouchers, uint256 toDev, bool first);
    event DevShare(uint256 amount, bool paidOut);
    event Released(uint256 toDev, uint256 toVouchers, uint256 devShare, bool kept);
    event PenaltyClaimed(address indexed voucher, uint256 amount);

    error NotLaunch();
    error NotCreator();
    error Settled();
    error TooLate();
    error TooEarly();
    error NotBroken();
    error NothingToClaim();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    modifier onlyLaunch() {
        if (msg.sender != launch) revert NotLaunch();
        _;
    }

    /// @notice Made by the factory before launch (so the vault can name it), set up by the launch after it.
    function initialize(
        address launch_,
        address creator_,
        address token_,
        address pair_,
        address vault_,
        uint64 unlockAt_,
        uint16 slashBps_,
        uint16 voucherRewardBps_,
        bool devShareHeld_
    ) external initializer {
        launch = launch_;
        creator = creator_;
        token = token_;
        vault = vault_;
        unlockAt = unlockAt_;
        slashBps = slashBps_;
        voucherRewardBps = voucherRewardBps_;
        devShareHeld = devShareHeld_;
        _pool = BondPoolLib.load(pair_, token_);
        try ITaxTokenDividendLite2(token_).dividendContract() returns (address d) {
            if (d != address(0)) try IDividendRenounceLite2(d).renounceDividends() {} catch {}
        } catch {}
    }

    receive() external payable {}

    // ─────────────────────────────────────────────────────────────────────────
    // Early sales (a broken bond)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The launch's early exit: marks the bond broken here and makes the first sale.
    function breakAndSell(uint256 amount, uint256 minBnb) external onlyLaunch nonReentrant {
        if (settled) revert Settled();
        broken = true;
        _forfeitDevShare();
        _sell(amount, minBnb, true);
    }

    /// @notice Sell more of the bonded tokens before the unlock date after the bond broke. Same split.
    function sellEarly(uint256 amount, uint256 minBnb) external nonReentrant {
        if (msg.sender != creator) revert NotCreator();
        if (!broken) revert NotBroken();
        if (block.timestamp >= unlockAt) revert TooLate();
        _sell(amount, minBnb, false);
    }

    function _sell(uint256 amount, uint256 minBnb, bool first) internal {
        uint256 bnb = _pool.sell(amount, minBnb);
        uint256 pen = (bnb * slashBps) / 10_000;
        uint256 toDev = bnb - pen;
        earlySold += amount;
        earlyProceeds += bnb;
        if (pen > 0) {
            if (IBondVouchesLite(launch).vouched() > 0) voucherPenaltyTotal += pen;
            else _toVault(pen);
        }
        if (toDev > 0) creator.safeTransferETH(toDev);
        emit EarlySale(amount, bnb, pen, toDev, first);
    }

    /// @notice A voucher takes their part of the early-sale penalties.
    function claimPenalty() external nonReentrant {
        uint256 total = IBondVouchesLite(launch).vouched();
        uint256 mine = IBondVouchesLite(launch).vouches(msg.sender);
        if (total == 0 || mine == 0) revert NothingToClaim();
        uint256 due = (voucherPenaltyTotal * mine) / total - penaltyClaimed[msg.sender];
        if (due == 0) revert NothingToClaim();
        penaltyClaimed[msg.sender] += due;
        msg.sender.safeTransferETH(due);
        emit PenaltyClaimed(msg.sender, due);
    }

    function penaltyOf(address voucher) external view returns (uint256) {
        uint256 total = IBondVouchesLite(launch).vouched();
        if (total == 0) return 0;
        return (voucherPenaltyTotal * IBondVouchesLite(launch).vouches(voucher)) / total - penaltyClaimed[voucher];
    }

    // ─────────────────────────────────────────────────────────────────────────
    // End of the bond
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Kept: called by the launch's `settle`. Sends `voucherReward` tokens to the launch (for vouchers) and
    ///         the rest, plus any held tax share, to the dev.
    function releaseKept(uint256 voucherReward) external onlyLaunch nonReentrant {
        if (settled || broken) revert Settled();
        settled = true;
        pullDevShare();
        uint256 bal = _tokenBalance();
        if (voucherReward > bal) voucherReward = bal;
        if (voucherReward > 0) token.safeTransfer(launch, voucherReward);
        uint256 rest = bal - voucherReward;
        if (rest > 0) token.safeTransfer(creator, rest);
        uint256 share = devShareWaiting;
        devShareWaiting = 0;
        devSharePaid += share;
        if (share > 0) creator.safeTransferETH(share);
        emit Released(rest, voucherReward, share, true);
    }

    /// @notice Broken: from the unlock date on, tokens the dev did not sell are released with no penalty.
    function releaseBroken() external nonReentrant {
        if (!broken) revert NotBroken();
        if (block.timestamp < unlockAt) revert TooEarly();
        if (settled) revert Settled();
        settled = true;
        uint256 bal = _tokenBalance();
        if (bal > 0) token.safeTransfer(creator, bal);
        emit Released(bal, 0, 0, false);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Dev share of the tax
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Collect the dev's tax share from the vault. Anyone may call it. Held mode keeps it here until the
    ///         unlock date; paid mode forwards it to the dev. After a break it goes to the vault for holders.
    function pullDevShare() public returns (uint256 got) {
        if (vault == address(0)) return 0;
        if (broken) {
            // After a break the vault keeps what it owes the dev for holders, with no transfer.
            try IVaultDevShareLite(vault).forfeitDevShare() {} catch {}
            return 0;
        }
        uint256 before = address(this).balance;
        try IVaultDevShareLite(vault).pullDevShare() {} catch {}
        got = address(this).balance - before;
        if (got == 0) return 0;
        if (devShareHeld || settled) {
            if (settled) {
                devSharePaid += got;
                creator.safeTransferETH(got);
            } else {
                devShareWaiting += got;
            }
        } else {
            devSharePaid += got;
            creator.safeTransferETH(got);
        }
        emit DevShare(got, !(devShareHeld && !settled));
    }

    function _forfeitDevShare() internal {
        if (vault != address(0)) try IVaultDevShareLite(vault).forfeitDevShare() {} catch {}
        uint256 w = devShareWaiting;
        devShareWaiting = 0;
        if (w > 0) _toVault(w);
    }

    function _toVault(uint256 amount) internal {
        // If the vault refuses, the BNB stays here rather than blocking the sale.
        vault.call{value: amount, gas: 200_000}("");
    }

    function _tokenBalance() internal view returns (uint256) {
        (bool ok, bytes memory ret) = token.staticcall(abi.encodeWithSignature("balanceOf(address)", address(this)));
        return ok && ret.length >= 32 ? abi.decode(ret, (uint256)) : 0;
    }

    function pool() external view returns (address) {
        return _pool.pair;
    }
}
