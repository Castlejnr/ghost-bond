// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IPortalTypes} from "src/flap/IPortal.sol";
import {Distribution, DistributionTarget} from "src/flap/Distribution.sol";
import {IStrategy} from "src/flap/IStrategy.sol";
import {ILauncherFactory} from "src/flap/ILauncher.sol";
import {ERC20} from "solady/tokens/ERC20.sol";
import {EIP712} from "solady/utils/EIP712.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";
import {IXGeneralVerifier} from "src/devbond/interfaces/IBondInterfaces.sol";

contract MockToken is ERC20 {
    string internal _n;
    string internal _s;

    constructor(string memory n, string memory s, uint256 supply, address to) {
        _n = n;
        _s = s;
        _mint(to, supply);
    }

    function name() public view override returns (string memory) {
        return _n;
    }

    function symbol() public view override returns (string memory) {
        return _s;
    }
}

contract MockVault {
    uint256 public received;

    receive() external payable {
        received += msg.value;
    }
}

/// @notice Minimal stand-in for the Direct Launch Portal: enough to drive a Launcher end to end locally.
///         The real Portal is exercised by the BSC Testnet fork test in CI.
contract MockPortal {
    uint256 public constant SALT_LOCK_FEE = 0.001 ether;
    mapping(bytes32 => address) public saltLocker;
    mapping(address => bool) public launched;
    mapping(address => address) public vaultOf;
    IPortalTypes.CreateTaxTokenParams internal lastParams;
    uint256 public lastFeeBps;
    uint8 public lastFeeType;
    bytes public lastFeeConfig;
    uint256 public lastFeeCount;
    uint8 public lastFee2Type;
    uint256 public lastFee2Bps;
    bytes public lastFee2Config;

    function lockSalt(bytes32 salt, uint8) external payable {
        require(msg.value == SALT_LOCK_FEE, "fee");
        require(saltLocker[salt] == address(0), "locked");
        saltLocker[salt] = msg.sender;
    }

    function newLauncher(address factory, bytes calldata data) external payable returns (address) {
        return ILauncherFactory(factory).newLauncher{value: msg.value}(msg.sender, data);
    }

    function launchTaxTokenV2(
        IPortalTypes.CreateTaxTokenParams calldata p,
        Distribution calldata d,
        IPortalTypes.CreatorBuyParams calldata
    ) external payable returns (address token, address pool) {
        require(saltLocker[p.salt] == msg.sender, "salt");
        require(!launched[msg.sender], "once");
        require(msg.value == p.poolQuote + p.creatorBuyQuote, "value");
        require(p.feeConfigs.length >= 1, "fees");
        uint256 sum;
        for (uint256 i; i < p.feeConfigs.length; i++) {
            sum += p.feeConfigs[i].bps;
        }
        require(sum == 10_000, "bps");
        lastFeeBps = p.feeConfigs[0].bps;
        lastFeeType = uint8(p.feeConfigs[0].feeType);
        lastFeeConfig = p.feeConfigs[0].configData;
        lastFeeCount = p.feeConfigs.length;
        if (p.feeConfigs.length > 1) {
            lastFee2Type = uint8(p.feeConfigs[1].feeType);
            lastFee2Bps = p.feeConfigs[1].bps;
            lastFee2Config = p.feeConfigs[1].configData;
        }
        launched[msg.sender] = true;
        MockToken t = new MockToken(p.name, p.symbol, p.totalSupply, address(this));
        token = address(t);
        pool = address(uint160(uint256(keccak256(abi.encode(token, "pool")))));
        t.transfer(pool, p.poolToken);
        vaultOf[token] = address(new MockVault());
        if (d.target == DistributionTarget.EXPLICIT) {
            t.approve(d.strategy, d.amount);
            IStrategy(d.strategy).initializeDistribution(token, d.amount, d.configData, bytes32(0));
            require(t.allowance(address(this), d.strategy) == 0, "allowance");
        }
    }

    function getLaunchVault(address token) external view returns (address vault, address vaultFactory) {
        return (vaultOf[token], address(0));
    }
}

/// @notice Behaves like Flap's XGeneralVerifier: EIP-712 over XGeneralProof, one oracle key.
///         Etched at the real testnet address in tests so its domain matches the CLI's test vector.
contract MockXVerifier is EIP712 {
    address public immutable oracleKey;
    bytes32 internal constant TYPEHASH =
        keccak256("XGeneralProof(uint128 tweetId,string xHandle,uint128 xId,string substring)");

    constructor(address oracle) {
        oracleKey = oracle;
    }

    function _domainNameAndVersion() internal pure override returns (string memory, string memory) {
        return ("XGeneralVerifier", "1");
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparator();
    }

    function verify(IXGeneralVerifier.XGeneralProof calldata p, bytes calldata sig) external view returns (bool) {
        bytes memory h = bytes(p.xHandle);
        for (uint256 i; i < h.length; i++) {
            if (h[i] >= 0x41 && h[i] <= 0x5a) return false;
        }
        bytes32 s = keccak256(
            abi.encode(TYPEHASH, p.tweetId, keccak256(bytes(p.xHandle)), p.xId, keccak256(bytes(p.substring)))
        );
        return ECDSA.tryRecoverCalldata(_hashTypedData(s), sig) == oracleKey;
    }
}

/// @notice Stands in for the UltraHonk verifier: accepts proof "ok" for exactly the expected public inputs.
contract MockBondVerifier {
    bytes32[] public expected;

    function setExpected(bytes32[] calldata pi) external {
        expected = pi;
    }

    function verify(bytes calldata proof, bytes32[] calldata pi) external view returns (bool) {
        if (keccak256(proof) != keccak256("ok") || pi.length != expected.length) return false;
        for (uint256 i; i < pi.length; i++) {
            if (pi[i] != expected[i]) return false;
        }
        return true;
    }
}

contract MockTrigger {
    uint256 public fee = 0.0002 ether;
    uint256 public nextId = 1;
    mapping(uint256 => address) public requester;
    mapping(uint256 => uint64) public after_;

    function getFee() external view returns (uint256) {
        return fee;
    }

    function requestTrigger(uint64 executeAfter) external payable returns (uint256 id) {
        require(msg.value >= fee, "fee");
        id = nextId++;
        requester[id] = msg.sender;
        after_[id] = executeAfter;
    }

    function fire(uint256 id) external {
        require(block.timestamp >= after_[id], "early");
        (bool ok,) = requester[id].call(abi.encodeWithSignature("trigger(uint256)", id));
        require(ok, "callback");
    }
}
