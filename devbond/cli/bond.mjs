#!/usr/bin/env node
// Sealed Dev Bond: dev-side helper.
//
//   node bond.mjs secret                         new bond secret + the line to tweet
//   node bond.mjs attest <tweetId>               ask Flap's X Verifier oracle to attest that tweet (chain 97)
//   node bond.mjs prove --creator 0x.. --before 2025-01-01
//                                                build the zero-knowledge bond proof (needs nargo + bb).
//                                                --before sets the account age you prove: an older date
//                                                (e.g. 1 or 3 years back) shows a stronger age on the page.
//                                                --ethos ethos-attestation.json --min-score 1200 adds a private
//                                                Ethos score floor (attestation from devbond/primus/ethos.mjs).
//   node bond.mjs exit-args                      the arguments for earlyExit (this REVEALS the X account)
//
// Files (all in the working folder, keep bond-secret.json and bond-identity.json private):
//   bond-secret.json    one per launch, opens this bond
//   bond-identity.json  made once, reuse it for every launch from the same X account: it ties your
//                       launches to one sealed track record (bonds kept and broken) without naming you
//   attestation.json, bond-proof.json
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createPublicClient, http, parseAbi, getAddress, toHex } from "viem";
import { bscTestnet } from "viem/chains";
import {
  newSecret, bondSubstring, proverInputs, domainSeparator, attestationDigest, dateToXIdBound, xIdToDate,
  XGENERAL_TYPEHASH,
} from "./lib.mjs";
import { recoverAddress } from "viem";

const X_VERIFIER = "0x236C4AF8e0674fB22a139DDE4C2A518CBA819932"; // BSC Testnet
const FACTORY = process.env.BOND_FACTORY || "0xC8196E45025e4654127f27675B82598C6a79b413"; // see devbond/DEPLOYMENTS.md
const ORACLE_API = "https://verifyx.taxed.fun/prove";
const RPC = process.env.BSC_TESTNET_RPC_URL || "https://data-seed-prebsc-1-s1.bnbchain.org:8545";
const CIRCUIT = new URL("../circuits/sealed_bond/", import.meta.url).pathname;
const args = process.argv.slice(2);
const flag = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const read = (f) => JSON.parse(readFileSync(f, "utf8"));

const client = () => createPublicClient({ chain: bscTestnet, transport: http(RPC) });
const burnAbi = parseAbi([
  "function burnList() view returns (address)",
  "function findLow(uint128 xId) view returns (uint32 index, bool listed)",
  "function witness(uint128 xId) view returns (bool listed, uint32 lowIndex, (uint128 value, uint32 nextIndex, uint128 nextValue) low, uint256[10] path, uint256 currentRoot)",
]);
const abi = parseAbi([
  "function oracleKey() view returns (address)",
  "function eip712Domain() view returns (bytes1 fields, string name, string version, uint256 chainId, address verifyingContract, bytes32 salt, uint256[] extensions)",
]);

/** The verifier's EIP-712 domain separator: EIP-5267 if it has it, else the one that recovers the oracle. */
async function resolveDomain(att, sig) {
  const c = client();
  const oracle = await c.readContract({ address: X_VERIFIER, abi, functionName: "oracleKey" });
  try {
    const [, name, version, chainId, verifyingContract] = await c.readContract({ address: X_VERIFIER, abi, functionName: "eip712Domain" });
    const d = domainSeparator({ name, version, chainId, verifyingContract });
    if (getAddress(await recoverAddress({ hash: attestationDigest(d, att), signature: sig })) === getAddress(oracle)) return { d, oracle };
  } catch {}
  for (const name of ["XGeneralVerifier", "XVerifier", "FlapXVerifier", "Flap X Verifier", "XGeneralProof", "Flap"]) {
    for (const version of ["1", "2", "1.0", "1.0.0"]) {
      const d = domainSeparator({ name, version, chainId: 97, verifyingContract: X_VERIFIER });
      if (getAddress(await recoverAddress({ hash: attestationDigest(d, att), signature: sig })) === getAddress(oracle)) return { d, oracle, name, version };
    }
  }
  throw new Error("could not match the X Verifier's EIP-712 domain; pass --domain 0x...");
}

