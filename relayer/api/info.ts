import type { VercelRequest, VercelResponse } from "@vercel/node";
import { waitUntil } from "@vercel/functions";
import { clients, cors, FEE_WEI } from "./_shared";
import { runDue } from "./_auto";

export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  try {
    // Each panel visit also sends any automatic claims whose round is open (no-op when none are).
    waitUntil(runDue({ maxSends: 6 }).catch(() => undefined));
    const { account, pub } = clients();
    const balance = await pub.getBalance({ address: account.address });
    return res.status(200).json({ chainId: 97, relayer: account.address, fee: FEE_WEI.toString(), balance: balance.toString() });
  } catch (e) {
    return res.status(503).json({ error: (e as Error).message });
  }
}
