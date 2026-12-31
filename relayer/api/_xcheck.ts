// Bond helper: "Sign in with X" for the Sealed Dev Bond's account check. The dev approves read access in X's
// own app or site (no password typed anywhere), this server reads three things once (account id and handle,
// follower count, the dates of the dev's own posts and replies in the last 30 days), signs only those, tied
// to the launch wallet, revokes X's access straight away and stores nothing. The dev's browser keeps the
// signed result and proves from it in zero knowledge, so the chain sees floors, never the account. The
// signature is checked inside the bond circuit against this server's signer, fixed in the bond factory.
//
// Env: X_CLIENT_ID, X_CLIENT_SECRET (the Ghost Bond app's OAuth 2.0 keys); RELAYER_KEY (the signer is derived
// from it with a fixed label, so it is a separate key from the one that sends transactions).
import { createHmac, randomBytes, createHash, timingSafeEqual } from "node:crypto";
import { keccak256, toHex, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";

export const X_CALLBACK = "https://ghostbond.vercel.app/api/x-callback";
export const X_SCOPES = "users.read tweet.read";
export const XCHECK_DOMAIN = { name: "Ghost Bond X check", version: "1", chainId: 97 } as const;
export const XCHECK_TYPES = {
  XCheck: [
    { name: "wallet", type: "address" },
    { name: "xId", type: "uint256" },
    { name: "handleHash", type: "bytes32" },
    { name: "followers", type: "uint32" },
    { name: "post1At", type: "uint64" },
    { name: "post10At", type: "uint64" },
    { name: "checkedAt", type: "uint64" },
  ],
} as const;

export function xEnv() {
  const id = process.env.X_CLIENT_ID, secret = process.env.X_CLIENT_SECRET, rk = process.env.RELAYER_KEY;
  if (!id || !secret || !rk) return null;
  return { id, secret, signer: privateKeyToAccount(keccak256(toHex(`ghost-bond x check v1:${rk}`)) as Hex) };
}

const b64u = (b: Buffer) => b.toString("base64url");
export const newVerifier = () => b64u(randomBytes(32));
export const challengeOf = (v: string) => b64u(createHash("sha256").update(v).digest());
export const newState = () => b64u(randomBytes(16));

// The PKCE verifier, state and launch wallet ride in a short-lived signed cookie, never in a URL.
export function sealCookie(secret: string, data: object) {
  const body = b64u(Buffer.from(JSON.stringify(data)));
  const mac = b64u(createHmac("sha256", `cookie:${secret}`).update(body).digest());
  return `${body}.${mac}`;
}
export function openCookie(secret: string, raw: string | undefined): any {
  if (!raw) return null;
  const [body, mac] = raw.split(".");
  if (!body || !mac) return null;
  const want = createHmac("sha256", `cookie:${secret}`).update(body).digest();
  const got = Buffer.from(mac, "base64url");
  if (got.length !== want.length || !timingSafeEqual(got, want)) return null;
  const d = JSON.parse(Buffer.from(body, "base64url").toString());
  return Date.now() - d.t < 10 * 60 * 1000 ? d : null;
}
export const cookieOf = (header: string | undefined, name: string) =>
  (header ?? "").split(/;\s*/).find((c) => c.startsWith(name + "="))?.slice(name.length + 1);

/** X's answer, or an error with X's status (never the token or the body). */
export async function x(method: string, url: string, init: { token?: string; basic?: string; form?: Record<string, string> } = {}) {
  const headers: Record<string, string> = {};
  if (init.token) headers.authorization = `Bearer ${init.token}`;
  if (init.basic) headers.authorization = `Basic ${init.basic}`;
  if (init.form) headers["content-type"] = "application/x-www-form-urlencoded";
  const r = await fetch(url, { method, headers, body: init.form ? new URLSearchParams(init.form).toString() : undefined });
  const j = await r.json().catch(() => null);
  if (!r.ok) throw Object.assign(new Error(`X answered ${r.status}`), { status: r.status });
  return j;
}

/** Newest-first own posts and replies (reposts left out) in the 30 days before `now` (s): newest and 10th dates. */
export function activityOf(tweets: { created_at: string }[], now: number) {
  const ts = tweets.map((t) => Math.floor(Date.parse(t.created_at) / 1000)).filter((s) => s <= now && s > now - 30 * 86400).sort((a, b) => b - a);
  return { post1At: ts[0] ?? 0, post10At: ts.length >= 10 ? ts[9] : 0 };
}
