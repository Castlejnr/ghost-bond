// Demo helper: builds a ghost claim for one of the demo holders and sends it to the
// HTTP relayer, exactly as the Flap panel does. Prints "hash <txhash>" or "error <msg>".
// Env: OPERATOR_KEY, VAULT, HOLDER, NOTE, RELAYER_URL, BSC_TESTNET_RPC.
import { createPublicClient, encodeAbiParameters, http, keccak256, parseAbi, type Address, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { bscTestnet } from "viem/chains";
import { claimMessage, noteSecret, signRing, type Point } from "./ghostRing.ts";

const env = (k: string) => {
  const v = process.env[k];
  if (!v) throw new Error(`missing ${k}`);
  return v;
};
const abi = parseAbi([
  "function vaultStatus() view returns (uint256,uint256,uint256,uint256,uint256,uint256,uint256,uint256)",
  "function noteCount() view returns (uint256)",
  "function getNote(uint256) view returns (address,uint256,uint256,uint256,uint256)",
  "function notesOf(address) view returns (uint256[])",
  "function getEpoch(uint256) view returns (uint256,uint256,uint256,uint256,uint256,uint256,uint256,uint256)",
]);
const HALF = (2n ** 256n - 1n) / 2n;
const derive = (op: bigint, tag: string, ...xs: bigint[]) =>
  keccak256(
    encodeAbiParameters(
      [{ type: "uint256" }, { type: "string" }, ...xs.map(() => ({ type: "uint256" as const }))],
      [op, tag, ...xs],
    ),
  );

async function main() {
  const op = BigInt(env("OPERATOR_KEY"));
  const vault = env("VAULT") as Address;
  const holder = BigInt(env("HOLDER"));
  const noteIdx = BigInt(env("NOTE"));
  const pub = createPublicClient({ chain: bscTestnet, transport: http(env("BSC_TESTNET_RPC")) });

  const holderKey = (BigInt(derive(op, "ghost-demo-holder", holder)) % HALF) + 1n;
  const holderAddr = privateKeyToAccount(`0x${holderKey.toString(16).padStart(64, "0")}` as Hex).address;
  const master = derive(op, "ghost-demo-master", holder);

  const st = await pub.readContract({ address: vault, abi, functionName: "vaultStatus" });
  const epoch = st[5];
  const [, , , , , , hx, hy] = await pub.readContract({ address: vault, abi, functionName: "getEpoch", args: [epoch] });
  const total = await pub.readContract({ address: vault, abi, functionName: "noteCount" });
  const ring: bigint[] = [];
  const pts: Point[] = [];
  for (let id = 0n; id < total && ring.length < 16; id++) {
    const [, activeFrom, exitEpoch, px, py] = await pub.readContract({ address: vault, abi, functionName: "getNote", args: [id] });
    if (activeFrom <= epoch && exitEpoch > epoch) {
      ring.push(id);
      pts.push({ x: px, y: py });
    }
  }
  const mine = (await pub.readContract({ address: vault, abi, functionName: "notesOf", args: [holderAddr] }))[Number(noteIdx)];
  const pos = ring.findIndex((id) => id === mine);
  if (pos < 0) throw new Error("note not eligible");

  const freshKey = (BigInt(derive(op, "ghost-demo-relay-fresh", holder, noteIdx, epoch)) % HALF) + 1n;
  const recipient = privateKeyToAccount(`0x${freshKey.toString(16).padStart(64, "0")}` as Hex).address;
  const fee = 100000000000000n;
  const m = claimMessage(97n, vault, epoch, ring, recipient, fee);
  const sig = signRing(m, pts, pos, noteSecret(master as Hex, vault, noteIdx), { x: hx, y: hy });

  const res = await fetch(env("RELAYER_URL"), {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      chainId: "97",
      vault,
      epoch: epoch.toString(),
      ring: ring.map(String),
      keyImage: [sig.keyImage.x.toString(), sig.keyImage.y.toString()],
      c0: sig.c0.toString(),
      s: sig.s.map(String),
      recipient,
      fee: fee.toString(),
    }),
  });
  const out = (await res.json()) as { hash?: string; error?: string };
  console.log(`epoch ${epoch} ring ${ring.length} recipient ${recipient}`);
  console.log(out.hash ? `hash ${out.hash}` : `error ${out.error}`);
  if (!out.hash) process.exit(1);
  const rcpt = await pub.waitForTransactionReceipt({ hash: out.hash as Hex });
  console.log(`status ${rcpt.status} block ${rcpt.blockNumber}`);
  console.log(`recipient balance ${await pub.getBalance({ address: recipient })}`);
}
main().catch((e) => {
  console.log(`error ${(e as Error).message}`);
  process.exit(1);
});
