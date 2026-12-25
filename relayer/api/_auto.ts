// Automatic claims: holders pre-sign one ghost claim per future dividend round, and the relayer
// sends each one while its round is open. Pre-signing works because each round's base point H_e
// is fixed in advance (hashToCurve of chain, vault, epoch), and the signature already fixes the
// payout wallet and fee. The queue holds nothing the chain won't show when the claim is sent.
//
// Storage is one small JSON file in Vercel Blob. Reads go through its public URL, so a run costs
// no paid Blob operations unless something changed.
import { put } from "@vercel/blob";
import { isAddress, parseAbi, parseGwei, type Address, type Hex } from "viem";
import { claimMessage, epochBase, isOnCurve, verifyRing, type Point } from "./_ring";
import { claimAbi, clients, FEE_WEI } from "./_shared";

export const vaultAbi = parseAbi([
  "function vaultStatus() view returns (uint256 epoch, uint256 nextCloseAt, uint256 earningNotes, uint256 waitingNotes, uint256 poolThisEpoch, uint256 claimableEpoch, uint256 sharePerNote, uint256 claimsMade)",
  "function getNote(uint256 noteId) view returns (address owner, uint256 activeFrom, uint256 exitEpoch, uint256 px, uint256 py)",
  "function isKeyImageUsed(uint256 ix, uint256 iy) view returns (bool)",
  "function closeEpoch()",
  "function triggerService() view returns (address)",
  "function hasPendingTrigger() view returns (bool)",
  "function pendingTriggerId() view returns (uint256)",
]);

const triggerAbi = parseAbi([
  "function getRequest(uint256 requestId) view returns ((address requester, uint64 executeAfter, uint8 status, uint128 feePaid))",
  "function retryTrigger(uint256 requestId)",
]);
const FAILED = 2;

export type StoredClaim = {
  epoch: string;
  ring: string[];
  keyImage: [string, string];
  c0: string;
  s: string[];
  recipient: Address;
  fee: string;
  addedAt: number;
};
type Queue = { v: 1; lastRun: number; vaults: Record<string, StoredClaim[]> };

const PATH = "auto/v1/queue.json";
export const MAX_PER_REQUEST = 24;
const MAX_PER_VAULT = 600;
const MAX_VAULTS = 50;
const MAX_ROUNDS_AHEAD = 60n;

function blobBase(): string {
  const token = process.env.BLOB_READ_WRITE_TOKEN ?? "";
  const storeId = token.split("_")[3];
  if (!storeId) throw new Error("automatic claims not configured");
  return `https://${storeId.toLowerCase()}.public.blob.vercel-storage.com`;
}

export async function readQueue(): Promise<Queue> {
  const res = await fetch(`${blobBase()}/${PATH}?t=${Date.now()}`, { cache: "no-store" });
  if (res.status === 404) return { v: 1, lastRun: 0, vaults: {} };
  if (!res.ok) throw new Error(`queue read failed (${res.status})`);
  return (await res.json()) as Queue;
}

async function writeQueue(q: Queue) {
  await put(PATH, JSON.stringify(q), {
    access: "public",
    addRandomSuffix: false,
    allowOverwrite: true,
    contentType: "application/json",
    cacheControlMaxAge: 60,
  });
}

const big = (v: unknown) => {
  if (typeof v !== "string" || !/^\d{1,78}$/.test(v)) throw new Error("bad number");
  return BigInt(v);
};

