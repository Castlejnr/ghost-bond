import { signRing, verifyRing, publicKey, noteSecret, epochBase, claimMessage, mul, G, N, isOnCurve } from "./ghostRing.ts";
const vault = "0x1111111111111111111111111111111111111111";
const master = "0x" + "ab".repeat(32) as `0x${string}`;
const H = epochBase(97n, vault, 3n);
console.log("H on curve", isOnCurve(H));
for (const n of [4, 16, 32]) {
  const xs = Array.from({ length: n }, (_, i) => noteSecret(master, vault, BigInt(i)));
  const ring = xs.map(publicKey);
  const m = claimMessage(97n, vault, 3n, ring.map((_, i) => BigInt(i)), "0x2222222222222222222222222222222222222222", 0n);
  const t = Date.now();
  const sig = signRing(m, ring, n - 2, xs[n - 2], H);
  const t2 = Date.now();
  console.log(n, "sign ms", t2 - t, "verify", verifyRing(m, ring, H, sig), "ms", Date.now() - t2);
  sig.s[0] = (sig.s[0] + 1n) % N;
  console.log(" tampered verify", verifyRing(m, ring, H, sig));
}
