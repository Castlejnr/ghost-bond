// FFI helper for Foundry tests: prints ABI-encoded hex.
import { encodeAbiParameters, type Address, type Hex } from "viem";
import { publicKey, noteSecret, signRing, claimMessage, type Point } from "./ghostRing.ts";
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
} else {
  console.error("unknown command");
  process.exit(1);
}
