// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

/// @notice Poseidon2 (BN254, t = 4), as in Noir's poseidon library.
interface IPoseidon2Lite {
    function hash_2(uint256 x, uint256 y) external pure returns (uint256);
    function hash_3(uint256 x, uint256 y, uint256 z) external pure returns (uint256);
}

/// @title SealedBondBurnList
/// @notice Burn tags of X accounts that broke a Sealed Dev Bond, kept in an indexed Merkle tree (depth 10, Poseidon2).
///         A tag is the first 15 bytes of keccak256(xId ++ 0xb0): it names nobody, and it is the same for every
///         A bond proof shows, without naming its account, that its tag is not on the list.
///         so a bond proof can show, without naming its account, that the account is not on the list.
///         Without this, a dev who broke a bond could reuse the same X account with a new identity secret and
///         show up with a fresh "New" track record.
///
///         Leaves are (value, nextIndex, nextValue) and form a sorted linked list from the sentinel leaf
///         (0, 0, 0) at index 0; nextValue 0 means end of list. Non-membership of x is a leaf with
///         value < x < nextValue (or nextValue 0). Only the factory (its Launchers' early exits) can add accounts.
///         The list only grows, and the last 64 roots stay valid so a burn between proving and creating a
///         Launcher does not void a proof.
contract SealedBondBurnList {
    uint256 public constant DEPTH = 10;
    uint256 public constant CAPACITY = 1 << DEPTH;
    uint256 public constant ROOT_HISTORY = 64;

    struct Leaf {
        uint128 value;
        uint32 nextIndex;
        uint128 nextValue;
    }

    IPoseidon2Lite public immutable hasher;
    address public immutable deployer;
    address public factory;

    uint32 public count;
    uint256 public root;
    mapping(uint256 index => Leaf) public leaves;
    mapping(uint256 key => uint256 hash) internal _nodes; // key = level << 32 | index; 0 = empty subtree
    uint256[11] public zeros;
    uint256[64] public rootHistory;
    uint256 public rootCursor;
    mapping(uint256 root => bool) public isKnownRoot;

    event Burned(uint128 indexed tag, uint32 index, uint256 root);

    error NotFactory();
    error AlreadyBound();
    error Full();
    error BadLowLeaf();
    error ZeroValue();

    constructor(address hasher_) {
        hasher = IPoseidon2Lite(hasher_);
        deployer = msg.sender;
        for (uint256 l; l < DEPTH; l++) {
            zeros[l + 1] = hasher.hash_2(zeros[l], zeros[l]);
        }
        count = 1;
        _write(0); // sentinel (0, 0, 0)
        _pushRoot();
    }

    /// @notice One-time link to the factory whose Launchers may add accounts.
    function bind(address factory_) external {
        if (msg.sender != deployer || factory != address(0)) revert AlreadyBound();
        factory = factory_;
    }

    /// @notice Add a revealed account. `lowIndex` is the leaf just below `tag` (see `findLow`). Adding an account
    ///         already on the list is a no-op.
    function burn(uint128 tag, uint32 lowIndex) external returns (bool added) {
        if (msg.sender != factory) revert NotFactory();
        if (tag == 0) revert ZeroValue();
        if (lowIndex >= count) revert BadLowLeaf();
        Leaf memory low = leaves[lowIndex];
        if (low.value == tag) return false;
        if (!(low.value < tag && (low.nextValue == 0 || tag < low.nextValue))) revert BadLowLeaf();
        uint32 n = count;
        if (n >= CAPACITY) revert Full();
        count = n + 1;
        leaves[n] = Leaf({value: tag, nextIndex: low.nextIndex, nextValue: low.nextValue});
        leaves[lowIndex] = Leaf({value: low.value, nextIndex: n, nextValue: tag});
        _write(lowIndex);
        _write(n);
        _pushRoot();
        emit Burned(tag, n, root);
        return true;
    }

    function _node(uint256 level, uint256 index) internal view returns (uint256 h) {
        h = _nodes[(level << 32) | index];
        if (h == 0) h = zeros[level];
    }

    function _write(uint256 index) internal {
        Leaf memory lf = leaves[index];
        uint256 h = hasher.hash_3(lf.value, lf.nextIndex, lf.nextValue);
        _nodes[index] = h;
        uint256 i = index;
        for (uint256 l; l < DEPTH; l++) {
            uint256 sib = _node(l, i ^ 1);
            h = (i & 1) == 0 ? hasher.hash_2(h, sib) : hasher.hash_2(sib, h);
            i >>= 1;
            _nodes[((l + 1) << 32) | i] = h;
        }
        root = h;
    }

    function _pushRoot() internal {
        uint256 c = rootCursor;
        uint256 old = rootHistory[c % ROOT_HISTORY];
        if (old != 0) isKnownRoot[old] = false;
        rootHistory[c % ROOT_HISTORY] = root;
        isKnownRoot[root] = true;
        rootCursor = c + 1;
    }

    // ── views for the dev tool ───────────────────────────────────────────────

    /// @notice The leaf just below `tag`, and whether `tag` is already on the list.
    function findLow(uint128 tag) public view returns (uint32 index, bool listed) {
        uint32 i;
        while (true) {
            Leaf memory lf = leaves[i];
            if (lf.value == tag) return (i, true);
            if (lf.nextValue == 0 || tag < lf.nextValue) return (i, false);
            i = lf.nextIndex;
        }
    }

    /// @notice Everything the bond proof needs to show `tag` is not on the list, under the current root.
    function witness(uint128 tag)
        external
        view
        returns (bool listed, uint32 lowIndex, Leaf memory low, uint256[10] memory path, uint256 currentRoot)
    {
        (lowIndex, listed) = findLow(tag);
        low = leaves[lowIndex];
        uint256 i = lowIndex;
        for (uint256 l; l < DEPTH; l++) {
            path[l] = _node(l, i ^ 1);
            i >>= 1;
        }
        currentRoot = root;
    }
}