/** Validate and verify a batch of pre-signed claims for one vault, then add them to the queue. */
export async function register(body: any): Promise<{ queued: number; epochs: string[] }> {
  if (String(body?.chainId) !== "97") throw new Error("BNB testnet only");
  if (!isAddress(body?.vault)) throw new Error("bad vault");
  const vault = (body.vault as string).toLowerCase() as Address;
  const claims: any[] = Array.isArray(body.claims) ? body.claims : [];
  if (claims.length < 1 || claims.length > MAX_PER_REQUEST) throw new Error("send 1 to 24 claims");

  const { pub } = clients();
  const status = await pub.readContract({ address: vault, abi: vaultAbi, functionName: "vaultStatus" });
  const current = status[0];
  const notes = new Map<string, Point>();
  const out: StoredClaim[] = [];

  for (const c of claims) {
    const epoch = big(c.epoch);
    if (epoch + 1n < current || epoch > current + MAX_ROUNDS_AHEAD) throw new Error("round out of range");
    if (!isAddress(c.recipient)) throw new Error("bad recipient");
    const fee = big(c.fee);
    if (fee < FEE_WEI) throw new Error("fee below relayer minimum");
    if (!Array.isArray(c.ring) || c.ring.length < 1 || c.ring.length > 32) throw new Error("bad ring");
    if (!Array.isArray(c.s) || c.s.length !== c.ring.length) throw new Error("bad signature");
    if (!Array.isArray(c.keyImage) || c.keyImage.length !== 2) throw new Error("bad key image");
    const ring = c.ring.map(big);
    for (let i = 1; i < ring.length; i++) if (ring[i] <= ring[i - 1]) throw new Error("ring must be sorted");
    const I = { x: big(c.keyImage[0]), y: big(c.keyImage[1]) };
    if (!isOnCurve(I)) throw new Error("bad key image");

    const pubs: Point[] = [];
    for (const id of ring) {
      const k = id.toString();
      if (!notes.has(k)) {
        const n = await pub.readContract({ address: vault, abi: vaultAbi, functionName: "getNote", args: [id] });
        notes.set(k, { x: n[3], y: n[4] });
      }
      pubs.push(notes.get(k)!);
    }
    const m = claimMessage(97n, vault, epoch, ring, c.recipient as Address, fee) as Hex;
    const H = epochBase(97n, vault, epoch);
    if (!verifyRing(m, pubs, H, { c0: big(c.c0), s: c.s.map(big), keyImage: I })) throw new Error("signature does not verify");
    out.push({
      epoch: epoch.toString(),
      ring: ring.map(String),
      keyImage: [I.x.toString(), I.y.toString()],
      c0: big(c.c0).toString(),
      s: c.s.map((v: string) => big(v).toString()),
      recipient: c.recipient as Address,
      fee: fee.toString(),
      addedAt: Date.now(),
    });
  }

  const q = await readQueue();
  if (!q.vaults[vault] && Object.keys(q.vaults).length >= MAX_VAULTS) throw new Error("queue full");
  const list = (q.vaults[vault] ??= []);
  const seen = new Set(list.map((x) => `${x.epoch}:${x.keyImage[0]}`));
  for (const c of out) {
    const k = `${c.epoch}:${c.keyImage[0]}`;
    if (!seen.has(k)) {
      list.push(c);
      seen.add(k);
    }
  }
  if (list.length > MAX_PER_VAULT) throw new Error("queue full for this vault");
  await writeQueue(q);
  return { queued: out.length, epochs: out.map((c) => c.epoch) };
}

/** Which key images (x coordinates) are queued for a vault, by round. */
export async function queued(vaultIn: string): Promise<{ epoch: string; kx: string }[]> {
  if (!isAddress(vaultIn)) throw new Error("bad vault");
  const q = await readQueue();
  return (q.vaults[vaultIn.toLowerCase()] ?? []).map((c) => ({ epoch: c.epoch, kx: c.keyImage[0] }));
}

/**
 * Send every queued claim whose round is open now, and drop claims that are sent, spent or past.
 * Anyone may call this: it only sends claims the vault accepts in a dry run.
 */
