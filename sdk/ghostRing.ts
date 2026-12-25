// Ghost Dividends ring signer — plain BigInt arithmetic over BN254 G1, no WASM, no workers.
// Mirrors contracts/src/GhostRing.sol and the message layout in GhostDividendsVault.
// Only `viem` is imported (allowed inside Flap Vault UI packages).
import { encodeAbiParameters, encodePacked, keccak256, type Address, type Hex } from "viem";

export const P = 21888242871839275222246405745257275088696311157297823662689037894645226208583n;
export const N = 21888242871839275222246405745257275088548364400416034343698204186575808495617n;
export const G: Point = { x: 1n, y: 2n };

export type Point = { x: bigint; y: bigint }; // (0,0) = point at infinity, as the precompiles encode it
export type RingSignature = { c0: bigint; s: bigint[]; keyImage: Point };

const INF: Point = { x: 0n, y: 0n };
const isInf = (p: Point) => p.x === 0n && p.y === 0n;
const mod = (a: bigint, m: bigint) => {
  const r = a % m;
  return r >= 0n ? r : r + m;
};

function powMod(base: bigint, e: bigint, m: bigint): bigint {
  let r = 1n;
  let b = mod(base, m);
  let x = e;
  while (x > 0n) {
    if (x & 1n) r = (r * b) % m;
    b = (b * b) % m;
    x >>= 1n;
  }
  return r;
}

function inv(a: bigint, m: bigint): bigint {
  let [oldR, r] = [mod(a, m), m];
  let [oldS, s] = [1n, 0n];
  while (r !== 0n) {
    const q = oldR / r;
    [oldR, r] = [r, oldR - q * r];
    [oldS, s] = [s, oldS - q * s];
  }
  return mod(oldS, m);
}

// Jacobian coordinates for fast scalar multiplication.
type Jac = { X: bigint; Y: bigint; Z: bigint };
const JINF: Jac = { X: 1n, Y: 1n, Z: 0n };
const toJac = (p: Point): Jac => (isInf(p) ? JINF : { X: p.x, Y: p.y, Z: 1n });
function fromJac(j: Jac): Point {
  if (j.Z === 0n) return INF;
  const zi = inv(j.Z, P);
  const zi2 = (zi * zi) % P;
  return { x: (j.X * zi2) % P, y: (j.Y * zi2 * zi) % P };
}
function jDouble(p: Jac): Jac {
  if (p.Z === 0n || p.Y === 0n) return JINF;
  const A = (p.X * p.X) % P;
  const B = (p.Y * p.Y) % P;
  const C = (B * B) % P;
  const D = mod(2n * (mod((p.X + B) * (p.X + B), P) - A - C), P);
  const E = (3n * A) % P;
  const F = (E * E) % P;
  const X3 = mod(F - 2n * D, P);
  const Y3 = mod(E * (D - X3) - 8n * C, P);
  const Z3 = (2n * p.Y * p.Z) % P;
  return { X: X3, Y: Y3, Z: Z3 };
}
function jAdd(p: Jac, q: Jac): Jac {
  if (p.Z === 0n) return q;
  if (q.Z === 0n) return p;
  const Z1Z1 = (p.Z * p.Z) % P;
  const Z2Z2 = (q.Z * q.Z) % P;
  const U1 = (p.X * Z2Z2) % P;
  const U2 = (q.X * Z1Z1) % P;
  const S1 = (p.Y * q.Z * Z2Z2) % P;
  const S2 = (q.Y * p.Z * Z1Z1) % P;
  if (U1 === U2) return S1 === S2 ? jDouble(p) : JINF;
  const H = mod(U2 - U1, P);
  const I = (4n * H * H) % P;
  const J = (H * I) % P;
  const r = mod(2n * (S2 - S1), P);
  const V = (U1 * I) % P;
  const X3 = mod(r * r - J - 2n * V, P);
  const Y3 = mod(r * (V - X3) - 2n * S1 * J, P);
  const Z3 = mod((mod((p.Z + q.Z) * (p.Z + q.Z), P) - Z1Z1 - Z2Z2) * H, P);
  return { X: X3, Y: Y3, Z: Z3 };
}
function jMul(p: Jac, k: bigint): Jac {
  let r = JINF;
  let a = p;
  let e = mod(k, N);
  while (e > 0n) {
    if (e & 1n) r = jAdd(r, a);
    a = jDouble(a);
    e >>= 1n;
  }
  return r;
}

export const mul = (p: Point, k: bigint): Point => fromJac(jMul(toJac(p), k));
export const add = (a: Point, b: Point): Point => fromJac(jAdd(toJac(a), toJac(b)));
/** s·A + c·B with one inversion. */
const mulAdd = (a: Point, s: bigint, b: Point, c: bigint): Point => fromJac(jAdd(jMul(toJac(a), s), jMul(toJac(b), c)));

export function isOnCurve(p: Point): boolean {
  if (isInf(p) || p.x >= P || p.y >= P) return false;
  return (p.y * p.y) % P === mod(p.x * p.x * p.x + 3n, P);
}

