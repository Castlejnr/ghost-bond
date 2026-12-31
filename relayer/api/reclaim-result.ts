// Bond helper: hands the dev's page its own Reclaim result. Results wait at Reclaim on the org's pull subscription,
// so this server keeps nothing: GET reads the session's pending result and passes it through untouched; POST with
// {session, ack: true} tells Reclaim the page has it, which deletes it there. Only the page knows the session id.
// The proof inside is checked by the bond circuit (the attestor's signature), not trusted from here.
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { builder, ensurePull, isUuid, reclaimEnv } from "./_reclaim";

const TERMINAL = new Set(["verification_success", "verification_rejected", "verification_error", "verification_cancelled", "session_expired"]);

export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  const env = reclaimEnv();
  if (!env) return res.status(503).json({ error: "Reclaim is not set up yet" });
  const session = req.method === "POST" ? (req.body ?? {}).session : req.query.session;
  if (!isUuid(session)) return res.status(400).json({ error: "session must be a session id" });
  try {
    if (req.method !== "POST") await ensurePull(env.secret); // keep the lease live while the check is open
    const q = new URLSearchParams({ sessionId: session, pending: "true", limit: "20" });
    const { items = [] } = (await builder(env.secret, "GET", `/verifications/callback-events?${q}`)) ?? {};
    const mine = (items as any[]).filter((e) => e.sessionId === session);
    if (req.method === "POST") {
      if ((req.body ?? {}).ack !== true) return res.status(400).json({ error: "send ack: true" });
      if (mine.length) await builder(env.secret, "POST", "/verifications/callback-events/acknowledge", { ids: mine.map((e) => e.id) });
      return res.status(200).json({ ok: true });
    }
    const done = mine.find((e) => TERMINAL.has(e.event));
    if (!done) return res.status(200).json({ status: "pending" });
    if (done.event !== "verification_success") return res.status(200).json({ status: done.event.replace("verification_", "") });
    return res.status(200).json({ status: "success", result: done.envelope?.data ?? null });
  } catch (e: any) {
    return res.status(502).json({ error: String(e.message).slice(0, 200) });
  }
}
