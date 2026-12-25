// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

/// @title GhostRing
/// @notice Verifier for an event-linkable ring signature over the BN254 (alt_bn128) G1 group.
///
/// @dev  ── WHAT IT PROVES ──────────────────────────────────────────────────────
///
/// A ring signature is a non-interactive zero-knowledge proof (a Fiat–Shamir
/// sigma-protocol OR-proof, the same family Monero uses) of the statement:
///
///     "I know the secret key x of ONE of the public keys P_0 .. P_{n-1},
///      and the key image I was made with that same x:  I = x·H_e,  P_π = x·G."
///
/// The verifier learns nothing about which index π the signer holds.
///
/// `H_e` is a per-epoch base point (hash-to-curve of the vault address and the
/// epoch number). The key image `I = x·H_e` is the same every time one key signs
/// in the same epoch, so it acts as a nullifier and stops double claims, while
/// key images from different epochs cannot be linked to each other (DDH).
///
/// No trusted setup, no circuit, no WASM prover: signing is a few hundred lines of
/// plain BigInt arithmetic, and verification uses BNB Chain's ecAdd (0x06) and
/// ecMul (0x07) precompiles. Cost is linear in ring size, about 25k gas per member.
///
///  ── SIGNATURE ──────────────────────────────────────────────────────────────
///
///  sign:    α random;  c_{π+1} = Hc(m, αG, αH)
///           for i ≠ π:  s_i random;  c_{i+1} = Hc(m, s_i·G + c_i·P_i, s_i·H + c_i·I)
///           s_π = α − c_π·x  (mod n)
///  output:  (c_0, s_0..s_{n-1}, I)
///  verify:  recompute c_1..c_n from c_0 and accept iff c_n == c_0.
///
///  Hc(m, L, R) = keccak256(m ‖ Lx ‖ Ly ‖ Rx ‖ Ry) mod n
library GhostRing {
    /// @dev BN254 base field modulus.
    uint256 internal constant P = 21888242871839275222246405745257275088696311157297823662689037894645226208583;
    /// @dev BN254 group order.
    uint256 internal constant N = 21888242871839275222246405745257275088548364400416034343698204186575808495617;
    /// @dev Generator of G1.
    uint256 internal constant GX = 1;
    uint256 internal constant GY = 2;

    /// @notice Returns true when (x, y) is a valid non-infinity point on y² = x³ + 3.
    /// @dev    BN254 G1 has cofactor 1, so every curve point is in the prime-order group.
    function isOnCurve(uint256 x, uint256 y) internal pure returns (bool) {
        if (x >= P || y >= P) return false;
        if (x == 0 && y == 0) return false;
        uint256 lhs = mulmod(y, y, P);
        uint256 rhs = addmod(mulmod(mulmod(x, x, P), x, P), 3, P);
        return lhs == rhs;
    }

    function ecAdd(uint256 ax, uint256 ay, uint256 bx, uint256 by) internal view returns (uint256 x, uint256 y) {
        uint256[4] memory input = [ax, ay, bx, by];
        uint256[2] memory out;
        bool ok;
        assembly {
            ok := staticcall(gas(), 0x06, input, 0x80, out, 0x40)
        }
        require(ok, unicode"ecAdd failed / 椭圆曲线加法失败");
        return (out[0], out[1]);
    }

    function ecMul(uint256 px, uint256 py, uint256 s) internal view returns (uint256 x, uint256 y) {
        uint256[3] memory input = [px, py, s];
        uint256[2] memory out;
        bool ok;
        assembly {
            ok := staticcall(gas(), 0x07, input, 0x60, out, 0x40)
        }
        require(ok, unicode"ecMul failed / 椭圆曲线乘法失败");
        return (out[0], out[1]);
    }

    function _modExp(uint256 base, uint256 e, uint256 m) private view returns (uint256 r) {
        bytes memory input = abi.encodePacked(uint256(32), uint256(32), uint256(32), base, e, m);
        uint256[1] memory out;
        bool ok;
        assembly {
            ok := staticcall(gas(), 0x05, add(input, 0x20), mload(input), out, 0x20)
        }
        require(ok, unicode"modexp failed / 模幂运算失败");
        return out[0];
    }

    /// @notice Deterministic try-and-increment hash to a G1 point.
    /// @dev    x = keccak256(seed ‖ ctr) mod P; the first x with x³+3 a square wins.
    ///         Because P ≡ 3 (mod 4), sqrt(a) = a^((P+1)/4). The smaller of y and P−y
    ///         is returned so the result is canonical. The TypeScript signer uses the
    ///         identical procedure.
    function hashToCurve(bytes32 seed) internal view returns (uint256 x, uint256 y) {
        for (uint256 ctr = 0; ctr < 256; ctr++) {
            x = uint256(keccak256(abi.encodePacked(seed, ctr))) % P;
            uint256 rhs = addmod(mulmod(mulmod(x, x, P), x, P), 3, P);
            y = _modExp(rhs, (P + 1) / 4, P);
            if (mulmod(y, y, P) == rhs) {
                if (y > P - y) y = P - y;
                return (x, y);
            }
        }
        revert(unicode"hashToCurve failed / 哈希到曲线失败");
    }

    /// @dev Strong Fiat–Shamir: the key image is part of every challenge. Without it, a holder whose
    ///      ring has one member could pick their commitments first and then solve for a different
    ///      key image each time, claiming the same note again and again.
    function _challenge(bytes32 m, uint256 ix, uint256 iy, uint256 lx, uint256 ly, uint256 rx, uint256 ry)
        private
        pure
        returns (uint256)
    {
        return uint256(keccak256(abi.encodePacked(m, ix, iy, lx, ly, rx, ry))) % N;
    }

    /// @notice Verify a ring signature.
    /// @param m      32-byte message the signature is bound to.
    /// @param ringX  X coordinates of the ring public keys (already validated on-curve by the caller).
    /// @param ringY  Y coordinates of the ring public keys.
    /// @param hx     X of the per-epoch base point H.
    /// @param hy     Y of the per-epoch base point H.
    /// @param ix     X of the key image I.
    /// @param iy     Y of the key image I.
    /// @param c0     Starting challenge.
    /// @param s      Responses, one per ring member.
    function verify(
        bytes32 m,
        uint256[] memory ringX,
        uint256[] memory ringY,
        uint256 hx,
        uint256 hy,
        uint256 ix,
        uint256 iy,
        uint256 c0,
        uint256[] calldata s
    ) internal view returns (bool) {
        uint256 n = ringX.length;
        if (n == 0 || ringY.length != n || s.length != n) return false;
        if (c0 >= N) return false;
        if (!isOnCurve(ix, iy)) return false;

        uint256 c = c0;
        for (uint256 i = 0; i < n; i++) {
            uint256 si = s[i];
            if (si >= N) return false;
            // L = s·G + c·P_i
            (uint256 ax, uint256 ay) = ecMul(GX, GY, si);
            (uint256 bx, uint256 by) = ecMul(ringX[i], ringY[i], c);
            (uint256 lx, uint256 ly) = ecAdd(ax, ay, bx, by);
            // R = s·H + c·I
            (ax, ay) = ecMul(hx, hy, si);
            (bx, by) = ecMul(ix, iy, c);
            (uint256 rx, uint256 ry) = ecAdd(ax, ay, bx, by);
            c = _challenge(m, ix, iy, lx, ly, rx, ry);
        }
        return c == c0;
    }
}
