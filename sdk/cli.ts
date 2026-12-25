// FFI helper for Foundry tests: prints ABI-encoded hex.
import { encodeAbiParameters, encodePacked, keccak256, type Address, type Hex } from "viem";
import { N, publicKey, mul, G, noteSecret, signRing, claimMessage, type Point } from "./ghostRing.ts";
const [cmd, ...a] = process.argv.slice(2);
if (cmd === "pubkeys") {
  const [master, vault, start, count] = a;
  const flat: bigint[] = [];
  for (let i = 0n; i < BigInt(count); i++) {
    const P = publicKey(noteSecret(master as Hex, vault as Address, BigInt(start) + i));
    flat.push(P.x, P.y);
  }
  process.stdout.write(encodeAbiParameters([{ type: "uint256[]" }], [flat]));
} else if (cmd === "sign") {
  // sign chainId vault epoch recipient fee master noteIndex hx hy signerPos ringIds(csv) ringPubs(csv x,y,x,y)
  const [chainId, vault, epoch, recipient, fee, master, noteIndex, hx, hy, pos, ids, pubs] = a;
  const ring = ids.split(",").map(BigInt);
  const flat = pubs.split(",").map(BigInt);
  const pts: Point[] = [];
  for (let i = 0; i < flat.length; i += 2) pts.push({ x: flat[i], y: flat[i + 1] });
  const m = claimMessage(BigInt(chainId), vault as Address, BigInt(epoch), ring, recipient as Address, BigInt(fee));
  const x = noteSecret(master as Hex, vault as Address, BigInt(noteIndex));
  const sig = signRing(m, pts, Number(pos), x, { x: BigInt(hx), y: BigInt(hy) });
  process.stdout.write(
    encodeAbiParameters(
      [{ type: "uint256" }, { type: "uint256[]" }, { type: "uint256" }, { type: "uint256" }],
      [sig.c0, sig.s, sig.keyImage.x, sig.keyImage.y],
    ),
  );
} else if (cmd === "forge1") {
  // Regression helper: the ring-of-one key image forgery that a weak Fiat–Shamir challenge
  // (one without the key image) would accept. Same args as "sign" for a one-member ring.
  const [chainId, vault, epoch, recipient, fee, master, noteIndex, hx, hy, , ids] = a;
  const ring = ids.split(",").map(BigInt);
  const m = claimMessage(BigInt(chainId), vault as Address, BigInt(epoch), ring, recipient as Address, BigInt(fee));
  const x = noteSecret(master as Hex, vault as Address, BigInt(noteIndex));
  const H: Point = { x: BigInt(hx), y: BigInt(hy) };
  const md = (v: bigint) => ((v % N) + N) % N;
  const inv = (v: bigint) => {
    let [r0, r1, s0, s1] = [md(v), N, 1n, 0n];
    while (r1) {
      const q = r0 / r1;
      [r0, r1, s0, s1] = [r1, r0 - q * r1, s1, s0 - q * s1];
    }
    return md(s0);
  };
  const aa = 987654321n;
  const bb = aa + 1n;
  const L = mul(G, aa);
  const R = mul(H, bb);
  const c = BigInt(keccak256(encodePacked(["bytes32", "uint256", "uint256", "uint256", "uint256"], [m, L.x, L.y, R.x, R.y]))) % N;
  const I = mul(H, md((bb - aa) * inv(c) + x));
  process.stdout.write(
    encodeAbiParameters(
      [{ type: "uint256" }, { type: "uint256[]" }, { type: "uint256" }, { type: "uint256" }],
      [c, [md(aa - c * x)], I.x, I.y],
    ),
  );
} else {
  console.error("unknown command");
  process.exit(1);
}
