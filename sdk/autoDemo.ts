// Demo helper for automatic claims: pre-signs one ghost claim per upcoming round for a demo holder's
// note and queues them on the relayer, exactly as the Flap panel's "Claim automatically" does.
// Env: OPERATOR_KEY, VAULT, HOLDER, NOTE, ROUNDS (default 3), AUTO_URL, BSC_TESTNET_RPC.
// Prints the queued rounds and the payout wallet, so a later run can check its balance.
import { createPublicClient, encodeAbiParameters, http, keccak256, parseAbi, type Address, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { bscTestnet } from "viem/chains";
import { claimMessage, epochBase, noteSecret, signRing, type Point } from "./ghostRing.ts";

const env = (k: string, d?: string) => {
  const v = process.env[k] ?? d;
  if (!v) throw new Error(`missing ${k}`);
  return v;
};
const abi = parseAbi([
  "function vaultStatus() view returns (uint256,uint256,uint256,uint256,uint256,uint256,uint256,uint256)",
  "function noteCount() view returns (uint256)",
  "function getNote(uint256) view returns (address,uint256,uint256,uint256,uint256)",
  "function notesOf(address) view returns (uint256[])",
]);
const NOT_EXITED = 4294967295n;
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
  const rounds = BigInt(env("ROUNDS", "3"));
  const pub = createPublicClient({ chain: bscTestnet, transport: http(env("BSC_TESTNET_RPC")) });

  const holderKey = (BigInt(derive(op, "ghost-demo-holder", holder)) % HALF) + 1n;
  const holderAddr = privateKeyToAccount(`0x${holderKey.toString(16).padStart(64, "0")}` as Hex).address;
  const master = derive(op, "ghost-demo-master", holder) as Hex;

  const st = await pub.readContract({ address: vault, abi, functionName: "vaultStatus" });
  const current = st[0];
  const mine = (await pub.readContract({ address: vault, abi, functionName: "notesOf", args: [holderAddr] }))[Number(noteIdx)];
  const total = await pub.readContract({ address: vault, abi, functionName: "noteCount" });
  const rows: { id: bigint; activeFrom: bigint; p: Point }[] = [];
  for (let id = 0n; id < total; id++) {
    const [, activeFrom, exitEpoch, px, py] = await pub.readContract({ address: vault, abi, functionName: "getNote", args: [id] });
    if (exitEpoch === NOT_EXITED) rows.push({ id, activeFrom, p: { x: px, y: py } });
  }
  const me = rows.find((r) => r.id === mine);
  if (!me) throw new Error("note not shielded");
  const start = current > me.activeFrom ? current : me.activeFrom;
  const ringRows = rows.filter((r) => r.activeFrom <= start).slice(0, 16);
  const ring = ringRows.map((r) => r.id);
  const pts = ringRows.map((r) => r.p);
  const pos = ring.findIndex((id) => id === mine);

  const freshKey = (BigInt(derive(op, "ghost-demo-auto-fresh", holder, noteIdx)) % HALF) + 1n;
  const recipient = privateKeyToAccount(`0x${freshKey.toString(16).padStart(64, "0")}` as Hex).address;
  const fee = 100000000000000n;
  const x = noteSecret(master, vault, noteIdx);
  const claims = [];
  for (let e = start; e < start + rounds; e++) {
    const m = claimMessage(97n, vault, e, ring, recipient, fee);
    const sig = signRing(m, pts, pos, x, epochBase(97n, vault, e));
    claims.push({
      epoch: e.toString(),
      ring: ring.map(String),
      keyImage: [sig.keyImage.x.toString(), sig.keyImage.y.toString()],
      c0: sig.c0.toString(),
      s: sig.s.map(String),
      recipient,
      fee: fee.toString(),
    });
  }
  const res = await fetch(env("AUTO_URL", "https://ghostbond.vercel.app/api/auto"), {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ action: "queue", chainId: "97", vault, claims }),
  });
  const out = await res.json();
  console.log(`current epoch ${current}, note ${mine}, ring ${ring.length}, recipient ${recipient}`);
  console.log(`queue -> ${res.status} ${JSON.stringify(out)}`);
  console.log(`recipient balance ${await pub.getBalance({ address: recipient })}`);
  if (!res.ok) process.exit(1);
}
main().catch((e) => {
  console.log(`error ${(e as Error).message}`);
  process.exit(1);
});
