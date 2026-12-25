// Sealed Dev Bond: Ethos score of an X handle through Reclaim zkTLS.
//
//   node ethos.mjs <x handle>     ask Reclaim's attestor to sign Ethos's public score for that handle and save
//                                 ethos-claim.json for `bond.mjs prove --ethos ethos-claim.json --min-score N`
//
// Ethos's score API is public, so this needs no login and no secrets. ethos-claim.json names the handle, so
// keep it private: the bond proof checks it privately and only "score >= N" reaches the chain.
import { writeFileSync } from "node:fs";
import { ethosParams } from "../cli/lib.mjs";
import { reclaimClaim } from "./claim.mjs";

const handle = String(process.argv[2] || "").replace(/^@/, "").toLowerCase();
if (!/^[a-z0-9_]{1,15}$/.test(handle)) { console.log("usage: node ethos.mjs <x handle>"); process.exit(1); }
const p = await reclaimClaim(ethosParams(handle));
const score = JSON.parse(p.claim.context).extractedParameters.score;
writeFileSync(process.env.OUT || "ethos-claim.json", JSON.stringify(p, null, 2));
console.log(`Reclaim attestor ${p.attestor} signed an Ethos score of ${score}. Saved ${process.env.OUT || "ethos-claim.json"}.`);
process.exit(0);
