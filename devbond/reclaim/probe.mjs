// Sealed Dev Bond: does Reclaim's public attestor sign a claim with no developer account,
// and what exactly does it sign? Fetches a public Ethos score (no login, no secrets) and
// prints the claim, the signed message and the recovered attestor address.
//   node probe.mjs [x handle] [zk engine]
import { setCryptoImplementation } from "@reclaimprotocol/tls";
import { webcryptoCrypto } from "@reclaimprotocol/tls/webcrypto";
import { createClaimOnAttestor } from "@reclaimprotocol/attestor-core";
import { Wallet, keccak256, toUtf8Bytes, verifyMessage, hashMessage } from "ethers";
import { writeFileSync } from "node:fs";
setCryptoImplementation(webcryptoCrypto);

const handle = process.argv[2] || "ethos_network";
const engine = process.argv[3] || "stwo";
const ATTESTOR = process.env.RECLAIM_ATTESTOR || "wss://attestor.reclaimprotocol.org/ws";
const url = `https://api.ethos.network/api/v2/score/userkey?userkey=service:x.com:username:${handle}`;
const owner = Wallet.createRandom();
const t0 = Date.now();
const r = await createClaimOnAttestor({
  name: "http",
  params: {
    method: "GET",
    url,
    headers: { "X-Ethos-Client": "sealed-dev-bond" },
    responseMatches: [{ type: "regex", value: '"score":(?<score>[0-9]+)' }],
    responseRedactions: [{ regex: '"score":[0-9]+' }],
    body: "",
  },
  secretParams: { cookieStr: "", headers: {} },
  zkEngine: engine,
  ownerPrivateKey: owner.privateKey,
  client: { url: ATTESTOR },
});
console.log(`took ${Date.now() - t0} ms`);
if (r.error) { console.log("ERROR", JSON.stringify(r.error)); process.exit(1); }
const c = r.claim;
console.log("claim", JSON.stringify(c, null, 1));
const ctx = c.context ? JSON.stringify(JSON.parse(c.context)) : "";
const id = keccak256(toUtf8Bytes(`${c.provider}\n${c.parameters}\n${ctx}`));
const msg = [c.identifier, c.owner.toLowerCase(), String(c.timestampS), String(c.epoch)].join("\n");
const sig = "0x" + Buffer.from(r.signatures.claimSignature).toString("hex");
console.log("identifier recomputed", id, id === c.identifier ? "MATCH" : "DIFFERENT (context not canonical?)");
console.log("signed message", JSON.stringify(msg), "len", msg.length);
console.log("eip191 hash", hashMessage(msg));
console.log("signature", sig);
console.log("recovered attestor", verifyMessage(msg, sig));
console.log("attestorAddress field", r.signatures.attestorAddress);
writeFileSync("probe-claim.json", JSON.stringify({ claim: c, signature: sig, attestor: r.signatures.attestorAddress, raw: r }, (k, v) => (v instanceof Uint8Array ? "0x" + Buffer.from(v).toString("hex") : v), 1));
process.exit(0);
