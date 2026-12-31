// Bond helper: starts "Sign in with X" for a launch wallet. GET ?wallet=0x… redirects to X's own approve screen.
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { X_CALLBACK, X_SCOPES, challengeOf, newState, newVerifier, sealCookie, xEnv } from "./_xcheck";

export default function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  const env = xEnv();
  if (!env) return res.status(503).send("Sign in with X isn't set up on this server yet.");
  const wallet = String(req.query.wallet ?? "");
  if (!/^0x[0-9a-fA-F]{40}$/.test(wallet)) return res.status(400).send("wallet must be a wallet address");
  const verifier = newVerifier(), state = newState();
  res.setHeader("set-cookie", `gbx=${sealCookie(env.secret, { v: verifier, s: state, w: wallet.toLowerCase(), t: Date.now() })}; Path=/api/x-callback; Max-Age=600; HttpOnly; Secure; SameSite=Lax`);
  const q = new URLSearchParams({
    response_type: "code", client_id: env.id, redirect_uri: X_CALLBACK, scope: X_SCOPES, state,
    code_challenge: challengeOf(verifier), code_challenge_method: "S256",
  });
  res.redirect(302, `https://x.com/i/oauth2/authorize?${q}`);
}
