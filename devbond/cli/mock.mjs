// Builds test vectors with local stand-in keys (NOT Flap's oracle, NOT Reclaim's attestor), for circuit and
// contract tests. Writes Prover.toml (with an Ethos score attestation), Prover_noethos.toml (without) and the
// JSON vector the contract tests read.
import { privateKeyToAccount, sign } from "viem/accounts";
import { writeFileSync, readFileSync } from "node:fs";
import { keccak256, toHex } from "viem";
import {
  XGENERAL_TYPES, burnTagOf, accountHashOf, bondCode, domainSeparator, proverInputs, dateToXIdBound, canonical, ethosParams, reclaimSignedText, XCHECK_DOMAIN, XCHECK_TYPES,
} from "./lib.mjs";

const oracle = privateKeyToAccount("0x" + "11".repeat(32));
const attestorKey = "0x" + "22".repeat(32);
const attestor = privateKeyToAccount(attestorKey);
const verifier = process.argv[2] || "0x236C4AF8e0674fB22a139DDE4C2A518CBA819932";
const creator = process.argv[3] || "0x1000000000000000000000000000000000000001";
const out = process.argv[4] || "../circuits/sealed_bond/Prover.toml";
const domain = { name: "XGeneralVerifier", version: "1", chainId: 97, verifyingContract: verifier };
const secret = "0x" + "ab".repeat(32);
const idSecret = "0x" + "cd".repeat(32);
const attestation = { tweetId: 1870000000000000000n, xHandle: "flapdev_test", xId: 1234567890123456789n, substring: bondCode(idSecret) };
const signature = await oracle.signTypedData({ domain, types: XGENERAL_TYPES, primaryType: "XGeneralProof", message: attestation });
const xIdMax = dateToXIdBound(new Date("2025-01-01T00:00:00Z"));

// Stand-in Reclaim claims (same format as Reclaim's attestor signs, see reclaim-ethos-real.json for a real one).
const reclaimClaim = async (parameters, extracted, timestampS) => {
  const claim = {
    provider: "http", parameters, owner: "0x" + "3c".repeat(20), timestampS, epoch: 1,
    context: canonical({ extractedParameters: extracted, providerHash: "0x" + "5e".repeat(32) }),
  };
  const { identifier, text } = reclaimSignedText(claim);
  claim.identifier = identifier;
  return { claim, signature: await attestor.signMessage({ message: text }) };
};
const score = "1650";
const ethosTimestamp = 1797900000; // s, about a day before the contract tests' clock
const ethos = await reclaimClaim(canonical(ethosParams(attestation.xHandle)), { score }, ethosTimestamp);
const minScore = 1600;

const base = { secret, idSecret, attestation, signature, creator, domainSep: domainSeparator(domain), xIdMax };
const r = await proverInputs({ ...base, ethos, minScore });
writeFileSync(out, r.toml);
// Stand-in no-post X proof: Reclaim claim of X's verify_credentials for the signed-in session. The screen
// name keeps X's own capitals; the circuit lowercases it to compare with the bonded handle.
const xTimestamp = 1797910000;
// Stand-in X check (as the bond helper signs after Sign in with X): 1250 followers, active (newest post 2 days
// before the check, 10th newest 20 days before it).
const xChecker = privateKeyToAccount("0x" + "44".repeat(32));
const xc = { wallet: creator, xId: attestation.xId, handle: attestation.xHandle, followers: 1250, post1At: xTimestamp - 2 * 86400, post10At: xTimestamp - 20 * 86400, checkedAt: xTimestamp };
const xcSig = await xChecker.signTypedData({ domain: XCHECK_DOMAIN, types: XCHECK_TYPES, primaryType: "XCheck", message: { ...xc, xId: BigInt(xc.xId), handleHash: keccak256(toHex(xc.handle)), post1At: BigInt(xc.post1At), post10At: BigInt(xc.post10At), checkedAt: BigInt(xc.checkedAt) } });
const xSession = { v: 1, ...xc, xId: xc.xId.toString(), signer: xChecker.address, sig: xcSig };
const rx = await proverInputs({ ...base, attestation: null, signature: null, xSession, minFollowers: 1000, minPosts: 10, ethos, minScore });
writeFileSync(out.replace(/Prover\.toml$/, "Prover_xsession.toml"), rx.toml);
if (rx.commitment !== r.commitment) throw new Error("no-post path should seal the same account");

// A real Reclaim claim (Reclaim's public attestor, Ethos score of the public @ethos_network account) through
// the same circuit: the post path uses the stand-in oracle for that handle, the Ethos part is the real claim.
const real = JSON.parse(readFileSync(new URL("./reclaim-ethos-real.json", import.meta.url)));
const realAtt = { ...attestation, xHandle: "ethos_network" };
const realSig = await oracle.signTypedData({ domain, types: XGENERAL_TYPES, primaryType: "XGeneralProof", message: realAtt });
const rr = await proverInputs({ ...base, attestation: realAtt, signature: realSig, ethos: real, minScore: 2000 });
if (rr.ethos.attestor !== "0x244897572368Eadf65bfBc5aec98D8e5443a9072") throw new Error("real claim should come from Reclaim's attestor");
writeFileSync(out.replace(/Prover\.toml$/, "Prover_reclaim_real.toml"), rr.toml);

const r0 = await proverInputs(base);
writeFileSync(out.replace(/Prover\.toml$/, "Prover_noethos.toml"), r0.toml);
const hex32 = (x) => "0x" + x.toString(16).padStart(64, "0");
const vec = {
  oracle: oracle.address, verifier, creator, secret,
  attestation: { ...attestation, tweetId: attestation.tweetId.toString(), xId: attestation.xId.toString() },
  signature, domainSep: domainSeparator(domain), xIdMax: xIdMax.toString(), commitment: hex32(r.commitment),
  idSecret, repId: hex32(r.repId), burnedRoot: r.burnedRoot,
  ethosAttestor: attestor.address, ethosMinScore: minScore, ethosTimestamp: String(ethosTimestamp * 1000),
  xSessionTimestamp: String(xTimestamp * 1000), minFollowers: 1000, minPosts: 10, xChecker: xChecker.address,
  burnTag: burnTagOf(attestation.xId).toString(), accountHash: accountHashOf(attestation.xId, attestation.xHandle),
};
if (r.ethos.attestor !== attestor.address) throw new Error("attestor mismatch");
writeFileSync(process.argv[5] || "test-vector.json", JSON.stringify(vec, null, 2));
console.log(JSON.stringify(vec, null, 2));
