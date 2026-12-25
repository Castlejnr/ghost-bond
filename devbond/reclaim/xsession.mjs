// Sealed Dev Bond: the no-post X proof through Reclaim zkTLS.
//
//   node xsession.mjs    ask Reclaim's attestor to sign what X's own API returns to your signed-in session
//                        (the account's id, handle, follower and post counts) and save x-session.json
//
// Nothing is posted on X, and no Reclaim account is needed. Run it on your own computer, never in CI: it uses
// your X session from a browser where you are signed in. The session cookies and tokens are sent as Reclaim
// secret headers, so they are not in the signed claim at all. x-session.json still names your account, so
// keep it private: the bond proof checks it privately and only the floors reach the chain.
//
// Env: X_AUTH_TOKEN and X_CT0 (the auth_token and ct0 cookies of x.com in your browser), X_BEARER (the bearer
//      token X's web app sends; your browser's developer tools show it on any x.com API request).
// Then: node ../cli/bond.mjs prove --creator 0x.. --x-session x-session.json [--min-followers N --min-posts N]
import { writeFileSync } from "node:fs";
import { XSESSION_PARAMS } from "../cli/lib.mjs";
import { reclaimClaim } from "./claim.mjs";

for (const k of ["X_AUTH_TOKEN", "X_CT0", "X_BEARER"]) if (!process.env[k]) { console.log(`${k} is not set (see the notes at the top of this file)`); process.exit(1); }
const p = await reclaimClaim(XSESSION_PARAMS, {
  cookieStr: `auth_token=${process.env.X_AUTH_TOKEN}; ct0=${process.env.X_CT0}`,
  headers: {
    authorization: `Bearer ${process.env.X_BEARER}`,
    "x-csrf-token": process.env.X_CT0,
    "user-agent": process.env.X_USER_AGENT || "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
  },
});
const ex = JSON.parse(p.claim.context).extractedParameters;
writeFileSync("x-session.json", JSON.stringify(p, null, 2));
console.log(`Reclaim attestor ${p.attestor} signed the signed-in X account (${ex.followers_count} followers, ${ex.statuses_count} posts). Saved x-session.json.`);
console.log("Keep x-session.json private and delete it after `prove`: it names your X account.");
process.exit(0);
