import { encodeAbiParameters, keccak256, parseAbi, parseAbiItem, type Address, type Hex, type PublicClient } from "viem";

/**
 * The buyer list for a locked call that was left: wallets that bought the token on its pool after the call and sold
 * or sent none of it before the exit. Each buyer's weight is BNB spent x seconds held until the exit. Built only from
 * public chain data, so anyone can rebuild it and check the root the relayer posts.
 */
export const callsAbi = parseAbi([
  "function getCall(uint256 id) view returns ((address caller, uint16 target, uint8 status, bool broken, uint64 start, uint64 leftAt, uint128 stake, uint128 tokens, uint256 entryPrice, uint256 reward, uint256 proceeds, uint256 buyersPart, bytes32 buyersRoot, uint256 buyersWeight))",
  "function token() view returns (address)",
  "function pool() view returns (address)",
  "function launch() view returns (address)",
  "function listPoster() view returns (address)",
  "function postBuyers(uint256 id, bytes32 root, uint256 weight)",
  "function buyerClaimed(uint256 id, address buyer) view returns (bool)",
]);

const launchAbi = parseAbi(["function desk() view returns (address)"]);
const pairAbi = parseAbi(["function token0() view returns (address)"]);
const CALLED = parseAbiItem("event Called(uint256 indexed id, address indexed caller, uint16 target, uint256 stake, uint256 tokens)");
const LEFT = parseAbiItem("event CallLeft(uint256 indexed id, address indexed caller, uint256 proceeds, bool broken)");
const SWAP = parseAbiItem(
  "event Swap(address indexed sender, uint256 amount0In, uint256 amount1In, uint256 amount0Out, uint256 amount1Out, address indexed to)",
);
const TRANSFER = parseAbiItem("event Transfer(address indexed from, address indexed to, uint256 value)");

export const STATUS_LEFT = 3;
export const STATUS_SETTLED = 4;
const CHUNK = 4_000n;

export type Buyer = { buyer: Address; weight: bigint; proof: Hex[] };
export type BuyerList = { root: Hex; total: bigint; buyers: Buyer[]; fromBlock: bigint; toBlock: bigint };

type Pos = { block: bigint; index: number };
const after = (a: Pos, b: Pos) => a.block > b.block || (a.block === b.block && a.index > b.index);

async function logsInChunks<T>(get: (from: bigint, to: bigint) => Promise<T[]>, from: bigint, to: bigint) {
  const out: T[] = [];
  for (let s = from; s <= to; s += CHUNK) {
    const e = s + CHUNK - 1n < to ? s + CHUNK - 1n : to;
    out.push(...(await get(s, e)));
  }
  return out;
}

export function leafOf(calls: Address, id: bigint, buyer: Address, weight: bigint): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "address" }, { type: "uint256" }, { type: "address" }, { type: "uint256" }],
      [calls, id, buyer, weight],
    ),
  );
}

/** Sorted-pair Merkle tree, the layout solady's MerkleProofLib checks. */
export function merkle(leaves: Hex[]): { root: Hex; proofs: Hex[][] } {
  if (leaves.length === 0) return { root: `0x${"0".repeat(64)}`, proofs: [] };
  const proofs: Hex[][] = leaves.map(() => []);
  let layer = leaves.map((h, i) => ({ h, idx: [i] }));
  while (layer.length > 1) {
    const next: { h: Hex; idx: number[] }[] = [];
    for (let i = 0; i < layer.length; i += 2) {
      const a = layer[i];
      const b = layer[i + 1];
      if (!b) {
        next.push(a);
        continue;
      }
      for (const k of a.idx) proofs[k].push(b.h);
      for (const k of b.idx) proofs[k].push(a.h);
      const [x, y] = BigInt(a.h) < BigInt(b.h) ? [a.h, b.h] : [b.h, a.h];
      next.push({ h: keccak256(`0x${x.slice(2)}${y.slice(2)}`), idx: [...a.idx, ...b.idx] });
    }
    layer = next;
  }
  return { root: layer[0].h, proofs };
}