const cmd = args[0];
if (cmd === "secret") {
  if (existsSync("bond-secret.json") && !args.includes("--force")) throw new Error("bond-secret.json exists (use --force to replace)");
  const secret = newSecret();
  writeFileSync("bond-secret.json", JSON.stringify({ secret }, null, 2));
  console.log("Saved bond-secret.json. Keep it private and backed up: it is the only way to open the bond.\n");
  console.log("Post this from the X account you are bonding (the code must appear exactly as written):\n");
  console.log(`Bonding my X account to a Flap launch 🦋 ${bondSubstring(secret)}`);
  console.log("\nThe code says nothing about which launch. You can delete the tweet once it is attested.");
  if (!existsSync("bond-identity.json")) {
    writeFileSync("bond-identity.json", JSON.stringify({ idSecret: newSecret() }, null, 2));
    console.log("\nAlso made bond-identity.json. Keep it and reuse it for later launches: your kept bonds build one sealed track record.");
  }
} else if (cmd === "attest") {
  const tweetId = args[1];
  if (!/^\d+$/.test(tweetId || "")) throw new Error("usage: attest <numeric tweet id>");
  const { secret } = read("bond-secret.json");
  const res = await fetch(`${ORACLE_API}?chain_id=97`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ tweet_id: tweetId, substring: bondSubstring(secret) }),
  });
  const j = await res.json();
  if (!res.ok) throw new Error(`oracle ${res.status}: ${JSON.stringify(j)}`);
  if (Number(j.chain_id) !== 97 || getAddress(j.verifier_address) !== getAddress(X_VERIFIER)) throw new Error("attestation is for another chain/verifier");
  const att = { tweetId: j.tweet_id, xHandle: j.x_handle, xId: j.x_id, substring: j.substring, signature: j.signature };
  writeFileSync("attestation.json", JSON.stringify(att, null, 2));
  const born = xIdToDate(att.xId);
  console.log(`Attested @${att.xHandle} (account created ${born ? "about " + born.toISOString().slice(0, 10) : "before 2013"}). Saved attestation.json.`);
} else if (cmd === "prove") {
  const creator = getAddress(flag("--creator"));
  const before = new Date(flag("--before", new Date(Date.now() - 31 * 864e5).toISOString()));
  const { secret } = read("bond-secret.json");
  if (!existsSync("bond-identity.json")) writeFileSync("bond-identity.json", JSON.stringify({ idSecret: newSecret() }, null, 2));
  const { idSecret } = read("bond-identity.json");
  const a = read("attestation.json");
  const att = { tweetId: BigInt(a.tweetId), xHandle: a.xHandle, xId: BigInt(a.xId), substring: a.substring };
  const { d } = flag("--domain") ? { d: flag("--domain") } : await resolveDomain(att, a.signature);
  const xIdMax = dateToXIdBound(before);
  const ethosFile = flag("--ethos");
  const ethos = ethosFile ? read(ethosFile) : null;
  const minScore = Number(flag("--min-score", "0"));
  if (ethos && !(minScore >= 1 && minScore <= 2800)) throw new Error("--min-score 1..2800 is needed with --ethos");
  // the burned list: the proof shows this account is not on it (a burned account can't start a fresh record)
  const factory = flag("--factory", FACTORY);
  const bl = await client().readContract({ address: factory, abi: burnAbi, functionName: "burnList" });
  const [listed, lowIndex, low, path, root] = await client().readContract({ address: bl, abi: burnAbi, functionName: "witness", args: [att.xId] });
  if (listed) throw new Error("this X account broke a bond before: it is on the burned list and can't bond again");
  const burned = { lowValue: low.value, lowNextIndex: BigInt(low.nextIndex), lowNextValue: low.nextValue, lowIndex: Number(lowIndex), path: path.map((x) => toHex(x, { size: 32 })), root: toHex(root, { size: 32 }) };
  const r = await proverInputs({ secret, idSecret, ethos, minScore, burned, attestation: att, signature: a.signature, creator, domainSep: d, xIdMax });
  writeFileSync(CIRCUIT + "Prover.toml", r.toml);
  const nargo = process.env.NARGO || "nargo", bb = process.env.BB || "bb";
  execFileSync(nargo, ["execute"], { cwd: CIRCUIT, stdio: "inherit" });
  execFileSync(bb, ["prove", "-b", "target/sealed_bond.json", "-w", "target/sealed_bond.gz", "-o", "target/proof", "--write_vk", "-t", "evm"], { cwd: CIRCUIT, stdio: "inherit" });
  const proof = toHex(readFileSync(CIRCUIT + "target/proof/proof"));
  const out = { creator, commitment: toHex(r.commitment, { size: 32 }), repId: toHex(r.repId, { size: 32 }), ethosMinScore: r.ethos?.minScore ?? 0, ethosTimestamp: r.ethos?.timestamp ?? "0", burnedRoot: r.burnedRoot, xIdMax: xIdMax.toString(), accountBefore: before.toISOString(), domain: d, oracle: r.oracleAddr, proof };
  writeFileSync("bond-proof.json", JSON.stringify(out, null, 2));
  console.log(`Saved bond-proof.json. Paste it into the Sealed Bond app to post the bond (creator ${creator}).`);
} else if (cmd === "exit-args") {
  const { secret } = read("bond-secret.json");
  const a = read("attestation.json");
  console.log("WARNING: calling earlyExit with these publishes your X account on-chain for good.\n");
  const bl = await client().readContract({ address: flag("--factory", FACTORY), abi: burnAbi, functionName: "burnList" });
  const [burnLowIndex] = await client().readContract({ address: bl, abi: burnAbi, functionName: "findLow", args: [BigInt(a.xId)] });
  console.log(JSON.stringify({ proof: { tweetId: a.tweetId, xHandle: a.xHandle, xId: a.xId, substring: a.substring }, signature: a.signature, secret, burnLowIndex }, null, 2));
} else {
  console.log(readFileSync(new URL(import.meta.url)).toString().split("\n").slice(1, 12).join("\n"));
}
void XGENERAL_TYPEHASH;
