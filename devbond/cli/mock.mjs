// Builds a test vector with a local stand-in oracle key (NOT Flap's), for circuit and contract tests.
import { privateKeyToAccount } from "viem/accounts";
import { writeFileSync } from "node:fs";
import { XGENERAL_TYPES, bondSubstring, domainSeparator, proverInputs, dateToXIdBound } from "./lib.mjs";

const oracle = privateKeyToAccount("0x" + "11".repeat(32));
const verifier = process.argv[2] || "0x236C4AF8e0674fB22a139DDE4C2A518CBA819932";
const creator = process.argv[3] || "0x1000000000000000000000000000000000000001";
const out = process.argv[4] || "../circuits/sealed_bond/Prover.toml";
const domain = { name: "XGeneralVerifier", version: "1", chainId: 97, verifyingContract: verifier };
const secret = "0x" + "ab".repeat(32);
const idSecret = "0x" + "cd".repeat(32);
const attestation = { tweetId: 1870000000000000000n, xHandle: "flapdev_test", xId: 1234567890123456789n, substring: bondSubstring(secret) };
const signature = await oracle.signTypedData({ domain, types: XGENERAL_TYPES, primaryType: "XGeneralProof", message: attestation });
const xIdMax = dateToXIdBound(new Date("2025-01-01T00:00:00Z"));
const r = await proverInputs({ secret, idSecret, attestation, signature, creator, domainSep: domainSeparator(domain), xIdMax });
writeFileSync(out, r.toml);
const vec = { oracle: oracle.address, verifier, creator, secret, attestation: { ...attestation, tweetId: attestation.tweetId.toString(), xId: attestation.xId.toString() }, signature, domainSep: domainSeparator(domain), xIdMax: xIdMax.toString(), commitment: "0x" + r.commitment.toString(16).padStart(64, "0"), idSecret, repId: "0x" + r.repId.toString(16).padStart(64, "0") };
writeFileSync(process.argv[5] || "test-vector.json", JSON.stringify(vec, null, 2));
console.log(JSON.stringify(vec, null, 2));
