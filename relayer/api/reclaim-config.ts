// Bond helper: signs a Reclaim request config for the X account check. Deployed as relayer/api/reclaim-config.ts.
// The server never sees the proof (the dev's browser polls Reclaim for it), the handle or any secret of the dev.
// Env: RECLAIM_APP_ID, RECLAIM_APP_SECRET (from dev.reclaimprotocol.org). The X provider is fixed here: it must read
// the signed-in account, not a looked-up profile. RECLAIM_X_PROVIDER_ID can only swap in another fixed provider.
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { ReclaimProofRequest } from "@reclaimprotocol/js-sdk";

// Reclaim's approved "Twitter/X" provider (user profile of the signed-in session); checked against a real claim
// before the circuit accepts it.
const X_PROVIDER_ID = "e94e776d-f040-431b-a834-8f5bed297ec3";

export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  const { RECLAIM_APP_ID, RECLAIM_APP_SECRET } = process.env;
  const RECLAIM_X_PROVIDER_ID = process.env.RECLAIM_X_PROVIDER_ID || X_PROVIDER_ID;
  if (!RECLAIM_APP_ID || !RECLAIM_APP_SECRET) return res.status(503).json({ error: "Reclaim is not configured" });
  const creator = String(req.query.creator ?? "");
  if (!/^0x[0-9a-fA-F]{40}$/.test(creator)) return res.status(400).json({ error: "creator must be a wallet address" });
  const r = await ReclaimProofRequest.init(RECLAIM_APP_ID, RECLAIM_APP_SECRET, RECLAIM_X_PROVIDER_ID);
  // the launch wallet goes into the signed claim, so a claim made for one launch wallet can't be reused by another
  r.setContext(creator.toLowerCase(), "sealed-dev-bond");
  return res.status(200).json({ config: r.toJsonString() });
}
