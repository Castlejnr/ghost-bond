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
  wrong_secret_for_commitment: [set(good, "secret", "[" + Array(32).fill('"7"').join(", ") + "]"), false],
  wrong_handle: [set(good, "handle", '["102", "108", "97", "112", "100", "101", "118", "95", "116", "101", "115", "120", "0", "0", "0"]'), false],
  tampered_xid: [set(good, "x_id", '"1"'), false],
  handle_len_zero: [set(good, "handle_len", '"0"'), false],
  wrong_rep_id: [set(good, "rep_id", '"5"'), false],
  score_below_min: [set(good, "min_score", '"1700"'), false],
  wrong_ethos_attestor: [set(good, "ethos_attestor", '"9"'), false],
  tampered_ethos_time: [set(good, "ethos_timestamp", '"1797900001000"'), false],
  ethos_time_not_whole_seconds: [set(good, "ethos_timestamp", '"1797900000001"'), false],
  tampered_ethos_owner: [set(good, "e_owner", "[" + Array(40).fill('"97"').join(", ") + "]"), false],
  tampered_provider_hash: [set(good, "e_provider_hash", "[" + Array(64).fill('"48"').join(", ") + "]"), false],
  tampered_score: [set(good, "e_score", '["49", "57", "57", "57"]'), false],
  ethos_off_but_claims_score: [set(good, "ethos_on", '"0"'), false],
  ethos_on_not_bool: [set(good, "ethos_on", '"2"'), false],
  wrong_burned_root: [set(good, "burned_root", '"77"'), false],
  low_leaf_not_below: [set(set(good, "b_low_value", '"1234567890123456789"'), "burned_root", '"1"'), false],
  xsession_ok: [readFileSync(dir + "Prover_xsession.toml", "utf8"), true],
  xsession_wrong_attestor: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "ethos_attestor", '"9"'), false],
  xsession_other_account: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "x_id", '"1234567890123456788"'), false],
  xsession_tampered_time: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "x_timestamp", '"1797910001000"'), false],
  xsession_other_screen_name: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "s_screen", '["70", "108", "97", "112", "68", "101", "118", "95", "84", "101", "115", "117", "0", "0", "0"]'), false],
  xsession_tampered_epoch: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "s_epoch", '"2"'), false],
  reclaim_real_ok: [readFileSync(dir + "Prover_reclaim_real.toml", "utf8"), true],
  reclaim_real_score_floor_above: [set(readFileSync(dir + "Prover_reclaim_real.toml", "utf8"), "min_score", '"2386"'), false],
  reclaim_real_wrong_attestor: [set(readFileSync(dir + "Prover_reclaim_real.toml", "utf8"), "ethos_attestor", '"9"'), false],
  xsession_followers_above_count: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "min_followers", '"1251"'), false],
  xsession_posts_floor_not_yet: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "min_posts", '"1"'), false],
  xsession_other_wallet: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "creator", '"91343852333181432387730302044767688728495783938"'), false],
  xsession_lowercase_country: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "s_geo", '["117", "115"]'), false],
  xsession_token_with_quote: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "s_token_lens", '["73", "72", "36", "36"]'), false],
  xsession_headers_cut_short: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "s_headers_len", '"10"'), false],
  xsession_lower_floor_ok: [set(readFileSync(dir + "Prover_xsession.toml", "utf8"), "min_followers", '"100"'), true],
  post_path_with_follower_floor: [set(good, "min_followers", '"1"'), false],
  xsession_off_with_time: [set(good, "x_timestamp", '"5"'), false],
  no_ethos_ok: [readFileSync(dir + "Prover_noethos.toml", "utf8"), true],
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
