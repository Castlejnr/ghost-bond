// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IFlapTriggerService, ITriggerReceiver} from "./bonding-curve/flap/IFlapTriggerService.sol";
import {GhostRing} from "./GhostRing.sol";
import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/token/ERC20/utils/SafeERC20.sol";
import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin-contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";

/// @title GhostDividendsCore
/// @notice A Flap tax vault that pays the token's trading tax to holders as BNB
///         dividends, claimed privately: each payout goes to a wallet of the
///         holder's choice and cannot be tied to the wallet that holds the tokens.
///
/// @dev  ── HOW IT WORKS ──────────────────────────────────────────────────────
///
///  1. Shield. A holder locks tokens into the vault in fixed-size "notes"
///     (noteSize tokens each). For every note they register a fresh "ghost"
///     public key P = x·G whose secret x only they know. This step is public.
///
///  2. Earn. The token's tax arrives as BNB through `receive()` and is pooled
///     per epoch. When an epoch closes (by the Flap Trigger service or by anyone
///     once it is due) the pool is split evenly across every note that was
///     shielded for the whole epoch.
///
///  3. Claim like a ghost. To collect a note's share for the last closed epoch,
///     the holder publishes a ring signature over a ring of eligible notes
///     (theirs plus decoys), naming any recipient wallet. The signature proves
///     "one of these notes is mine" without saying which. Its key image is the
///     per-epoch nullifier that stops a second claim. Because the signature fixes
///     the recipient and relayer fee, anyone can submit it — a relayer pays the gas
///     and earns the fee, so the fresh wallet never needs BNB first.
///
///  4. Exit. Owners can unshield a note at any time (public, back to the owner);
///     an exited note stops earning from the epoch it leaves in.
///
///  Unclaimed shares roll into the next epoch, so nothing is stranded.
///
///  ── FLAP RULES FOLLOWED ─────────────────────────────────────────────────────
///  - receive() only adds to a counter (well under 100k gas).
///  - No privileged parameters; the only privileged path is Guardian-only beacon upgrade.
///  - Trigger callbacks check the sender and the pending request id, and stay far below 2M gas.
///  - Literal bilingual revert strings, no custom errors.
abstract contract GhostDividendsCore is Initializable, ReentrancyGuardUpgradeable, ITriggerReceiver {
    using SafeERC20 for IERC20;

    // ─────────────────────────────────────────────────────────────────────────
    // Types
    // ─────────────────────────────────────────────────────────────────────────

    struct Note {
        address owner;
        uint32 activeFrom; // first epoch this note earns in
        uint32 exitEpoch; // epoch it was unshielded in (NOT_EXITED if still shielded)
        uint256 px; // ghost public key
        uint256 py;
    }

    struct EpochInfo {
        uint128 revenue; // BNB split in this epoch (incl. carried amounts)
        uint128 perNote; // BNB each eligible note can claim
        uint64 eligibleNotes; // notes that earned in this epoch
        uint64 claims; // successful claims so far
        uint64 closedAt; // timestamp the epoch was closed
        uint128 claimed; // BNB paid out for this epoch (incl. relayer fees)
        uint256 hx; // per-epoch base point H_e for key images
        uint256 hy;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Constants
    // ─────────────────────────────────────────────────────────────────────────

    uint32 public constant NOT_EXITED = type(uint32).max;
    uint256 public constant MAX_RING = 32;
    uint256 public constant MIN_RING = 4;
    uint256 public constant MAX_NOTES_PER_DEPOSIT = 20;
    uint256 public constant MIN_EPOCH_LENGTH = 10 minutes;
    uint256 public constant MAX_EPOCH_LENGTH = 30 days;
    bytes32 internal constant H_DOMAIN = keccak256("GhostDividends.H.v1");
    bytes32 internal constant CLAIM_DOMAIN = keccak256("GhostDividends.claim.v1");

    // ─────────────────────────────────────────────────────────────────────────
    // Storage
    // ─────────────────────────────────────────────────────────────────────────

    address public taxToken;
    uint256 public noteSize;
    uint256 public epochLength;
    address public triggerService;

    uint256 public currentEpoch;
    uint256 public epochStartedAt;

    /// @notice BNB received during the current epoch.
    uint256 public pendingRevenue;
    /// @notice BNB carried into the next split (no eligible notes, rounding dust, unclaimed shares).
    uint256 public carryOver;

    /// @notice Notes earning in the current epoch.
    uint256 public activeNotes;
    /// @notice Notes shielded this epoch; they start earning next epoch.
    uint256 public pendingNotes;

    Note[] internal _notes;
    mapping(address => uint256[]) internal _notesByOwner;
    mapping(uint256 => EpochInfo) internal _epochs;
    mapping(bytes32 => bool) public keyImageUsed;

    uint256 public pendingTriggerId;
    bool public hasPendingTrigger;

    uint256 public totalReceived;
    uint256 public totalClaimed;
    uint256 public totalClaims;

    /// @notice Dev's share of incoming tax (bps of what this vault receives), set at launch.
    ///         0 = none: every wei is split between shielded notes, as before.
    uint16 public devShareBps;
    /// @notice The only address that can take or give up the dev's share (a Sealed Dev Bond
    ///         launcher, which holds it until the bond's unlock date or returns it on a break).
    address public devShareTo;
    /// @notice Dev's share booked and not yet taken. It is never part of a round's split.
    uint256 public devShareOwed;
    /// @notice All BNB ever booked as the dev's share.
    uint256 public totalDevShare;

    // ─────────────────────────────────────────────────────────────────────────
    // Events
    // ─────────────────────────────────────────────────────────────────────────

    event RevenueReceived(address indexed from, uint256 amount);
    event Shielded(address indexed owner, uint256 indexed noteId, uint256 px, uint256 py, uint256 activeFrom);
    event Unshielded(address indexed owner, uint256 indexed noteId, uint256 epoch);
    event EpochClosed(uint256 indexed epoch, uint256 revenue, uint256 eligibleNotes, uint256 perNote);
    event GhostClaim(
        uint256 indexed epoch, bytes32 indexed keyImage, address indexed recipient, uint256 amount, address relayer, uint256 fee
    );
    event TriggerScheduled(uint256 requestId, uint256 executeAfter, uint256 fee);
    event DevShareBooked(uint256 amount);
    event DevSharePulled(address indexed to, uint256 amount);
    event DevShareForfeited(uint256 amount);

    /// @dev Called by the concrete vault's `initialize`.
    function __GhostDividends_init(address _taxToken, uint256 _noteSize, uint256 _epochLength, address _triggerService)
        internal
        onlyInitializing
    {
        require(_taxToken != address(0), unicode"Zero token / 代币地址为零");
        require(_noteSize > 0, unicode"Note size must be > 0 / 份额大小必须大于0");
        require(
            _epochLength >= MIN_EPOCH_LENGTH && _epochLength <= MAX_EPOCH_LENGTH,
            unicode"Epoch length out of range / 周期长度超出范围"
        );
        __ReentrancyGuard_init();
        taxToken = _taxToken;
        noteSize = _noteSize;
        epochLength = _epochLength;
        triggerService = _triggerService;
        currentEpoch = 1;
        epochStartedAt = block.timestamp;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Revenue
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Called once by the concrete vault's `initialize`, after __GhostDividends_init.
    function _setDevShare(uint256 bps, address to) internal onlyInitializing {
        require(bps < 10_000, unicode"Dev share too high / 开发者份额过高");
        require(bps == 0 || to != address(0), unicode"No dev share address / 缺少开发者份额地址");
        devShareBps = uint16(bps);
        devShareTo = bps == 0 ? address(0) : to;
    }

    /// @notice Tax revenue arrives here. Only bookkeeping, no external calls. When the launch
    ///         set a dev share, that part of each payment is booked for the dev; BNB sent by the
    ///         dev-share address itself (forfeits, a returned share) goes wholly to holders.
    receive() external payable {
        uint256 toHolders = msg.value;
        uint256 bps = devShareBps;
        if (bps != 0 && msg.sender != devShareTo) {
            uint256 d = (msg.value * bps) / 10_000;
            if (d > 0) {
                devShareOwed += d;
                totalDevShare += d;
                toHolders -= d;
                emit DevShareBooked(d);
            }
        }
        pendingRevenue += toHolders;
        totalReceived += msg.value;
        emit RevenueReceived(msg.sender, msg.value);
    }

    /// @notice The dev-share address takes what is booked for the dev. Reverts if it can't receive.
    function pullDevShare() external nonReentrant returns (uint256 amount) {
        require(msg.sender == devShareTo && devShareTo != address(0), unicode"Not the dev share address / 非开发者份额地址");
        amount = devShareOwed;
        if (amount == 0) return 0;
        devShareOwed = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, unicode"Dev share transfer failed / 开发者份额转账失败");
        emit DevSharePulled(msg.sender, amount);
    }

    /// @notice The dev-share address gives up what is booked (a broken bond): it joins this
    ///         round's split for holders, with no transfer.
    function forfeitDevShare() external nonReentrant returns (uint256 amount) {
        require(msg.sender == devShareTo && devShareTo != address(0), unicode"Not the dev share address / 非开发者份额地址");
        amount = devShareOwed;
        devShareOwed = 0;
        pendingRevenue += amount;
        emit DevShareForfeited(amount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Shield / unshield
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Shield `pubkeys.length / 2` notes. `pubkeys` is a flat list of
    ///         ghost public keys [x0, y0, x1, y1, ...]. Pulls noteSize tokens per note.
    function shield(uint256[] calldata pubkeys) external nonReentrant {
        uint256 count = pubkeys.length / 2;
        require(count > 0 && pubkeys.length % 2 == 0, unicode"Bad key list / 公钥列表无效");
        require(count <= MAX_NOTES_PER_DEPOSIT, unicode"Too many notes / 份额数量过多");

        uint256 amount = noteSize * count;
        IERC20 token = IERC20(taxToken);
        uint256 beforeBal = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        require(
            token.balanceOf(address(this)) - beforeBal == amount, unicode"Transfer amount mismatch / 转账金额不符"
        );

        uint32 activeFrom = uint32(currentEpoch + 1);
        for (uint256 i = 0; i < count; i++) {
            uint256 px = pubkeys[2 * i];
            uint256 py = pubkeys[2 * i + 1];
            require(GhostRing.isOnCurve(px, py), unicode"Key not on curve / 公钥不在曲线上");
            uint256 id = _notes.length;
            _notes.push(Note({owner: msg.sender, activeFrom: activeFrom, exitEpoch: NOT_EXITED, px: px, py: py}));
            _notesByOwner[msg.sender].push(id);
            emit Shielded(msg.sender, id, px, py, activeFrom);
        }
        pendingNotes += count;
        _maybeSchedule();
    }

    /// @notice Unshield a note: its tokens go back to its owner and it stops earning
    ///         from the current epoch on.
    function unshield(uint256 noteId) external nonReentrant {
        require(noteId < _notes.length, unicode"No such note / 份额不存在");
        Note storage note = _notes[noteId];
        require(note.owner == msg.sender, unicode"Not your note / 不是你的份额");
        require(note.exitEpoch == NOT_EXITED, unicode"Already unshielded / 已经取出");

        uint256 epoch = currentEpoch;
        note.exitEpoch = uint32(epoch);
        if (note.activeFrom <= epoch) {
            activeNotes -= 1;
        } else {
            pendingNotes -= 1;
        }
        IERC20(taxToken).safeTransfer(msg.sender, noteSize);
        emit Unshielded(msg.sender, noteId, epoch);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Epochs
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Close the current epoch once it is due. Anyone may call; the Flap
    ///         Trigger service calls it automatically when configured.
    function closeEpoch() external nonReentrant {
        require(block.timestamp >= epochStartedAt + epochLength, unicode"Epoch not over yet / 周期尚未结束");
        _closeEpoch();
    }

    /// @inheritdoc ITriggerReceiver
    function trigger(uint256 requestId) external override nonReentrant {
        require(msg.sender == triggerService && triggerService != address(0), unicode"Only trigger service / 仅限触发服务");
        require(hasPendingTrigger && requestId == pendingTriggerId, unicode"Unknown request / 未知请求");
        hasPendingTrigger = false;
        // Delivery can be late; re-check the time and act only when due.
        if (block.timestamp >= epochStartedAt + epochLength) {
            _closeEpoch();
        } else {
            _maybeSchedule();
        }
    }

    function _closeEpoch() internal {
        uint256 epoch = currentEpoch;

        // Shares of the previous epoch that nobody claimed roll forward.
        if (epoch > 1) {
            EpochInfo storage prev = _epochs[epoch - 1];
            uint256 allocated = uint256(prev.perNote) * prev.eligibleNotes;
            if (allocated > prev.claimed) carryOver += allocated - prev.claimed;
        }

        uint256 revenue = pendingRevenue + carryOver;
        pendingRevenue = 0;
        carryOver = 0;

        // Keep back the fee for the next Trigger close before splitting, so a round that
        // pays out everything still schedules the next one and rounds keep closing by themselves.
        uint256 reserve = _triggerReserve(revenue);
        revenue -= reserve;

        EpochInfo storage info = _epochs[epoch];
        uint256 eligible = activeNotes;
        uint256 perNote = 0;
        if (eligible > 0) {
            perNote = revenue / eligible;
            carryOver = revenue - perNote * eligible;
        } else {
            carryOver = revenue;
        }
        info.revenue = uint128(revenue);
        info.perNote = uint128(perNote);
        info.eligibleNotes = uint64(eligible);
        info.closedAt = uint64(block.timestamp);
        (info.hx, info.hy) = GhostRing.hashToCurve(_hSeed(epoch));

        emit EpochClosed(epoch, revenue, eligible, perNote);

        activeNotes += pendingNotes;
        pendingNotes = 0;
        currentEpoch = epoch + 1;
        epochStartedAt = block.timestamp;

        carryOver += reserve;
        _maybeSchedule();
    }

    /// @dev The Trigger fee to hold back at a close, or zero when no Trigger is set, one is
    ///      already pending, the fee can't be read or the round can't cover it.
    function _triggerReserve(uint256 available) internal view returns (uint256) {
        address svc = triggerService;
        if (svc == address(0) || hasPendingTrigger) return 0;
        try IFlapTriggerService(svc).getFee() returns (uint256 f) {
            return f <= available ? f : 0;
        } catch {
            return 0;
        }
    }

    /// @dev Ask the Flap Trigger service to close the next epoch. The fee is taken
    ///      from carried BNB first, then this epoch's revenue. Never reverts.
    function _maybeSchedule() internal {
        address svc = triggerService;
        if (svc == address(0) || hasPendingTrigger) return;
        uint256 fee;
        try IFlapTriggerService(svc).getFee() returns (uint256 f) {
            fee = f;
        } catch {
            return;
        }
        if (fee > carryOver + pendingRevenue) return;
        uint256 executeAfter = epochStartedAt + epochLength;
        try IFlapTriggerService(svc).requestTrigger{value: fee}(uint64(executeAfter)) returns (uint256 id) {
            if (fee <= carryOver) {
                carryOver -= fee;
            } else {
                pendingRevenue -= (fee - carryOver);
                carryOver = 0;
            }
            pendingTriggerId = id;
            hasPendingTrigger = true;
            emit TriggerScheduled(id, executeAfter, fee);
        } catch {}
    }

    function _hSeed(uint256 epoch) internal view returns (bytes32) {
        return keccak256(abi.encode(H_DOMAIN, block.chainid, address(this), epoch));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Ghost claim
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The message a claim signature commits to.
    function claimMessage(uint256 epoch, uint256[] calldata ring, address recipient, uint256 fee)
        public
        view
        returns (bytes32)
    {
        return keccak256(
            abi.encode(CLAIM_DOMAIN, block.chainid, address(this), epoch, keccak256(abi.encodePacked(ring)), recipient, fee)
        );
    }

    /// @notice Claim one note's share of the last closed epoch to `recipient`.
    /// @param epoch     Must be the last closed epoch (currentEpoch - 1).
    /// @param ring      Strictly increasing ids of notes eligible in `epoch`; one is the claimer's.
    /// @param keyImage  [Ix, Iy] = x·H_epoch.
    /// @param c0        Ring signature starting challenge.
    /// @param s         Ring signature responses, one per ring member.
    /// @param recipient Wallet that receives the BNB.
    /// @param fee       Part of the share paid to msg.sender (a relayer); 0 when self-submitted.
    function claim(
        uint256 epoch,
        uint256[] calldata ring,
        uint256[2] calldata keyImage,
        uint256 c0,
        uint256[] calldata s,
        address recipient,
        uint256 fee
    ) external nonReentrant {
        require(epoch >= 1 && epoch + 1 == currentEpoch, unicode"Epoch not claimable / 该周期不可领取");
        require(recipient != address(0), unicode"Zero recipient / 接收地址为零");
        EpochInfo storage info = _epochs[epoch];
        uint256 share = info.perNote;
        require(share > 0, unicode"Nothing to claim / 没有可领取的分红");
        require(fee <= share, unicode"Fee too high / 手续费过高");

        uint256 n = ring.length;
        uint256 minRing = info.eligibleNotes < MIN_RING ? info.eligibleNotes : MIN_RING;
        require(n >= minRing && n <= MAX_RING, unicode"Bad ring size / 环大小无效");

        bytes32 ki = keccak256(abi.encodePacked(keyImage[0], keyImage[1]));
        require(!keyImageUsed[ki], unicode"Already claimed / 已经领取过");

        _verifyClaim(epoch, ring, keyImage, c0, s, recipient, fee, info.hx, info.hy);

        keyImageUsed[ki] = true;
        info.claims += 1;
        info.claimed += uint128(share);
        totalClaimed += share;
        totalClaims += 1;

        uint256 toRecipient = share - fee;
        if (toRecipient > 0) {
            (bool ok,) = recipient.call{value: toRecipient}("");
            require(ok, unicode"Payout failed / 分红发送失败");
        }
        if (fee > 0) {
            (bool ok2,) = msg.sender.call{value: fee}("");
            require(ok2, unicode"Fee payout failed / 手续费发送失败");
        }
        emit GhostClaim(epoch, ki, recipient, toRecipient, msg.sender, fee);
    }

    function _verifyClaim(
        uint256 epoch,
        uint256[] calldata ring,
        uint256[2] calldata keyImage,
        uint256 c0,
        uint256[] calldata s,
        address recipient,
        uint256 fee,
        uint256 hx,
        uint256 hy
    ) internal view {
        (uint256[] memory xs, uint256[] memory ys) = _loadRing(epoch, ring);
        bytes32 m = claimMessage(epoch, ring, recipient, fee);
        require(
            GhostRing.verify(m, xs, ys, hx, hy, keyImage[0], keyImage[1], c0, s),
            unicode"Invalid ring signature / 环签名无效"
        );
    }

    function _loadRing(uint256 epoch, uint256[] calldata ring)
        internal
        view
        returns (uint256[] memory xs, uint256[] memory ys)
    {
        uint256 n = ring.length;
        xs = new uint256[](n);
        ys = new uint256[](n);
        uint256 last;
        for (uint256 i = 0; i < n; i++) {
            uint256 id = ring[i];
            require(i == 0 || id > last, unicode"Ring must be sorted / 环必须递增排序");
            require(id < _notes.length, unicode"No such note / 份额不存在");
            Note storage note = _notes[id];
            require(
                note.activeFrom <= epoch && note.exitEpoch > epoch, unicode"Ring note not eligible / 环中份额不符合条件"
            );
            xs[i] = note.px;
            ys[i] = note.py;
            last = id;
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views
    // ─────────────────────────────────────────────────────────────────────────

    function noteCount() external view returns (uint256) {
        return _notes.length;
    }

    function getNote(uint256 noteId)
        external
        view
        returns (address owner, uint256 activeFrom, uint256 exitEpoch, uint256 px, uint256 py)
    {
        Note storage n = _notes[noteId];
        return (n.owner, n.activeFrom, n.exitEpoch, n.px, n.py);
    }

    /// @notice Page through notes (for building rings).
    function getNotes(uint256 offset, uint256 limit)
        external
        view
        returns (
            address[] memory owners,
            uint256[] memory activeFrom,
            uint256[] memory exitEpoch,
            uint256[] memory px,
            uint256[] memory py
        )
    {
        uint256 total = _notes.length;
        uint256 end = offset + limit;
        if (end > total) end = total;
        uint256 len = offset < end ? end - offset : 0;
        owners = new address[](len);
        activeFrom = new uint256[](len);
        exitEpoch = new uint256[](len);
        px = new uint256[](len);
        py = new uint256[](len);
        for (uint256 i = 0; i < len; i++) {
            Note storage n = _notes[offset + i];
            owners[i] = n.owner;
            activeFrom[i] = n.activeFrom;
            exitEpoch[i] = n.exitEpoch;
            px[i] = n.px;
            py[i] = n.py;
        }
    }

    function notesOf(address owner) external view returns (uint256[] memory) {
        return _notesByOwner[owner];
    }

    function getEpoch(uint256 epoch)
        external
        view
        returns (
            uint256 revenue,
            uint256 perNote,
            uint256 eligibleNotes,
            uint256 claims,
            uint256 claimed,
            uint256 closedAt,
            uint256 hx,
            uint256 hy
        )
    {
        EpochInfo storage e = _epochs[epoch];
        return (e.revenue, e.perNote, e.eligibleNotes, e.claims, e.claimed, e.closedAt, e.hx, e.hy);
    }

    /// @notice One-call status for the UI.
    function vaultStatus()
        external
        view
        returns (
            uint256 epoch,
            uint256 nextCloseAt,
            uint256 earningNotes,
            uint256 waitingNotes,
            uint256 poolThisEpoch,
            uint256 claimableEpoch,
            uint256 sharePerNote,
            uint256 claimsMade
        )
    {
        epoch = currentEpoch;
        nextCloseAt = epochStartedAt + epochLength;
        earningNotes = activeNotes;
        waitingNotes = pendingNotes;
        poolThisEpoch = pendingRevenue + carryOver;
        claimableEpoch = epoch - 1;
        if (claimableEpoch > 0) {
            sharePerNote = _epochs[claimableEpoch].perNote;
            claimsMade = _epochs[claimableEpoch].claims;
        }
    }

    function isKeyImageUsed(uint256 ix, uint256 iy) external view returns (bool) {
        return keyImageUsed[keccak256(abi.encodePacked(ix, iy))];
    }

    /// @dev Reserved storage for future upgrades.
    uint256[27] private __gap;
}
