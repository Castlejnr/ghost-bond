// Bond helper: opens a Reclaim verification session for the dev's X account and returns the link the dev opens.
// The session's context carries only the launch wallet, so a proof made for one launch wallet can't serve another.
// Nothing is stored here: the dev's page keeps the session id and fetches the result itself (see reclaim-result).
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { builder, reclaimEnv } from "./_reclaim";

// Reclaim only opens sessions for an org with an active callback subscription. Ours is pull delivery (the dev's page
// fetches its own result). Registering returns the existing one if it's there, and a pull subscription can lapse when
// nobody has fetched from it lately, so register before every session (one small call).
const ensurePull = (secret: string) => builder(secret, "POST", "/verifications/callback-subscriptions", { deliveryMode: "pull" });

export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  if (req.method !== "POST") return res.status(405).json({ error: "POST only" });
  const env = reclaimEnv();
  if (!env) return res.status(503).json({ error: "Reclaim is not set up yet" });
  const creator = String((req.body ?? {}).creator ?? "");
  if (!/^0x[0-9a-fA-F]{40}$/.test(creator)) return res.status(400).json({ error: "creator must be a wallet address" });
  try {
    await ensurePull(env.secret);
    const s = await builder(env.secret, "POST", "/verifications/sessions", {
      providers: [{ providerId: env.providerId, ...(env.version ? { version: env.version } : {}) }],
      context: { contextAddress: creator.toLowerCase(), contextMessage: "sealed-dev-bond" },
    });
    return res.status(200).json({ sessionId: s.id, verificationUrl: s.verificationUrl ?? s.url });
  } catch (e: any) {
    return res.status(e.status === 402 || e.status === 429 ? 503 : 502).json({ error: String(e.message).slice(0, 200) });
  }
}
