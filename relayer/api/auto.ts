import type { VercelRequest, VercelResponse } from "@vercel/node";
import { cors } from "./_shared";
import { queued, register } from "./_auto";

// POST { action: "queue", chainId, vault, claims: [...] }  -> stores pre-signed claims for future rounds
// POST { action: "status", vault }                         -> which key images are queued, by round
export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  if (req.method !== "POST") return res.status(405).json({ error: "POST only" });
  try {
    const b = typeof req.body === "string" ? JSON.parse(req.body) : req.body;
    if (b?.action === "status") return res.status(200).json({ queued: await queued(b.vault) });
    if (b?.action === "queue") return res.status(200).json(await register(b));
    return res.status(400).json({ error: "unknown action" });
  } catch (e) {
    const msg = (e as { shortMessage?: string }).shortMessage ?? (e as Error).message;
    return res.status(400).json({ error: msg.slice(0, 300) });
  }
}
