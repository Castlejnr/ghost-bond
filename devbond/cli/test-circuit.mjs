// Negative checks for circuits/sealed_bond: each tampered input must make witness solving fail.
import { readFileSync, writeFileSync, copyFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
const dir = new URL("../circuits/sealed_bond/", import.meta.url).pathname;
const nargo = process.env.NARGO || "nargo";
const good = readFileSync(dir + "Prover.toml", "utf8");
const run = (name) => { try { execFileSync(nargo, ["execute", "--prover-name", name], { cwd: dir, stdio: "pipe" }); return true; } catch { return false; } };
const set = (toml, key, val) => toml.replace(new RegExp(`^${key} = .*$`, "m"), `${key} = ${val}`);
const cases = {
  ok: [good, true],
  wrong_commitment: [set(good, "commitment", '"12345"'), false],
  wrong_creator: [set(good, "creator", '"1"'), false],
  account_newer_than_bound: [set(good, "x_id_max", '"1000"'), false],
  wrong_oracle: [set(good, "oracle_addr", '"7"'), false],
  wrong_domain: [set(good, "domain_lo", '"1"'), false],
  wrong_typehash: [set(good, "type_hi", '"1"'), false],
  tampered_tweet: [set(good, "tweet_id", '"1"'), false],
  tampered_xid: [set(good, "x_id", '"1"'), false],
  handle_len_zero: [set(good, "handle_len", '"0"'), false],
  wrong_rep_id: [set(good, "rep_id", '"5"'), false],
  wrong_id_secret: [set(good, "id_secret", "[" + Array(32).fill('"1"').join(", ") + "]"), false],
};
let fail = 0;
for (const [name, [toml, expect]] of Object.entries(cases)) {
  writeFileSync(dir + `T_${name}.toml`, toml);
  const got = run(`T_${name}`);
  const ok = got === expect;
  if (!ok) fail++;
  console.log(`${ok ? "PASS" : "FAIL"} ${name} (solved=${got})`);
}
process.exit(fail ? 1 : 0);
