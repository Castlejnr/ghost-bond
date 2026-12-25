// Builds test vectors with local stand-in keys (NOT Flap's oracle, NOT a Primus attestor), for circuit and
// contract tests. Writes Prover.toml (with an Ethos score attestation), Prover_noethos.toml (without) and the
// JSON vector the contract tests read.
import { privateKeyToAccount, sign } from "viem/accounts";
import { writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { keccak256, bytesToHex } from "viem";
import {
  XGENERAL_TYPES, burnTagOf, accountHashOf, bondCode, domainSeparator, proverInputs, dateToXIdBound, primusPacked, ETHOS_URL_PREFIX, XSESSION_URL,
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

// Stand-in Primus attestation of Ethos's score for the same handle, in Primus's packed format.
const score = "1650";
const ethosAtt = {
  recipient: creator,
  request: [{ url: ETHOS_URL_PREFIX + attestation.xHandle, header: {}, method: "GET", body: "" }],
  responseResolves: [{ oneUrlResponseResolve: [{ keyName: "score", parseType: "json", parsePath: "$.score" }] }],
  data: JSON.stringify({ score: createHash("sha256").update(score).digest("hex") }),
  attConditions: JSON.stringify([[{ op: "SHA256_EX", field: "score" }]]),
  timestamp: 1797900000000, // ms, about a day before the contract tests' clock
  additionParams: JSON.stringify({ algorithmType: "proxytls" }),
};
const sig = await sign({ hash: keccak256(bytesToHex(primusPacked(ethosAtt))), privateKey: attestorKey, to: "hex" });
const ethos = { verification_type: ["HASH_COMPARISON"], public_data: [{ attestation: ethosAtt, signature: sig }], private_data: [{ id: "score", content: score }] };
const minScore = 1600;

const base = { secret, idSecret, attestation, signature, creator, domainSep: domainSeparator(domain), xIdMax };
const r = await proverInputs({ ...base, ethos, minScore });
writeFileSync(out, r.toml);
// Stand-in no-post X proof: Primus attestation of X's verify_credentials for the signed-in session.
const sha = (x) => createHash("sha256").update(x).digest("hex");
const xsAtt = {
  recipient: creator,
  request: [{ url: XSESSION_URL, header: { cookie: "auth_token=stand-in; ct0=stand-in", "x-csrf-token": "stand-in" }, method: "GET", body: "" }],
  responseResolves: [{ oneUrlResponseResolve: [
    { keyName: "id_str", parseType: "json", parsePath: "$.id_str" },
    { keyName: "screen_name", parseType: "json", parsePath: "$.screen_name" },
    { keyName: "followers_count", parseType: "json", parsePath: "$.followers_count" },
    { keyName: "statuses_count", parseType: "json", parsePath: "$.statuses_count" },
  ] }],
  data: JSON.stringify({ id_str: sha(attestation.xId.toString()), screen_name: sha(attestation.xHandle), followers_count: sha("1250"), statuses_count: sha("3400") }),
  attConditions: JSON.stringify([[{ op: "SHA256_EX", field: "id_str" }, { op: "SHA256_EX", field: "screen_name" }, { op: "SHA256_EX", field: "followers_count" }, { op: "SHA256_EX", field: "statuses_count" }]]),
  timestamp: 1797910000000,
  additionParams: JSON.stringify({ algorithmType: "proxytls" }),
};
const xsSig = await sign({ hash: keccak256(bytesToHex(primusPacked(xsAtt))), privateKey: attestorKey, to: "hex" });
const xSession = { public_data: [{ attestation: xsAtt, signature: xsSig }], private_data: [{ id: "id_str", content: attestation.xId.toString() }, { id: "screen_name", content: attestation.xHandle }, { id: "followers_count", content: "1250" }, { id: "statuses_count", content: "3400" }] };
const rx = await proverInputs({ ...base, attestation: null, signature: null, xSession, oracle: oracle.address, minFollowers: 1000, minPosts: 500 });
writeFileSync(out.replace(/Prover\.toml$/, "Prover_xsession.toml"), rx.toml);
if (rx.commitment !== r.commitment) throw new Error("no-post path should seal the same account");

const r0 = await proverInputs(base);
writeFileSync(out.replace(/Prover\.toml$/, "Prover_noethos.toml"), r0.toml);
const hex32 = (x) => "0x" + x.toString(16).padStart(64, "0");
const vec = {
  oracle: oracle.address, verifier, creator, secret,
  attestation: { ...attestation, tweetId: attestation.tweetId.toString(), xId: attestation.xId.toString() },
  signature, domainSep: domainSeparator(domain), xIdMax: xIdMax.toString(), commitment: hex32(r.commitment),
  idSecret, repId: hex32(r.repId), burnedRoot: r.burnedRoot,
  ethosAttestor: attestor.address, ethosMinScore: minScore, ethosTimestamp: String(ethosAtt.timestamp),
  xSessionTimestamp: String(xsAtt.timestamp), minFollowers: 1000, minPosts: 500,
  burnTag: burnTagOf(attestation.xId).toString(), accountHash: accountHashOf(attestation.xId, attestation.xHandle),
};
if (r.ethos.attestor !== attestor.address) throw new Error("attestor mismatch");
writeFileSync(process.argv[5] || "test-vector.json", JSON.stringify(vec, null, 2));
console.log(JSON.stringify(vec, null, 2));
