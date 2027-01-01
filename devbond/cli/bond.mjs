#!/usr/bin/env node
// Sealed Dev Bond: dev-side helper.
//
//   node bond.mjs identity                       make bond-identity.json (once) and print the 8-word code to post
//   node bond.mjs attest <tweetId>               ask Flap's X Verifier oracle to attest that tweet (chain 97)
//   node bond.mjs prove --creator 0x.. --before 2025-01-01
//                                                build the zero-knowledge bond proof (needs nargo + bb).
//                                                --before sets the account age you prove: an older date
//                                                (e.g. 1 or 3 years back) shows a stronger age on the page.
//                                                --ethos ethos-claim.json --min-score 1200 adds a private
//                                                Ethos score floor (Reclaim claim from devbond/reclaim/ethos.mjs).
//                                                --x-session x-session.json proves the X account with no post at
//                                                all: a Reclaim claim of X's own API for your signed-in
//                                                session (from devbond/reclaim/xsession.mjs). No attestation.json
//                                                is needed then. With it, --min-followers N and --min-posts N
//                                                prove the account clears those floors (the counts stay private).
//   node bond.mjs exit-args                      the arguments for an early exit (earlyExit REVEALS the X account)
//
// Files (all in the working folder, keep bond-identity.json and bond-secret.json private):
//   bond-identity.json  made once per X account. It picks your 8-word code (post it once, ever) and ties
//                       your launches to one sealed track record without naming you
//   attestation.json    the X Verifier's signature over that post. Get it once; delete the post afterwards:
//                       every later launch reuses this file, so no post lines up in time with a launch
//   bond-secret.json    one per launch (made by prove), opens that launch's commitment on an early exit
//   bond-proof.json
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createPublicClient, http, parseAbi, getAddress, toHex } from "viem";
import { bscTestnet } from "viem/chains";
import {
  newSecret, bondCode, proverInputs, burnTagOf, xSessionInputs, domainSeparator, attestationDigest, dateToXIdBound, xIdToDate,
  XGENERAL_TYPEHASH,
} from "./lib.mjs";
import { recoverAddress } from "viem";

const X_VERIFIER = "0x236C4AF8e0674fB22a139DDE4C2A518CBA819932"; // BSC Testnet
const FACTORY = process.env.BOND_FACTORY || "0x98ee617b93044BB65b24d9b793b9086E986E0779"; // see devbond/DEPLOYMENTS.md
const ORACLE_API = "https://verifyx.taxed.fun/prove";
const RPC = process.env.BSC_TESTNET_RPC_URL || "https://data-seed-prebsc-1-s1.bnbchain.org:8545";
const CIRCUIT = new URL("../circuits/sealed_bond/", import.meta.url).pathname;
const args = process.argv.slice(2);
const flag = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const read = (f) => JSON.parse(readFileSync(f, "utf8"));

