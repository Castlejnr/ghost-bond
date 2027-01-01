import type { VercelRequest, VercelResponse } from "@vercel/node";
import { isAddress, type Address } from "viem";
import { clients, cors } from "./_shared";
import { buildBuyerList, callsAbi, STATUS_LEFT } from "./_buyers";

/**
 * GET  /api/buyers?calls=0x…&id=N  → the buyer list for a left call, with each buyer's Merkle proof.
 * POST /api/buyers?calls=0x…&id=N  → the same, and posts the root on chain if the call still waits for it.
 * Anyone may ask; the list comes only from public chain data, and only the calls contract's list poster can post.
 */
export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  const calls = String(req.query.calls ?? "");
  const idRaw = String(req.query.id ?? "");
  if (!isAddress(calls) || !/^\d+$/.test(idRaw)) return res.status(400).json({ error: "calls and id required" });
  const id = BigInt(idRaw);
  try {
    const { pub, wallet, account } = clients();
    const list = await buildBuyerList(pub, calls as Address, id);
    let posted: string | undefined;
    if (req.method === "POST") {
      const c = await pub.readContract({ address: calls as Address, abi: callsAbi, functionName: "getCall", args: [id] });
      const poster = await pub.readContract({ address: calls as Address, abi: callsAbi, functionName: "listPoster" });
      if (c.status === STATUS_LEFT && poster.toLowerCase() === account.address.toLowerCase()) {
        posted = await wallet.writeContract({
          address: calls as Address,
          abi: callsAbi,
          functionName: "postBuyers",
          args: [id, list.root, list.total],
        });
        await pub.waitForTransactionReceipt({ hash: posted as `0x${string}` });
      }
    }
    return res.status(200).json({
      root: list.root,
      total: list.total.toString(),
      fromBlock: list.fromBlock.toString(),
      toBlock: list.toBlock.toString(),
      buyers: list.buyers.map((b) => ({ buyer: b.buyer, weight: b.weight.toString(), proof: b.proof })),
      posted,
    });
  } catch (e) {
    return res.status(502).json({ error: (e as Error).message });
  }
}
