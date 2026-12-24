import type { VercelRequest, VercelResponse } from "@vercel/node";
import { isAddress, parseGwei, type Address } from "viem";
import { claimAbi, clients, cors, FEE_WEI } from "./_shared";

// Submits a ring-signed claim. The relayer learns nothing the chain won't show:
// the signature fixes the recipient and fee, so it can only send or refuse.
const big = (v: unknown) => {
  if (typeof v !== "string" || !/^\d{1,78}$/.test(v)) throw new Error("bad number");
  return BigInt(v);
};

export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  if (req.method !== "POST") return res.status(405).json({ error: "POST only" });
  try {
    const b = typeof req.body === "string" ? JSON.parse(req.body) : req.body;
    if (String(b.chainId) !== "97") throw new Error("BNB testnet only");
    if (!isAddress(b.vault) || !isAddress(b.recipient)) throw new Error("bad address");
    if (!Array.isArray(b.ring) || b.ring.length < 1 || b.ring.length > 32) throw new Error("bad ring");
    if (!Array.isArray(b.s) || b.s.length !== b.ring.length) throw new Error("bad signature");
    if (!Array.isArray(b.keyImage) || b.keyImage.length !== 2) throw new Error("bad key image");
    const fee = big(b.fee);
    if (fee < FEE_WEI) throw new Error("fee below relayer minimum");

    const args = [
      big(b.epoch),
      b.ring.map(big),
      [big(b.keyImage[0]), big(b.keyImage[1])] as const,
      big(b.c0),
      b.s.map(big),
      b.recipient as Address,
      fee,
    ] as const;

    const { account, pub, wallet } = clients();
    // Dry run first: only spend gas on claims the vault will accept.
    const sim = await pub.simulateContract({ account, address: b.vault as Address, abi: claimAbi, functionName: "claim", args });
    // BNB testnet rejects tiny tips, so pay a flat legacy gas price.
    const hash = await wallet.writeContract({ ...sim.request, type: "legacy", gasPrice: parseGwei("1") } as any);
    return res.status(200).json({ hash });
  } catch (e) {
    const msg = (e as { shortMessage?: string }).shortMessage ?? (e as Error).message;
    return res.status(400).json({ error: msg.slice(0, 300) });
  }
}
