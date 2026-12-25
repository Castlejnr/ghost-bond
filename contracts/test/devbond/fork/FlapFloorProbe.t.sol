// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// Standalone probe of the Flap Pool Launch Portal's creation floor on BNB Smart Chain Testnet.
// Needs only forge-std. Spends nothing: it runs on a local fork of the live chain.
//
//   forge init floor-probe && cd floor-probe && cp <this file> test/
//   BSC_TESTNET_RPC_URL=https://bsc-testnet-dataseed.bnbchain.org \
//     forge test --match-contract FlapFloorProbe -vv
//
// It makes a plain direct launch (no vault, tax burned) from a tiny contract, as any caller can on testnet,
// and finds the smallest native-tBNB pool quote the Portal accepts, for 100% and 50% of supply in the pool.
// Below that it prints the Portal's exact revert data.

import {Test} from "forge-std/Test.sol";

interface IERC20Min {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

struct FeeConfig {
    uint8 feeType; // 1 = DEFLATION
    uint16 bps;
    bytes configData;
}

struct CreateTaxTokenParams {
    string name;
    string symbol;
    string meta;
    uint256 totalSupply;
    bytes32 salt;
    address quoteToken;
    uint8 dexId;
    uint256 poolQuote;
    uint256 poolToken;
    uint16 buyTaxRate;
    uint16 sellTaxRate;
    uint32 taxDuration;
    uint32 antiFarmerDuration;
    FeeConfig[] feeConfigs;
    uint8 antiSniperMode;
    uint32 exemptWindow;
    address[] exemptAddrs;
    uint256 creatorBuyQuote;
    bytes32 extensionID;
    bytes extensionData;
    address commissionReceiver;
}

struct Distribution {
    uint8 target; // 0 NONE, 1 EXPLICIT
    address strategy;
    uint128 amount;
    bytes configData;
}

struct CreatorBuyParams {
    uint256 minOutputAmount;
    bytes permitData;
}

interface IPortalMin {
    function SALT_LOCK_FEE() external view returns (uint256);
    function featureFlags() external view returns (uint256);
    function lockSalt(bytes32 salt, uint8 kind) external payable;
    function launchTaxTokenV2(CreateTaxTokenParams calldata p, Distribution calldata d, CreatorBuyParams calldata c)
        external
        payable
        returns (address token, address pool);
}

/// @dev Locks its own salt and launches; when the pool holds less than the whole supply it takes the rest as the
///      distribution strategy, which the Portal requires.
contract ProbeLauncher {
    IPortalMin constant PORTAL = IPortalMin(0x000042108465206185A077Edc3F3fd2b49060000);

    function launch(bytes32 salt, uint256 supply, uint256 poolToken, uint256 poolQuote) external payable {
        PORTAL.lockSalt{value: PORTAL.SALT_LOCK_FEE()}(salt, 0);
        CreateTaxTokenParams memory p;
        p.name = "Floor Probe";
        p.symbol = "PROBE";
        p.meta = "";
        p.totalSupply = supply;
        p.salt = salt;
        p.poolQuote = poolQuote;
        p.poolToken = poolToken;
        p.buyTaxRate = 300;
        p.sellTaxRate = 500;
        p.taxDuration = 30 days;
        p.antiFarmerDuration = 1 days;
        p.feeConfigs = new FeeConfig[](1);
        p.feeConfigs[0] = FeeConfig({feeType: 1, bps: 10_000, configData: ""});
        p.exemptAddrs = new address[](0);
        Distribution memory d;
        if (poolToken < supply) d = Distribution({target: 1, strategy: address(this), amount: uint128(supply - poolToken), configData: ""});
        PORTAL.launchTaxTokenV2{value: poolQuote}(p, d, CreatorBuyParams({minOutputAmount: 0, permitData: ""}));
    }

    function initializeDistribution(address token, uint256 amount, bytes calldata, bytes32) external {
        require(msg.sender == address(PORTAL), "portal only");
        IERC20Min(token).transferFrom(msg.sender, address(this), amount);
    }

    receive() external payable {}
}

contract FlapFloorProbe is Test {
    address constant PORTAL = 0x000042108465206185A077Edc3F3fd2b49060000;
    address constant TOKEN_IMPL = 0x7777c57ff7dc441c1715b2e36fa581c48B782222;
    uint256 constant SUPPLY = 1_000_000 ether;
    uint256 nonce;

    function setUp() public {
        string memory rpc = vm.envOr("BSC_TESTNET_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc);
        require(block.chainid == 97, "not BSC Testnet");
    }

    function test_probeFloor() public {
        emit log_named_address("Portal", PORTAL);
        emit log_named_uint("block", block.number);
        emit log_named_uint("creation paused (featureFlags bit 0)", IPortalMin(PORTAL).featureFlags() & 1);
        emit log_named_decimal_uint("SALT_LOCK_FEE (tBNB)", IPortalMin(PORTAL).SALT_LOCK_FEE(), 18);
        _probe(SUPPLY); // 100% of supply in the pool
        _probe(SUPPLY / 2); // 50% of supply in the pool (what our launch uses)
    }

    function _probe(uint256 poolToken) internal {
        emit log_named_uint("pool share of supply (bps)", poolToken * 10_000 / SUPPLY);
        uint256 lo = 0;
        uint256 hi = 3 ether;
        bytes memory refused;
        while (hi - lo > 0.01 ether) {
            uint256 mid = (lo + hi) / 2;
            (bool ok, bytes memory ret) = _try(poolToken, mid);
            if (ok) hi = mid;
            else (lo, refused) = (mid, ret);
        }
        emit log_named_decimal_uint("  smallest poolQuote accepted (tBNB, within 0.01)", hi, 18);
        emit log_named_decimal_uint("  poolQuote refused (tBNB)", lo, 18);
        emit log_named_bytes("  revert data when refused", refused);
    }

    function _try(uint256 poolToken, uint256 quote) internal returns (bool ok, bytes memory ret) {
        uint256 snap = vm.snapshot();
        ProbeLauncher l = new ProbeLauncher();
        bytes32 salt = _mineSalt();
        vm.deal(address(this), quote + 1 ether);
        (ok, ret) = address(l).call{value: quote + IPortalMin(PORTAL).SALT_LOCK_FEE()}(
            abi.encodeCall(ProbeLauncher.launch, (salt, SUPPLY, poolToken, quote))
        );
        vm.revertTo(snap);
    }

    /// @dev The Portal requires the token address (an EIP-1167 clone of TOKEN_IMPL, CREATE2 from the Portal) to end in 0x7777.
    function _mineSalt() internal returns (bytes32 salt) {
        bytes32 codeHash = keccak256(
            abi.encodePacked(hex"3d602d80600a3d3981f3363d3d373d3d3d363d73", TOKEN_IMPL, hex"5af43d82803e903d91602b57fd5bf3")
        );
        uint256 i = ++nonce << 128;
        address portal = PORTAL;
        uint256 found;
        assembly {
            let ptr := mload(0x40) // scratch: 0xff ++ portal ++ salt ++ codeHash (85 bytes), reused every try
            mstore8(ptr, 0xff)
            mstore(add(ptr, 0x01), shl(96, portal))
            mstore(add(ptr, 0x35), codeHash)
            for {} 1 { i := add(i, 1) } {
                mstore(add(ptr, 0x15), i)
                if eq(and(keccak256(ptr, 0x55), 0xffff), 0x7777) {
                    found := i
                    break
                }
            }
        }
        nonce = found;
        salt = bytes32(found);
    }
}
