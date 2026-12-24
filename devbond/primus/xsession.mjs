// Sealed Dev Bond: the no-post X proof through Primus Network zkTLS (BNB Testnet, chain 97).
//
//   node xsession.mjs attest      ask a Primus attestor to attest what X's own API returns to your signed-in
//                                 session (the account's id and handle, both hashed), and save x-session.json
//
// Nothing is posted on X. Run it on your own computer, never in CI: it needs your X session from a browser
// where you are signed in, which stays on your computer. Primus's attestor sees only encrypted traffic
// (zkTLS), and x-session.json is checked inside the bond proof, so neither the session nor the account
// reaches the chain.
//
// Env: OPERATOR_KEY (a testnet wallet that pays the 0.0001 tBNB Primus task fee), BSC_TESTNET_RPC_URL,
//      X_AUTH_TOKEN and X_CT0 (the auth_token and ct0 cookies of x.com in your browser),
//      X_BEARER (the bearer token X's web app sends; your browser's developer tools show it on any x.com
//      API request).
// Then: node ../cli/bond.mjs prove --creator 0x.. --x-session x-session.json
import { writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { ethers } from "ethers";

const require = createRequire(import.meta.url);
const { PrimusNetwork } = require("@primuslabs/network-core-sdk/dist");

const CHAIN_ID = 97;
const RPC = process.env.BSC_TESTNET_RPC_URL || "https://bsc-testnet-dataseed.bnbchain.org";
export const XSESSION_URL = "https://api.x.com/1.1/account/verify_credentials.json";

if (process.argv[2] === "attest") {
  for (const k of ["OPERATOR_KEY", "X_AUTH_TOKEN", "X_CT0", "X_BEARER"]) if (!process.env[k]) throw new Error(`${k} is not set`);
  const wallet = new ethers.Wallet(process.env.OPERATOR_KEY, new ethers.providers.JsonRpcProvider(RPC));
  const pn = new PrimusNetwork();
  await pn.init(wallet, CHAIN_ID, "native");
  const attestParams = { address: wallet.address };
  const submitted = await pn.submitTask(attestParams);
  // header keys in this order: the circuit only needs the URL fixed and the headers to start right after it
  const header = {
    authorization: `Bearer ${process.env.X_BEARER}`,
    cookie: `auth_token=${process.env.X_AUTH_TOKEN}; ct0=${process.env.X_CT0}`,
    "x-csrf-token": process.env.X_CT0,
  };
  const requests = [{ url: XSESSION_URL, method: "GET", header, body: "" }];
  const responseResolves = [[
    { keyName: "id_str", parseType: "json", parsePath: "$.id_str", op: "SHA256_EX" },
    { keyName: "screen_name", parseType: "json", parsePath: "$.screen_name", op: "SHA256_EX" },
  ]];
  const result = await pn.attest({
    ...attestParams, ...submitted, requests, responseResolves,
    attMode: { algorithmType: process.env.ALGORITHM || "proxytls" }, getAllJsonResponse: "true",
  }, 5 * 60 * 1000);
  const taskId = result[0].taskId;
  const verified = await pn.verifyAndPollTaskResult({ taskId, reportTxHash: result[0].reportTxHash });
  const idStr = pn.getPlainResponse(taskId, 0, "$.id_str");
  const handle = String(pn.getPlainResponse(taskId, 0, "$.screen_name")).toLowerCase();
  // the bond proof hashes the whole request privately, so the file keeps its headers (your session cookies)
  writeFileSync("x-session.json", JSON.stringify({ public_data: result, private_data: [{ id: "id_str", content: idStr }, { id: "screen_name", content: handle }], verified }, null, 2));
  console.log(`Attested the signed-in X account (id ${idStr}). Saved x-session.json.`);
  console.log("Keep x-session.json private and delete it after `prove`: it holds your X session. Signing out of X on");
  console.log("that browser afterwards ends the session, so the cookies in it stop working.");
} else {
  console.log("usage: node xsession.mjs attest   (see the notes at the top of this file)");
}
