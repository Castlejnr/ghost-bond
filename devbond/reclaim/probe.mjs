// Sealed Dev Bond: checks, with no secrets, that Reclaim's public attestor signs claims in exactly the format
// the bond circuit rebuilds:
//   1. a real Ethos claim (public score API) for a public handle, verified with the circuit's own JS checks;
//   2. the X request's shape: empty public headers with the user agent sent as a secret header, which is how
//      xsession.mjs sends X's session, so the signed parameters keep "headers":{}.
//   node probe.mjs [public x handle]
import { ethosInputs, ethosParams, canonical } from "../cli/lib.mjs";
import { reclaimClaim } from "./claim.mjs";

const handle = (process.argv[2] || "ethos_network").toLowerCase();
const t0 = Date.now();
const p = await reclaimClaim(ethosParams(handle));
const e = await ethosInputs(p, handle, 0);
console.log(`1. Ethos claim for @${handle}: score ${e.score}, attestor 0x${e.attestor.toString(16)}, ${Date.now() - t0} ms`);
console.log(JSON.stringify(p));
const shape = { ...ethosParams(handle), headers: {} };
const q = await reclaimClaim(shape, { cookieStr: "", headers: { "User-Agent": "Mozilla/5.0", "X-Ethos-Client": "sealed-dev-bond" } });
console.log(`2. secret-header shape: parameters ${q.claim.parameters === canonical(shape) ? "match" : "DIFFER"} (headers ${JSON.stringify(JSON.parse(q.claim.parameters).headers)})`);
process.exit(0);