export async function runDue(opts: { maxSends?: number; minGapMs?: number } = {}) {
  const maxSends = opts.maxSends ?? 12;
  const q = await readQueue();
  if (opts.minGapMs && Date.now() - q.lastRun < opts.minGapMs) return { skipped: true, sent: [] as string[] };
  const { account, pub, wallet } = clients();
  const sent: string[] = [];
  const dropped: string[] = [];
  let changed = false;

  for (const [vault, list] of Object.entries(q.vaults)) {
    if (list.length === 0) {
      delete q.vaults[vault];
      changed = true;
      continue;
    }
    let status: readonly [bigint, bigint, bigint, bigint, bigint, bigint, bigint, bigint];
    try {
      status = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "vaultStatus" });
    } catch {
      continue;
    }
    // Flap Trigger Service marks a failed callback FAILED; anyone may retry it, so the relayer does.
    try {
      if (await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "hasPendingTrigger" })) {
        const svc = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "triggerService" });
        const id = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "pendingTriggerId" });
        const req = await pub.readContract({ address: svc, abi: triggerAbi, functionName: "getRequest", args: [id] });
        if (Number(req.status) === FAILED) {
          const sim = await pub.simulateContract({ account, address: svc, abi: triggerAbi, functionName: "retryTrigger", args: [id] });
          const hash = await wallet.writeContract({ ...sim.request, type: "legacy", gasPrice: parseGwei("1") } as any);
          await pub.waitForTransactionReceipt({ hash, timeout: 30_000 });
          sent.push(hash);
          status = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "vaultStatus" });
        }
      }
    } catch {
      /* retry not possible right now; the overdue close below still works */
    }

    // A round is overdue (no Trigger scheduled, or delivery stuck): close it so waiting claims can go.
    // closeEpoch is open to anyone once due; this only spends a little relayer gas.
    const now = BigInt(Math.floor(Date.now() / 1000));
    if (now > status[1] + 120n && list.some((c) => BigInt(c.epoch) >= status[0])) {
      try {
        const sim = await pub.simulateContract({ account, address: vault as Address, abi: vaultAbi, functionName: "closeEpoch" });
        const hash = await wallet.writeContract({ ...sim.request, type: "legacy", gasPrice: parseGwei("1") } as any);
        await pub.waitForTransactionReceipt({ hash, timeout: 30_000 });
        sent.push(hash);
        status = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "vaultStatus" });
      } catch {
        /* someone else closed it, or it isn't due yet */
      }
    }
    const claimable = status[5];
    const keep: StoredClaim[] = [];
    for (const c of list) {
      const epoch = BigInt(c.epoch);
      if (epoch > claimable || claimable === 0n) {
        keep.push(c); // round not closed yet
        continue;
      }
      if (epoch < claimable) {
        dropped.push(`${vault}:${c.epoch}:expired`); // window passed; the share rolled into a later round
        continue;
      }
      const ki = [BigInt(c.keyImage[0]), BigInt(c.keyImage[1])] as const;
      const used = await pub.readContract({ address: vault as Address, abi: vaultAbi, functionName: "isKeyImageUsed", args: ki });
      if (used) {
        dropped.push(`${vault}:${c.epoch}:already-claimed`);
        continue;
      }
      if (sent.length >= maxSends) {
        keep.push(c);
        continue;
      }
      const args = [epoch, c.ring.map(BigInt), ki, BigInt(c.c0), c.s.map(BigInt), c.recipient, BigInt(c.fee)] as const;
      try {
        const sim = await pub.simulateContract({ account, address: vault as Address, abi: claimAbi, functionName: "claim", args });
        const hash = await wallet.writeContract({ ...sim.request, type: "legacy", gasPrice: parseGwei("1") } as any);
        sent.push(hash);
      } catch (e) {
        // A ring note left, or the share is below the fee: the holder can still claim this round by hand.
        dropped.push(`${vault}:${c.epoch}:${((e as { shortMessage?: string }).shortMessage ?? "rejected").slice(0, 80)}`);
      }
    }
    if (keep.length !== list.length) changed = true;
    if (keep.length) q.vaults[vault] = keep;
    else delete q.vaults[vault];
  }

  if (changed || sent.length) {
    q.lastRun = Date.now();
    await writeQueue(q);
  }
  return { skipped: false, sent, dropped };
}
