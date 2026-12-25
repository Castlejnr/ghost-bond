// Asks Reclaim's public attestor for a signed claim. No developer account is needed: the claim's owner is a
// fresh throwaway key, and the bond circuit only checks the attestor's signature.
import { setCryptoImplementation } from "@reclaimprotocol/tls";
import { webcryptoCrypto } from "@reclaimprotocol/tls/webcrypto";
import { createClaimOnAttestor } from "@reclaimprotocol/attestor-core";
import { Wallet } from "ethers";
import { RECLAIM_ATTESTOR_URL, canonical, reclaimSignedText } from "../cli/lib.mjs";
setCryptoImplementation(webcryptoCrypto);

/** Returns { claim, signature, attestor } for the request `params` (its canonical JSON is what gets signed). */
export async function reclaimClaim(params, secretParams = { cookieStr: "", headers: {} }, engine = process.env.ZK_ENGINE || "stwo") {
  const r = await createClaimOnAttestor({
    name: "http",
    params: structuredClone(params),
    secretParams,
    zkEngine: engine,
    ownerPrivateKey: Wallet.createRandom().privateKey,
    client: { url: process.env.RECLAIM_ATTESTOR || RECLAIM_ATTESTOR_URL },
  });
  if (r.error) throw new Error(`Reclaim attestor refused the claim: ${r.error.message ?? JSON.stringify(r.error)}`);
  const claim = r.claim;
  if (claim.parameters !== canonical(params)) throw new Error("the attestor signed different request parameters than the bond circuit expects");
  reclaimSignedText(claim); // checks the identifier
  const signature = "0x" + Buffer.from(r.signatures.claimSignature).toString("hex");
  return { claim, signature, attestor: r.signatures.attestorAddress };
}
