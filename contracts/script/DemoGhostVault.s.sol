// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {GhostDividendsCore} from "src/GhostDividendsCore.sol";
import {GhostDividendsPoolFactory, GhostDividendsPoolVault} from "src/GhostDividendsPoolLaunch.sol";
import {ERC20} from "@openzeppelin/token/ERC20/ERC20.sol";
import {LibClone} from "solady/utils/LibClone.sol";
import {Strings} from "@openzeppelin/utils/Strings.sol";

contract GhostDemoToken is ERC20 {
    constructor(address to) ERC20("Ghost Demo", "GHOSTD") {
        _mint(to, 1_000_000_000e18);
    }
}

/// @notice End-to-end testnet demo of the Ghost Dividends vault, one step per run.
///         Uses the factory's own beacon, so the vault runs the exact code a Flap
///         Pool Launch token gets; only the token is a plain ERC20 stand-in until the
///         joint launch. Demo holders are derived from the operator key.
///
///   STEP=setup  FACTORY=0x..           token + vault, 4 holders shield 2 notes each
///   STEP=pay    VAULT=0x.. AMOUNT=wei  send BNB into the vault, like tax
///   STEP=close  VAULT=0x..             close the epoch once due
///   STEP=claim  VAULT=0x.. HOLDER=i NOTE=j   ghost-claim to a fresh wallet, relayed by the operator
contract DemoGhostVault is Script {
    using Strings for uint256;
    using Strings for address;

    uint256 constant HOLDERS = 4;
    uint256 constant NOTES_EACH = 2;
    uint256 constant NOTE = 1_000_000e18;
    uint256 constant RELAY_FEE = 0.0001 ether;

    function run() external {
        string memory step = vm.envString("STEP");
        if (_eq(step, "setup")) return _setup();
        if (_eq(step, "pay")) return _pay();
        if (_eq(step, "close")) return _close();
        if (_eq(step, "claim")) return _claim();
        if (_eq(step, "status")) return _status();
        revert("unknown STEP");
    }

    function _opKey() internal view returns (uint256) {
        return vm.envUint("OPERATOR_KEY");
    }

    function _holderKey(uint256 i) internal view returns (uint256) {
        return uint256(keccak256(abi.encode(_opKey(), "ghost-demo-holder", i))) % (type(uint256).max / 2) + 1;
    }

    function _master(uint256 i) internal view returns (bytes32) {
        return keccak256(abi.encode(_opKey(), "ghost-demo-master", i));
    }

    function _fresh(uint256 i, uint256 j, uint256 epoch) internal view returns (address) {
        return vm.addr(uint256(keccak256(abi.encode(_opKey(), "ghost-demo-fresh", i, j, epoch))) % (type(uint256).max / 2) + 1);
    }

    function _setup() internal {
        GhostDividendsPoolFactory factory = GhostDividendsPoolFactory(vm.envAddress("FACTORY"));
        address op = vm.addr(_opKey());

        vm.startBroadcast(_opKey());
        GhostDemoToken token = new GhostDemoToken(op);
        address vault = LibClone.deployERC1967BeaconProxy(factory.beacon());
        GhostDividendsPoolVault(payable(vault)).initialize(address(token), NOTE, vm.envOr("EPOCH", uint256(600)), factory.triggerService(), 0, address(0));
        for (uint256 i = 0; i < HOLDERS; i++) {
            address h = vm.addr(_holderKey(i));
            token.transfer(h, NOTE * NOTES_EACH);
            (bool ok,) = h.call{value: 0.004 ether}("");
            require(ok, "fund holder");
        }
        vm.stopBroadcast();

        for (uint256 i = 0; i < HOLDERS; i++) {
            uint256[] memory keys = _pubkeys(vault, _master(i), 0, NOTES_EACH);
            vm.startBroadcast(_holderKey(i));
            token.approve(vault, NOTE * NOTES_EACH);
            GhostDividendsCore(payable(vault)).shield(keys);
            vm.stopBroadcast();
        }
        console.log("Demo token:", address(token));
        console.log("Ghost vault:", vault);
        console.log("Holders:", HOLDERS);
        console.log("Notes shielded:", HOLDERS * NOTES_EACH);
    }

    function _pay() internal {
        address vault = vm.envAddress("VAULT");
        uint256 amount = vm.envUint("AMOUNT");
        vm.startBroadcast(_opKey());
        (bool ok,) = vault.call{value: amount}("");
        require(ok, "pay");
        vm.stopBroadcast();
        console.log("Paid into vault (wei):", amount);
    }

    function _close() internal {
        GhostDividendsCore v = GhostDividendsCore(payable(vm.envAddress("VAULT")));
        vm.startBroadcast(_opKey());
        v.closeEpoch();
        vm.stopBroadcast();
        uint256 closed = v.currentEpoch() - 1;
        (uint256 revenue, uint256 perNote, uint256 eligible,,,,,) = v.getEpoch(closed);
        console.log("Closed epoch:", closed);
        console.log("Revenue (wei):", revenue);
        console.log("Eligible notes:", eligible);
        console.log("Share per note (wei):", perNote);
    }

    function _claim() internal {
        GhostDividendsCore v = GhostDividendsCore(payable(vm.envAddress("VAULT")));
        uint256 holder = vm.envUint("HOLDER");
        uint256 noteIdx = vm.envUint("NOTE");
        uint256 epoch = v.currentEpoch() - 1;

        // Ring: every note eligible in the epoch (up to 16).
        uint256 total = v.noteCount();
        uint256[] memory tmp = new uint256[](total);
        uint256 n;
        for (uint256 id = 0; id < total && n < 16; id++) {
            (, uint256 activeFrom, uint256 exitEpoch,,) = v.getNote(id);
            if (activeFrom <= epoch && exitEpoch > epoch) tmp[n++] = id;
        }
        uint256[] memory ring = new uint256[](n);
        for (uint256 k = 0; k < n; k++) {
            ring[k] = tmp[k];
        }
        uint256 myId = v.notesOf(vm.addr(_holderKey(holder)))[noteIdx];
        uint256 pos = type(uint256).max;
        for (uint256 k = 0; k < n; k++) {
            if (ring[k] == myId) pos = k;
        }
        require(pos != type(uint256).max, "note not eligible");

        address to = _fresh(holder, noteIdx, epoch);
        (uint256 c0, uint256[] memory s, uint256 ix, uint256 iy) =
            _sign(v, epoch, ring, pos, _master(holder), noteIdx, to, RELAY_FEE);

        vm.startBroadcast(_opKey()); // the operator relays; the holder's wallet never appears
        v.claim(epoch, ring, [ix, iy], c0, s, to, RELAY_FEE);
        vm.stopBroadcast();
        console.log("Claimed epoch:", epoch);
        console.log("Ring size:", n);
        console.log("Fresh payout wallet:", to);
        console.log("Paid to it (wei):", to.balance);
    }

    function _status() internal view {
        GhostDividendsCore v = GhostDividendsCore(payable(vm.envAddress("VAULT")));
        (uint256 epoch, uint256 nextCloseAt, uint256 earning, uint256 waiting, uint256 pool, uint256 claimable, uint256 share, uint256 claims) =
            v.vaultStatus();
        console.log("Epoch:", epoch);
        console.log("Next close at:", nextCloseAt);
        console.log("Block time:", block.timestamp);
        console.log("Notes earning:", earning);
        console.log("Notes waiting:", waiting);
        console.log("Pool this epoch (wei):", pool);
        console.log("Claimable epoch:", claimable);
        console.log("Share per note (wei):", share);
        console.log("Claims made:", claims);
        console.log("Total notes:", v.noteCount());
        console.log("Vault balance (wei):", address(v).balance);
        console.log("Total claimed (wei):", v.totalClaimed());
    }

    // ── ffi helpers (sdk/cli.ts) ──────────────────────────────────────────────

    function _node(string[] memory args) internal returns (bytes memory) {
        string[] memory cmd = new string[](args.length + 4);
        cmd[0] = "node";
        cmd[1] = "--experimental-strip-types";
        cmd[2] = "--no-warnings";
        cmd[3] = "../sdk/cli.ts";
        for (uint256 i = 0; i < args.length; i++) {
            cmd[i + 4] = args[i];
        }
        return vm.ffi(cmd);
    }

    function _pubkeys(address vault, bytes32 master, uint256 start, uint256 count) internal returns (uint256[] memory) {
        string[] memory a = new string[](5);
        a[0] = "pubkeys";
        a[1] = vm.toString(master);
        a[2] = vault.toHexString();
        a[3] = start.toString();
        a[4] = count.toString();
        return abi.decode(_node(a), (uint256[]));
    }

    function _csv(uint256[] memory xs) internal pure returns (string memory out) {
        for (uint256 i = 0; i < xs.length; i++) {
            out = string.concat(out, i == 0 ? "" : ",", xs[i].toString());
        }
    }

    function _sign(
        GhostDividendsCore v,
        uint256 epoch,
        uint256[] memory ring,
        uint256 pos,
        bytes32 master,
        uint256 noteIndex,
        address recipient,
        uint256 fee
    ) internal returns (uint256 c0, uint256[] memory s, uint256 ix, uint256 iy) {
        uint256[] memory pubs = new uint256[](ring.length * 2);
        for (uint256 i = 0; i < ring.length; i++) {
            (,,, uint256 px, uint256 py) = v.getNote(ring[i]);
            pubs[2 * i] = px;
            pubs[2 * i + 1] = py;
        }
        (,,,,,, uint256 hx, uint256 hy) = v.getEpoch(epoch);
        string[] memory a = new string[](13);
        a[0] = "sign";
        a[1] = block.chainid.toString();
        a[2] = address(v).toHexString();
        a[3] = epoch.toString();
        a[4] = recipient.toHexString();
        a[5] = fee.toString();
        a[6] = vm.toString(master);
        a[7] = noteIndex.toString();
        a[8] = hx.toString();
        a[9] = hy.toString();
        a[10] = pos.toString();
        a[11] = _csv(ring);
        a[12] = _csv(pubs);
        return abi.decode(_node(a), (uint256, uint256[], uint256, uint256));
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
