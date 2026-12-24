import type { VercelRequest, VercelResponse } from "@vercel/node";
import { cors } from "./_shared";
import { runDue } from "./_auto";

// Sends every queued automatic claim whose round is open. Safe for anyone to call: each claim is
// dry-run against the vault first, and the payout wallet is fixed inside its signature.
// Called by a scheduled GitHub workflow, by Vercel's daily cron and whenever the Flap panel opens.
export const config = { maxDuration: 60 };

export default async function handler(req: VercelRequest, res: VercelResponse) {
  cors(res);
  if (req.method === "OPTIONS") return res.status(204).end();
  try {
    return res.status(200).json(await runDue({ maxSends: 12 }));
  } catch (e) {
    return res.status(500).json({ error: (e as Error).message.slice(0, 300) });
  }
}