const client = () => createPublicClient({ chain: bscTestnet, transport: http(RPC) });
const burnAbi = parseAbi([
  "function burnList() view returns (address)",
  "function findLow(uint128 tag) view returns (uint32 index, bool listed)",
  "function witness(uint128 tag) view returns (bool listed, uint32 lowIndex, (uint128 value, uint32 nextIndex, uint128 nextValue) low, uint256[10] path, uint256 currentRoot)",
]);
const abi = parseAbi([
  "function oracleKey() view returns (address)",
  "function attestDomain() view returns (bytes32)",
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
if (cmd === "identity" || cmd === "secret") {
  if (!existsSync("bond-identity.json")) writeFileSync("bond-identity.json", JSON.stringify({ idSecret: newSecret() }, null, 2));
  const { idSecret } = read("bond-identity.json");
  console.log("bond-identity.json is your sealed identity: keep it private and backed up, and reuse it for every launch.\n");
  console.log("Post these 8 words once from the X account you are bonding, inside any normal post, exactly as written:\n");
  console.log(`  ${bondCode(idSecret)}`);
  console.log("\nThere is no label, so nobody can search X for bond posts. After `attest`, delete the post: every later");
  console.log("launch reuses attestation.json, so no post ever lines up with a launch.");
} else if (cmd === "attest") {
  const tweetId = args[1];
  if (!/^\d+$/.test(tweetId || "")) throw new Error("usage: attest <numeric tweet id>");
  const { idSecret } = read("bond-identity.json");
  const res = await fetch(`${ORACLE_API}?chain_id=97`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ tweet_id: tweetId, substring: bondCode(idSecret) }),
  });
  const j = await res.json();
  if (!res.ok) throw new Error(`oracle ${res.status}: ${JSON.stringify(j)}`);
  if (Number(j.chain_id) !== 97 || getAddress(j.verifier_address) !== getAddress(X_VERIFIER)) throw new Error("attestation is for another chain/verifier");
  const att = { tweetId: j.tweet_id, xHandle: j.x_handle, xId: j.x_id, substring: j.substring, signature: j.signature };
  writeFileSync("attestation.json", JSON.stringify(att, null, 2));
  const born = xIdToDate(att.xId);
  console.log(`Attested @${att.xHandle} (account created ${born ? "about " + born.toISOString().slice(0, 10) : "before 2013"}). Saved attestation.json.`);
  console.log("You can delete the post now. Keep attestation.json with bond-identity.json for later launches.");
} else if (cmd === "prove") {
  const creator = getAddress(flag("--creator"));
  const before = new Date(flag("--before", new Date(Date.now() - 31 * 864e5).toISOString()));
  // a fresh per-launch secret: launches from the same account can't be linked through their commitments
  if (existsSync("bond-secret.json") && !args.includes("--new-launch")) throw new Error("bond-secret.json exists from an earlier launch: move it away (it opens that launch) or pass --new-launch");
  const secret = newSecret();
  const { idSecret } = read("bond-identity.json");
  const sessionFile = flag("--x-session");
  const xSession = sessionFile ? read(sessionFile) : null;
  let att, a = null, d, oracle = null;
  if (xSession) {
    const xs = await xSessionInputs(xSession);
    att = { tweetId: 0n, xHandle: xs.xHandle, xId: xs.xId, substring: "" };
    d = await client().readContract({ address: flag("--factory", FACTORY), abi, functionName: "attestDomain" });
    oracle = await client().readContract({ address: X_VERIFIER, abi, functionName: "oracleKey" });
  } else {
    a = read("attestation.json");
    att = { tweetId: BigInt(a.tweetId), xHandle: a.xHandle, xId: BigInt(a.xId), substring: a.substring };
    ({ d } = flag("--domain") ? { d: flag("--domain") } : await resolveDomain(att, a.signature));
  }
  // the account goes in the private secret file too, so an exit never needs the post or the session again
  writeFileSync(`bond-secret.json`, JSON.stringify({ secret, creator, xHandle: att.xHandle, xId: att.xId.toString() }, null, 2));
  const xIdMax = dateToXIdBound(before);
  const ethosFile = flag("--ethos");
  const ethos = ethosFile ? read(ethosFile) : null;
  const minScore = Number(flag("--min-score", "0"));
  if (ethos && !(minScore >= 1 && minScore <= 2800)) throw new Error("--min-score 1..2800 is needed with --ethos");
  // the burned list: the proof shows this account is not on it (a burned account can't start a fresh record)
  const factory = flag("--factory", FACTORY);
  const bl = await client().readContract({ address: factory, abi: burnAbi, functionName: "burnList" });
  const [listed, lowIndex, low, path, root] = await client().readContract({ address: bl, abi: burnAbi, functionName: "witness", args: [burnTagOf(att.xId)] });
  if (listed) throw new Error("this X account broke a bond before: it is on the burned list and can't bond again");
  const burned = { lowValue: low.value, lowNextIndex: BigInt(low.nextIndex), lowNextValue: low.nextValue, lowIndex: Number(lowIndex), path: path.map((x) => toHex(x, { size: 32 })), root: toHex(root, { size: 32 }) };
  const r = await proverInputs({ secret, idSecret, ethos, minScore, burned, attestation: xSession ? null : att, signature: a?.signature, xSession, oracle, minFollowers: Number(flag("--min-followers", "0")), minPosts: Number(flag("--min-posts", "0")), creator, domainSep: d, xIdMax });
  writeFileSync(CIRCUIT + "Prover.toml", r.toml);
  const nargo = process.env.NARGO || "nargo", bb = process.env.BB || "bb";
  execFileSync(nargo, ["execute"], { cwd: CIRCUIT, stdio: "inherit" });
  execFileSync(bb, ["prove", "-b", "target/sealed_bond.json", "-w", "target/sealed_bond.gz", "-o", "target/proof", "--write_vk", "-t", "evm"], { cwd: CIRCUIT, stdio: "inherit" });
  const proof = toHex(readFileSync(CIRCUIT + "target/proof/proof"));
  const out = { creator, commitment: toHex(r.commitment, { size: 32 }), repId: toHex(r.repId, { size: 32 }), ethosMinScore: r.ethos?.minScore ?? 0, ethosTimestamp: r.ethos?.timestamp ?? "0", xSource: xSession ? 1 : 0, xTimestamp: r.xSession?.timestamp ?? "0", minFollowers: Number(flag("--min-followers", "0")), minPosts: Number(flag("--min-posts", "0")), burnedRoot: r.burnedRoot, xIdMax: xIdMax.toString(), accountBefore: before.toISOString(), domain: d, oracle: r.oracleAddr, proof };
  writeFileSync("bond-proof.json", JSON.stringify(out, null, 2));
  console.log(`Saved bond-proof.json. Paste it into the Sealed Bond app to post the bond (creator ${creator}).`);
} else if (cmd === "exit-args") {
  const a = read("bond-secret.json");
  const { secret } = a;
  console.log("WARNING: any sale of bonded tokens before the unlock date pays the penalty share of its BNB to vouchers,");
  console.log("sends your stake and every vouch to holders, and marks your track record Broken.\n");
  console.log("Both exits also take amount (bonded tokens to sell now, in wei) and minBnb (the least BNB to accept).");
  console.log("After the first one, sell more with desk.sellEarly(amount, minBnb); after unlock, desk.releaseBroken().\n");
  const bl = await client().readContract({ address: flag("--factory", FACTORY), abi: burnAbi, functionName: "burnList" });
  const burnTag = burnTagOf(a.xId);
  const [burnLowIndex] = await client().readContract({ address: bl, abi: burnAbi, functionName: "findLow", args: [burnTag] });
  console.log("earlyExitSealed(amount, minBnb) names nobody and leaves no trace of the account (only for a");
  console.log("launch that did not put the account on the line).\n");
  console.log("earlyExit (REVEALS the X account on-chain and burns it for future bonds):");
  console.log(JSON.stringify({ xHandle: a.xHandle, xId: a.xId, secret, burnLowIndex, amount: "<wei>", minBnb: "<wei>" }, null, 2));
} else {
  console.log(readFileSync(new URL(import.meta.url)).toString().split("\n").slice(1, 12).join("\n"));
}
void XGENERAL_TYPEHASH;