/** Same try-and-increment procedure as GhostRing.hashToCurve. */
export function hashToCurve(seed: Hex): Point {
  for (let ctr = 0n; ctr < 256n; ctr++) {
    const x = BigInt(keccak256(encodePacked(["bytes32", "uint256"], [seed, ctr]))) % P;
    const rhs = mod(x * x * x + 3n, P);
    let y = powMod(rhs, (P + 1n) / 4n, P);
    if ((y * y) % P === rhs) {
      if (y > P - y) y = P - y;
      return { x, y };
    }
  }
  throw new Error("hashToCurve failed");
}

const H_DOMAIN = keccak256(new TextEncoder().encode("GhostDividends.H.v1"));
const CLAIM_DOMAIN = keccak256(new TextEncoder().encode("GhostDividends.claim.v1"));
const KEY_DOMAIN = keccak256(new TextEncoder().encode("GhostDividends.key.v1"));
const NONCE_DOMAIN = keccak256(new TextEncoder().encode("GhostDividends.nonce.v1"));

/** Per-epoch base point H_e (the vault also stores it in getEpoch()). */
export function epochBase(chainId: bigint, vault: Address, epoch: bigint): Point {
  const seed = keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint256" }, { type: "address" }, { type: "uint256" }],
      [H_DOMAIN, chainId, vault, epoch],
    ),
  );
  return hashToCurve(seed);
}

/** Message a claim commits to; equals GhostDividendsVault.claimMessage. */
export function claimMessage(
  chainId: bigint,
  vault: Address,
  epoch: bigint,
  ring: bigint[],
  recipient: Address,
  fee: bigint,
): Hex {
  const ringHash = keccak256(encodePacked(ring.map(() => "uint256" as const), ring));
  return keccak256(
    encodeAbiParameters(
      [
        { type: "bytes32" },
        { type: "uint256" },
        { type: "address" },
        { type: "uint256" },
        { type: "bytes32" },
        { type: "address" },
        { type: "uint256" },
      ],
      [CLAIM_DOMAIN, chainId, vault, epoch, ringHash, recipient, fee],
    ),
  );
}

/** Ghost secret for the owner's `index`-th note in `vault`, from one backed-up master secret. */
export function noteSecret(master: Hex, vault: Address, index: bigint): bigint {
  for (let ctr = 0n; ; ctr++) {
    const x =
      BigInt(
        keccak256(
          encodeAbiParameters(
            [{ type: "bytes32" }, { type: "bytes32" }, { type: "address" }, { type: "uint256" }, { type: "uint256" }],
            [KEY_DOMAIN, master, vault, index, ctr],
          ),
        ),
      ) % N;
    if (x !== 0n) return x;
  }
}

export const publicKey = (x: bigint): Point => mul(G, x);

function challenge(m: Hex, I: Point, L: Point, R: Point): bigint {
  // Strong Fiat–Shamir: the key image I is hashed into every challenge (see GhostRing._challenge).
  return (
    BigInt(
      keccak256(
        encodePacked(["bytes32", "uint256", "uint256", "uint256", "uint256", "uint256", "uint256"], [m, I.x, I.y, L.x, L.y, R.x, R.y]),
      ),
    ) % N
  );
}

function nonce(x: bigint, m: Hex, tag: bigint): bigint {
  const v =
    BigInt(
      keccak256(
        encodeAbiParameters(
          [{ type: "bytes32" }, { type: "uint256" }, { type: "bytes32" }, { type: "uint256" }],
          [NONCE_DOMAIN, x, m, tag],
        ),
      ),
    ) % N;
  return v === 0n ? 1n : v;
}

/** Key image I = x·H_e — the per-epoch nullifier. */
export const keyImage = (x: bigint, H: Point): Point => mul(H, x);

/**
 * Sign `m` with secret `x` hidden among `ring` public keys. `ring[pi]` must equal x·G.
 * Nonces are derived deterministically from (x, m), so no RNG is needed.
 */
export function signRing(m: Hex, ring: Point[], pi: number, x: bigint, H: Point): RingSignature {
  const n = ring.length;
  if (pi < 0 || pi >= n) throw new Error("signer index out of range");
  const Pk = mul(G, x);
  if (Pk.x !== ring[pi].x || Pk.y !== ring[pi].y) throw new Error("secret does not match ring member");
  const I = mul(H, x);
  const c: bigint[] = new Array(n);
  const s: bigint[] = new Array(n);
  const alpha = nonce(x, m, BigInt(n));
  c[(pi + 1) % n] = challenge(m, I, mul(G, alpha), mul(H, alpha));
  for (let k = 1; k < n; k++) {
    const i = (pi + k) % n;
    s[i] = nonce(x, m, BigInt(i) + 1000n);
    const L = mulAdd(G, s[i], ring[i], c[i]);
    const R = mulAdd(H, s[i], I, c[i]);
    c[(i + 1) % n] = challenge(m, I, L, R);
  }
  s[pi] = mod(alpha - c[pi] * x, N);
  return { c0: c[0], s, keyImage: I };
}

/** Off-chain verification, identical to GhostRing.verify. */
export function verifyRing(m: Hex, ring: Point[], H: Point, sig: RingSignature): boolean {
  if (!isOnCurve(sig.keyImage) || sig.s.length !== ring.length || sig.c0 >= N) return false;
  let c = sig.c0;
  for (let i = 0; i < ring.length; i++) {
    const L = mulAdd(G, sig.s[i], ring[i], c);
    const R = mulAdd(H, sig.s[i], sig.keyImage, c);
    c = challenge(m, sig.keyImage, L, R);
  }
  return c === sig.c0;
}
