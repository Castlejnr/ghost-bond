import type { VercelRequest, VercelResponse } from "@vercel/node";
import { clients, cors, FEE_WEI } from "./_shared";

export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  try {
    const { account, pub } = clients();
    const balance = await pub.getBalance({ address: account.address });
    return res.status(200).json({ chainId: 97, relayer: account.address, fee: FEE_WEI.toString(), balance: balance.toString() });
  } catch (e) {
    return res.status(503).json({ error: (e as Error).message });
  }
}
