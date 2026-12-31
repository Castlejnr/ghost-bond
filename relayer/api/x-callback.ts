// Bond helper: X sends the dev back here after they approve. Reads the account once, signs only what the bond
// needs (tied to the launch wallet), revokes X's access, stores nothing, and hands the signed result to the
// dev's page in the URL fragment (which browsers never send to a server).
import type { VercelRequest, VercelResponse } from "@vercel/node";
import { keccak256, toHex } from "viem";
import { X_CALLBACK, XCHECK_DOMAIN, XCHECK_TYPES, activityOf, cookieOf, openCookie, x, xEnv } from "./_xcheck";

const back = (res: VercelResponse, frag: string) => res.redirect(302, `/bond/#${frag}`);

export default async function handler(req: VercelRequest, res: VercelResponse) {
  res.setHeader("cache-control", "no-store");
  res.setHeader("set-cookie", "gbx=; Path=/api/x-callback; Max-Age=0; HttpOnly; Secure; SameSite=Lax");
  const env = xEnv();
  if (!env) return back(res, "xerror=not-set-up");
  if (req.query.error) return back(res, "xerror=declined");
  const c = openCookie(env.secret, cookieOf(req.headers.cookie, "gbx"));
  if (!c || req.query.state !== c.s || typeof req.query.code !== "string") return back(res, "xerror=expired");
  const basic = Buffer.from(`${env.id}:${env.secret}`).toString("base64");
  let token = "";
  try {
    const tok = await x("POST", "https://api.x.com/2/oauth2/token", {
      basic, form: { grant_type: "authorization_code", code: req.query.code, redirect_uri: X_CALLBACK, code_verifier: c.v },
    });
    token = tok.access_token;
    const me = (await x("GET", "https://api.x.com/2/users/me?user.fields=public_metrics", { token })).data;
    const now = Math.floor(Date.now() / 1000);
    const since = new Date((now - 30 * 86400) * 1000).toISOString().replace(/\.\d+Z$/, "Z");
    const tl = await x("GET", `https://api.x.com/2/users/${me.id}/tweets?max_results=10&exclude=retweets&tweet.fields=created_at&start_time=${since}`, { token });
    const { post1At, post10At } = activityOf(tl.data ?? [], now);
    const handle = String(me.username).toLowerCase();
    const msg = {
      wallet: c.w as `0x${string}`, xId: BigInt(me.id), handleHash: keccak256(toHex(handle)),
      followers: Math.min(Number(me.public_metrics?.followers_count ?? 0), 2 ** 32 - 1), post1At: BigInt(post1At), post10At: BigInt(post10At), checkedAt: BigInt(now),
    };
    const sig = await env.signer.signTypedData({ domain: XCHECK_DOMAIN, types: XCHECK_TYPES, primaryType: "XCheck", message: msg });
    const out = { v: 1, wallet: msg.wallet, xId: me.id, handle, followers: msg.followers, post1At, post10At, checkedAt: now, signer: env.signer.address, sig };
    return back(res, "xcheck=" + Buffer.from(JSON.stringify(out)).toString("base64url"));
  } catch (e: any) {
    return back(res, `xerror=x-${e?.status ?? "failed"}`);
  } finally {
    // X's access ends now, whatever happened above
    if (token) await x("POST", "https://api.x.com/2/oauth2/revoke", { basic, form: { token, token_type_hint: "access_token" } }).catch(() => {});
  }
}
