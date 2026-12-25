// Cross-check of the Ghost Dividends ring signature against an independent reference.
//
// Our signer (ghostRing.ts) does its own BN254 arithmetic in plain BigInt, because Flap's UI
// template allows no crypto libraries. This script checks it against @noble/curves, a widely
// used, independently audited implementation of the same curve:
//   1. curve constants and generator match;
//   2. scalar multiplication and addition match on random inputs;
//   3. every hash-to-curve base point is a valid curve point;
//   4. an independent verifier, written here from the linkable ring signature equations on
//      noble's points, accepts every signature ours makes and rejects every tampered one;
//   5. key images link within a round and differ across rounds;
//   6. the ring-of-one key image forgery that a weak Fiat–Shamir challenge allows is rejected.
// The on-chain verifier is checked against the same signer by the Foundry tests.
import { bn254 } from "@noble/curves/bn254.js";
import { encodePacked, keccak256, type Address, type Hex } from "viem";
import { G, N, P, add, claimMessage, epochBase, mul, signRing, verifyRing, type Point, type RingSignature } from "./ghostRing.ts";

const NP = bn254.G1.Point;
const toN = (p: Point) => (p.x === 0n && p.y === 0n ? NP.ZERO : NP.fromAffine(p));
const fromN = (q: InstanceType<typeof NP>): Point => (q.is0() ? { x: 0n, y: 0n } : q.toAffine());
const md = (a: bigint) => ((a % N) + N) % N;
let checks = 0;
function ok(cond: boolean, what: string) {
  checks++;
  if (!cond) {
    console.error(`FAIL: ${what}`);
    process.exit(1);
  }
}
function rnd(): bigint {
  const b = new Uint8Array(32);
  crypto.getRandomValues(b);
  return md(BigInt("0x" + Buffer.from(b).toString("hex"))) || 1n;
}

// Independent verifier: noble points, same equations, strong Fiat–Shamir challenge.
function refChallenge(m: Hex, I: Point, L: Point, R: Point): bigint {
  return BigInt(keccak256(encodePacked(["bytes32", "uint256", "uint256", "uint256", "uint256", "uint256", "uint256"], [m, I.x, I.y, L.x, L.y, R.x, R.y]))) % N;
}
function refVerify(m: Hex, ring: Point[], H: Point, sig: RingSignature): boolean {
  if (sig.s.length !== ring.length || sig.c0 >= N || sig.s.some((v) => v >= N)) return false;
  let Ip;
  try {
    Ip = NP.fromAffine(sig.keyImage);
    Ip.assertValidity();
  } catch {
    return false;
  }
  const Hp = NP.fromAffine(H);
  let c = sig.c0;
  for (let i = 0; i < ring.length; i++) {
    const Pi = NP.fromAffine(ring[i]);
    const L = NP.BASE.multiplyUnsafe(sig.s[i]).add(Pi.multiplyUnsafe(c));
    const R = Hp.multiplyUnsafe(sig.s[i]).add(Ip.multiplyUnsafe(c));
    c = refChallenge(m, sig.keyImage, fromN(L), fromN(R));
  }
  return c === sig.c0;
}

// 1. constants
ok(NP.Fp.ORDER === P, "field prime matches noble");
ok(NP.Fn.ORDER === N, "group order matches noble");
ok(NP.BASE.toAffine().x === G.x && NP.BASE.toAffine().y === G.y, "generator matches noble");

// 2. arithmetic
for (let i = 0; i < 200; i++) {
  const k = rnd();
  const ours = mul(G, k);
  const ref = NP.BASE.multiply(k).toAffine();
  ok(ours.x === ref.x && ours.y === ref.y, `k·G matches noble (k=${k})`);
  const j = rnd();
  const sum = add(ours, mul(G, j));
  const refSum = NP.BASE.multiply(k).add(NP.BASE.multiply(j)).toAffine();
  ok(sum.x === refSum.x && sum.y === refSum.y, "point addition matches noble");
}
ok(mul(G, N).x === 0n && mul(G, N).y === 0n, "N·G is the point at infinity");

// 3. hash-to-curve
const vault = "0x0575670eb9141ca83d3ed388e442bb82aad0fbde" as Address;
for (let e = 1n; e <= 100n; e++) {
  const H = epochBase(97n, vault, e);
  let valid = true;
  try {
    NP.fromAffine(H).assertValidity();
  } catch {
    valid = false;
  }
  ok(valid, `H_${e} is a valid BN254 point`);
}

