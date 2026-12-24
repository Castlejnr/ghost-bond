// Sealed Dev Bond: Ethos score through Primus Network zkTLS (BNB Testnet, chain 97).
//
//   node ethos.mjs probe                 Primus task fee and node contract on chain 97; Ethos score endpoints
//   node ethos.mjs attest <x handle>     ask a Primus attestor to attest Ethos's score for that X account,
//                                        hashed (SHA256_EX), and save ethos-attestation.json
//
// Env: BSC_TESTNET_RPC_URL, OPERATOR_KEY (attest only: a testnet wallet that pays the Primus task fee).
// The attestation names the account in its request URL, so it is kept private: the bond circuit checks it
// and only "score >= N" reaches the chain.
import { writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { ethers } from "ethers";

const require = createRequire(import.meta.url);
const { PrimusNetwork } = require("@primuslabs/network-core-sdk/dist");
const constants = require("@primuslabs/network-core-sdk/dist/config/constants.js");
const taskAbi = require("@primuslabs/network-core-sdk/dist/config/taskAbi.json");
const nodeAbi = require("@primuslabs/network-core-sdk/dist/config/nodeAbi.json");

const CHAIN_ID = 97;
const RPC = process.env.BSC_TESTNET_RPC_URL || "https://bsc-testnet-dataseed.bnbchain.org";
const ETHOS = "https://api.ethos.network";
const CLIENT = "sealed-dev-bond";
export const ethosScoreUrl = (handle) => `${ETHOS}/api/v2/score/userkey?userkey=service:x.com:username:${handle}`;

const abiOf = (a) => (Array.isArray(a) ? a : a.abi);
const provider = new ethers.providers.JsonRpcProvider(RPC);
const cfg = constants.SUPPORTEDCHAINIDSMAP[CHAIN_ID];
const cmd = process.argv[2];

if (cmd === "probe") {
  console.log(`Primus on chain ${CHAIN_ID}: task ${cfg.taskContractAddress}, node ${cfg.nodeContractAddress}`);
  const task = new ethers.Contract(cfg.taskContractAddress, abiOf(taskAbi), provider);
  const node = new ethers.Contract(cfg.nodeContractAddress, abiOf(nodeAbi), provider);
  console.log("task code bytes:", ((await provider.getCode(cfg.taskContractAddress)).length - 2) / 2);
  try { const f = await task.queryLatestFeeInfo(0); console.log("fee (native):", JSON.stringify(f, (k, v) => (v?.type === "BigNumber" ? ethers.BigNumber.from(v).toString() : v))); } catch (e) { console.log("fee read failed:", e.message); }
  for (const fn of ["taskCount", "taskTimeout", "primusAddress", "callbackGasLimit"]) {
    try { console.log(fn + ":", (await task[fn]()).toString()); } catch (e) { console.log(fn, "failed:", e.message); }
  }
  for (let i = 0; i < 6; i++) {
    try { const a = await node.nodeAttestors(i); const info = await node.getNodeInfo(a); console.log(`attestor[${i}]: ${a}`, JSON.stringify(info, (k, v) => (v?.type === "BigNumber" ? ethers.BigNumber.from(v).toString() : v))); } catch { break; }
  }
  // Ethos: which score endpoints exist, and what the one we use returns
  const spec = await (await fetch(`${ETHOS}/docs/openapi.json`)).json();
  for (const [p, ops] of Object.entries(spec.paths || {})) {
    if (/score/i.test(p)) for (const [m, o] of Object.entries(ops)) console.log(`ethos ${m.toUpperCase()} ${p} :: ${(o.parameters || []).map((x) => x.name + "@" + x.in).join(",")}`);
  }
  for (const handle of (process.argv[3] || "ethos_network").split(",")) {
    const url = ethosScoreUrl(handle);
    const r = await fetch(url, { headers: { "X-Ethos-Client": CLIENT } });
    console.log(`GET ${url} -> ${r.status} ${(await r.text()).slice(0, 300)}`);
  }
} else if (cmd === "attest") {
  const handle = (process.argv[3] || "").toLowerCase();
  if (!/^[a-z0-9_]{1,15}$/.test(handle)) throw new Error("usage: attest <x handle>");
  const wallet = new ethers.Wallet(process.env.OPERATOR_KEY, provider);
  const pn = new PrimusNetwork();
  await pn.init(wallet, CHAIN_ID, "native");
  const attestParams = { address: wallet.address };
  const submitted = await pn.submitTask(attestParams);
  console.log("submitTask:", JSON.stringify(submitted));
  // TEST_URL / TEST_PATH: try another public JSON endpoint to tell a Primus problem from an Ethos one.
  const url = process.env.TEST_URL || ethosScoreUrl(handle);
  const path = process.env.TEST_PATH || "$.score";
  const header = process.env.TEST_URL ? {} : { "X-Ethos-Client": CLIENT };
  const requests = [{ url, method: "GET", header, body: "" }];
  const responseResolves = [[{ keyName: "score", parseType: "json", parsePath: path, op: "SHA256_EX" }]];
  const result = await pn.attest({
    ...attestParams, ...submitted, requests, responseResolves,
    sslCipher: process.env.SSL_CIPHER || "ECDHE-ECDSA-AES128-GCM-SHA256", attMode: { algorithmType: process.env.ALGORITHM || "proxytls" }, noProxy: process.env.NO_PROXY_TLS === "true", getAllJsonResponse: "true",
  }, 5 * 60 * 1000);
  const taskId = result[0].taskId;
  const verified = await pn.verifyAndPollTaskResult({ taskId, reportTxHash: result[0].reportTxHash });
  const content = pn.getPlainResponse(taskId, 0, path);
  const out = {
    verification_type: ["HASH_COMPARISON"],
    public_data: result,
    private_data: [{ id: "score", content }],
    plain_json_response: pn.getAllJsonResponse(taskId),
    verified,
  };
  writeFileSync("ethos-attestation.json", JSON.stringify(out, null, 2));
  console.log(`Attested Ethos score ${content} for @${handle}. Saved ethos-attestation.json.`);
  console.log(JSON.stringify(result[0].attestation, null, 2));
} else {
  console.log("usage: node ethos.mjs probe [handles] | attest <handle>");
}