export async function buildBuyerList(pub: PublicClient, calls: Address, id: bigint): Promise<BuyerList> {
  const [c, token, pair, launch] = await Promise.all([
    pub.readContract({ address: calls, abi: callsAbi, functionName: "getCall", args: [id] }),
    pub.readContract({ address: calls, abi: callsAbi, functionName: "token" }),
    pub.readContract({ address: calls, abi: callsAbi, functionName: "pool" }),
    pub.readContract({ address: calls, abi: callsAbi, functionName: "launch" }),
  ]);
  if (c.status !== STATUS_LEFT && c.status !== STATUS_SETTLED) throw new Error("call not left");
  const desk = await pub.readContract({ address: launch, abi: launchAbi, functionName: "desk" });
  const tokenIs0 = (await pub.readContract({ address: pair, abi: pairAbi, functionName: "token0" })).toLowerCase() === token.toLowerCase();

  // Where the call and the exit sit on chain: found through the calls contract's own events.
  const head = await pub.getBlockNumber();
  const startBlock = await blockNear(pub, BigInt(c.start));
  const called = await logsInChunks(
    (f, t) => pub.getLogs({ address: calls, event: CALLED, args: { id }, fromBlock: f, toBlock: t }),
    startBlock > 50n ? startBlock - 50n : 0n,
    startBlock + 200n < head ? startBlock + 200n : head,
  );
  const leftNear = await blockNear(pub, BigInt(c.leftAt));
  const leftLogs = await logsInChunks(
    (f, t) => pub.getLogs({ address: calls, event: LEFT, args: { id }, fromBlock: f, toBlock: t }),
    leftNear > 50n ? leftNear - 50n : 0n,
    leftNear + 200n < head ? leftNear + 200n : head,
  );
  if (!called[0] || !leftLogs[0]) throw new Error("call events not found");
  const callPos: Pos = { block: called[0].blockNumber!, index: called[0].logIndex! };
  const exitPos: Pos = { block: leftLogs[0].blockNumber!, index: leftLogs[0].logIndex! };

  const skip = new Set([calls, desk, launch, pair, token].map((a) => a.toLowerCase()));
  const swaps = await logsInChunks(
    (f, t) => pub.getLogs({ address: pair, event: SWAP, fromBlock: f, toBlock: t }),
    callPos.block,
    exitPos.block,
  );
  const outs = await logsInChunks(
    (f, t) => pub.getLogs({ address: token, event: TRANSFER, fromBlock: f, toBlock: t }),
    callPos.block,
    exitPos.block,
  );

  // Buys: swaps that sent tokens out of the pool, between the call and the exit.
  const buys = new Map<string, { bnb: bigint; at: Pos }[]>();
  for (const s of swaps) {
    const pos = { block: s.blockNumber!, index: s.logIndex! };
    if (!after(pos, callPos) || !after(exitPos, pos)) continue;
    const a = s.args;
    const tokenOut = tokenIs0 ? a.amount0Out! : a.amount1Out!;
    const bnbIn = tokenIs0 ? a.amount1In! : a.amount0In!;
    const to = a.to!.toLowerCase();
    if (tokenOut === 0n || bnbIn === 0n || skip.has(to)) continue;
    const list = buys.get(to) ?? [];
    list.push({ bnb: bnbIn, at: pos });
    buys.set(to, list);
  }
  // Out: any token leaving a buyer after their first buy and before the exit takes them off the list.
  const out = new Set<string>();
  for (const t of outs) {
    const from = t.args.from!.toLowerCase();
    const first = buys.get(from)?.[0];
    if (!first) continue;
    const pos = { block: t.blockNumber!, index: t.logIndex! };
    if (after(pos, first.at) && after(exitPos, pos)) out.add(from);
  }

  const blocks = new Map<bigint, bigint>();
  const ts = async (b: bigint) => {
    if (!blocks.has(b)) blocks.set(b, (await pub.getBlock({ blockNumber: b })).timestamp);
    return blocks.get(b)!;
  };
  const exitTs = await ts(exitPos.block);
  const entries: { buyer: Address; weight: bigint }[] = [];
  for (const [buyer, list] of [...buys.entries()].sort(([a], [b]) => (a < b ? -1 : 1))) {
    if (out.has(buyer)) continue;
    let w = 0n;
    for (const b of list) w += b.bnb * (exitTs - (await ts(b.at.block)));
    if (w > 0n) entries.push({ buyer: buyer as Address, weight: w });
  }
  const leaves = entries.map((e) => leafOf(calls, id, e.buyer, e.weight));
  const { root, proofs } = merkle(leaves);
  const total = entries.reduce((s, e) => s + e.weight, 0n);
  return { root, total, buyers: entries.map((e, i) => ({ ...e, proof: proofs[i] })), fromBlock: callPos.block, toBlock: exitPos.block };
}

/** A block at or just before `t` (binary search on timestamps). */
async function blockNear(pub: PublicClient, t: bigint): Promise<bigint> {
  let hi = await pub.getBlockNumber();
  const hiTs = (await pub.getBlock({ blockNumber: hi })).timestamp;
  if (t >= hiTs) return hi;
  // BNB testnet blocks are under 3 s apart: start the search a safe distance back.
  let lo = hi > (hiTs - t) * 4n ? hi - (hiTs - t) * 4n : 0n;
  while (lo < hi) {
    const mid = (lo + hi + 1n) / 2n;
    const mt = (await pub.getBlock({ blockNumber: mid })).timestamp;
    if (mt <= t) lo = mid;
    else hi = mid - 1n;
  }
  return lo;
}
