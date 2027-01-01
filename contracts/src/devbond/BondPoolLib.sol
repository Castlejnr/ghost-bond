// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

/// @notice The V2 pool a Flap Pool Launch seeds (LP burned). Only what the bond needs.
interface IV2PairLite {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function price0CumulativeLast() external view returns (uint256);
    function price1CumulativeLast() external view returns (uint256);
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IWBNBLite {
    function deposit() external payable;
    function withdraw(uint256 amount) external;
}

interface IERC20BalanceLite {
    function balanceOf(address account) external view returns (uint256);
}

/// @title BondPoolLib
/// @notice Buys and sells the launch token straight on its V2 pool, and reads the pool's time-weighted price.
///         Works with a taxed token: amounts are measured by balance changes, never assumed, and the output is
///         worked out with a 0.3% pool fee, which a 0.25% pool also accepts.
library BondPoolLib {
    using SafeTransferLib for address;

    error SlippageExceeded();
    error EmptyPool();

    struct Pool {
        address pair;
        address token;
        address wbnb;
        bool tokenIs0;
    }

    function load(address pair, address token) internal view returns (Pool memory p) {
        address t0 = IV2PairLite(pair).token0();
        p.pair = pair;
        p.token = token;
        p.tokenIs0 = t0 == token;
        p.wbnb = p.tokenIs0 ? IV2PairLite(pair).token1() : t0;
    }

    function _reserves(Pool memory p) private view returns (uint256 rToken, uint256 rBnb) {
        (uint112 r0, uint112 r1,) = IV2PairLite(p.pair).getReserves();
        (rToken, rBnb) = p.tokenIs0 ? (uint256(r0), uint256(r1)) : (uint256(r1), uint256(r0));
        if (rToken == 0 || rBnb == 0) revert EmptyPool();
    }

    function _out(uint256 amountIn, uint256 rIn, uint256 rOut) private pure returns (uint256) {
        uint256 inWithFee = amountIn * 997;
        return (inWithFee * rOut) / (rIn * 1000 + inWithFee);
    }

    /// @notice Spend `bnb` on the token. Returns the tokens that actually arrived (after any buy tax).
    function buy(Pool memory p, uint256 bnb, uint256 minTokens) internal returns (uint256 received) {
        IWBNBLite(p.wbnb).deposit{value: bnb}();
        p.wbnb.safeTransfer(p.pair, bnb);
        (uint256 rToken, uint256 rBnb) = _reserves(p);
        uint256 out = _out(bnb, rBnb, rToken);
        uint256 before = IERC20BalanceLite(p.token).balanceOf(address(this));
        if (p.tokenIs0) IV2PairLite(p.pair).swap(out, 0, address(this), "");
        else IV2PairLite(p.pair).swap(0, out, address(this), "");
        received = IERC20BalanceLite(p.token).balanceOf(address(this)) - before;
        if (received < minTokens) revert SlippageExceeded();
    }

    /// @notice Sell `amount` tokens for BNB (after any sell tax). The BNB arrives as native BNB.
    function sell(Pool memory p, uint256 amount, uint256 minBnb) internal returns (uint256 bnb) {
        if (amount == 0) return 0;
        p.token.safeTransfer(p.pair, amount);
        // Read the reserves after the transfer: a tax token may swap its own tax on the pool during it. What the
        // pool holds above its reserve is exactly what this sale put in, net of the sell tax.
        (uint256 rToken, uint256 rBnb) = _reserves(p);
        uint256 bal = IERC20BalanceLite(p.token).balanceOf(p.pair);
        uint256 inAmount = bal > rToken ? bal - rToken : 0;
        uint256 out = _out(inAmount, rToken, rBnb);
        if (out < minBnb) revert SlippageExceeded();
        if (p.tokenIs0) IV2PairLite(p.pair).swap(0, out, address(this), "");
        else IV2PairLite(p.pair).swap(out, 0, address(this), "");
        IWBNBLite(p.wbnb).withdraw(out);
        bnb = out;
    }

    /// @notice The pool's cumulative price of one token in WBNB (UQ112x112 x seconds), brought up to now.
    function cumulative(Pool memory p) internal view returns (uint256 cum) {
        (uint112 r0, uint112 r1, uint32 last) = IV2PairLite(p.pair).getReserves();
        cum = p.tokenIs0 ? IV2PairLite(p.pair).price0CumulativeLast() : IV2PairLite(p.pair).price1CumulativeLast();
        uint32 nowTs = uint32(block.timestamp);
        if (last != nowTs && r0 != 0 && r1 != 0) {
            unchecked {
                uint32 elapsed = nowTs - last;
                if (p.tokenIs0) cum += ((uint256(r1) << 112) / r0) * elapsed;
                else cum += ((uint256(r0) << 112) / r1) * elapsed;
            }
        }
    }
}
