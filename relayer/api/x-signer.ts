// Bond helper: the address that signs X checks (the bond factory is deployed with it). Public, no secrets.
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { xEnv } from "./_xcheck";

export default function handler(_req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  const env = xEnv();
  if (!env) return res.status(503).json({ error: "Sign in with X isn't set up yet" });
  res.status(200).json({ signer: env.signer.address });
}