// 4. signatures: ours verify under the reference; tampering fails under both
const recipient = "0x73d7ab7195262421f89b0d7acbae1e1648930844" as Address;
for (const n of [1, 2, 4, 8, 16, 32]) {
  const xs = Array.from({ length: n }, rnd);
  const ring = xs.map((x) => mul(G, x));
  const ids = xs.map((_, i) => BigInt(i));
  for (const pos of new Set([0, n - 1, Math.floor(n / 2)])) {
    const H = epochBase(97n, vault, 7n);
    const m = claimMessage(97n, vault, 7n, ids, recipient, 10n ** 14n);
    const sig = signRing(m, ring, pos, xs[pos], H);
    ok(verifyRing(m, ring, H, sig), `ours verifies its own (n=${n}, pos=${pos})`);
    ok(refVerify(m, ring, H, sig), `reference verifies ours (n=${n}, pos=${pos})`);
    const m2 = claimMessage(97n, vault, 7n, ids, "0x0000000000000000000000000000000000000001", 10n ** 14n);
    ok(!refVerify(m2, ring, H, sig) && !verifyRing(m2, ring, H, sig), "a changed payout wallet fails");
    const badS = { ...sig, s: sig.s.map((v, i) => (i === 0 ? md(v + 1n) : v)) };
    ok(!refVerify(m, ring, H, badS) && !verifyRing(m, ring, H, badS), "a changed response fails");
    const badI = { ...sig, keyImage: mul(H, rnd()) };
    ok(!refVerify(m, ring, H, badI) && !verifyRing(m, ring, H, badI), "a changed key image fails");
    const otherRing = ring.map((p, i) => (i === (pos + 1) % n && n > 1 ? mul(G, rnd()) : p));
    if (n > 1) ok(!refVerify(m, otherRing, H, sig) && !verifyRing(m, otherRing, H, sig), "a changed ring member fails");
    const H8 = epochBase(97n, vault, 8n);
    ok(!refVerify(m, ring, H8, sig) && !verifyRing(m, ring, H8, sig), "another round's base point fails");
  }
}

// 5. linkability
{
  const x = rnd();
  const ring = [mul(G, x), mul(G, rnd()), mul(G, rnd()), mul(G, rnd())];
  const H = epochBase(97n, vault, 9n);
  const a = signRing(claimMessage(97n, vault, 9n, [0n, 1n, 2n, 3n], recipient, 0n), ring, 0, x, H);
  const b = signRing(claimMessage(97n, vault, 9n, [0n, 1n, 2n, 3n], "0x0000000000000000000000000000000000000002", 0n), ring, 0, x, H);
  ok(a.keyImage.x === b.keyImage.x, "same note, same round: same key image (double claim is caught)");
  const c = signRing(claimMessage(97n, vault, 10n, [0n, 1n, 2n, 3n], recipient, 0n), ring, 0, x, epochBase(97n, vault, 10n));
  ok(a.keyImage.x !== c.keyImage.x, "same note, next round: different key image (rounds can't be linked)");
}

// 6. ring-of-one key image forgery (works against a challenge that leaves the key image out)
{
  const x = rnd();
  const ring = [mul(G, x)];
  const H = epochBase(97n, vault, 11n);
  const m = claimMessage(97n, vault, 11n, [0n], recipient, 0n);
  const inv = (a: bigint) => {
    let [r0, r1, s0, s1] = [md(a), N, 1n, 0n];
    while (r1) {
      const q = r0 / r1;
      [r0, r1, s0, s1] = [r1, r0 - q * r1, s1, s0 - q * s1];
    }
    return md(s0);
  };
  const weak = (L: Point, R: Point) => BigInt(keccak256(encodePacked(["bytes32", "uint256", "uint256", "uint256", "uint256"], [m, L.x, L.y, R.x, R.y]))) % N;
  const a = rnd();
  const b = md(a + 1n);
  const c = weak(mul(G, a), mul(H, b));
  const forged: RingSignature = { c0: c, s: [md(a - c * x)], keyImage: mul(H, md((b - a) * inv(c) + x)) };
  ok(forged.keyImage.x !== mul(H, x).x, "the forgery carries a second key image");
  ok(!verifyRing(m, ring, H, forged), "ours rejects the ring-of-one forgery");
  ok(!refVerify(m, ring, H, forged), "the reference rejects the ring-of-one forgery");
}

console.log(`crosscheck: ${checks} checks passed against @noble/curves bn254`);
