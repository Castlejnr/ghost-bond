// Shared helpers for the Sealed Dev Bond CLI. Every value here must match
// circuits/sealed_bond/src/main.nr and contracts/src/devbond/SealedBondLauncher.sol.
import {
  keccak256, encodePacked, toHex, hexToBytes, bytesToHex, hashTypedData, recoverPublicKey,
  getAddress, isHex,
} from "viem";
import { english } from "viem/accounts";

export const CODE_WORDS = 8;
export const HANDLE_MAX = 15;

export const XGENERAL_TYPES = {
  XGeneralProof: [
    { name: "tweetId", type: "uint128" },
    { name: "xHandle", type: "string" },
    { name: "xId", type: "uint128" },
    { name: "substring", type: "string" },
  ],
};
export const XGENERAL_TYPEHASH = keccak256(
  toHex("XGeneralProof(uint128 tweetId,string xHandle,uint128 xId,string substring)"),
);

export function newSecret() {
  return bytesToHex(globalThis.crypto.getRandomValues(new Uint8Array(32)));
}

/** The bond code: 8 BIP-39 words from keccak256(idSecret) (bits 11i..11i+11 of the first 88). Posted once,
 *  from the X account, and reusable for every launch. No label, nothing to search for. */
export function bondCode(idSecret) {
  const n = BigInt(keccak256(idSecret).slice(0, 2 + 22)); // first 11 bytes
  const words = [];
  for (let i = 0; i < CODE_WORDS; i++) words.push(english[Number((n >> BigInt(88 - 11 * (i + 1))) & 2047n)]);
  return words.join(" ");
}

/** uint256(keccak256(secret ++ uint128 xId ++ address creator ++ keccak256(handle))) >> 8 */
/** The account's tag on the burned list: first 15 bytes of keccak256(uint128 xId ++ 0xb0). Names nobody. */
export function burnTagOf(xId) {
  return BigInt(keccak256(encodePacked(["uint128", "bytes1"], [BigInt(xId), "0xb0"]))) >> 136n;
}

/** keccak256(uint128 xId ++ keccak256(handle)): opens the account in a reveal exit. */
export function accountHashOf(xId, handle) {
  return keccak256(encodePacked(["uint128", "bytes32"], [BigInt(xId), keccak256(toHex(handle))]));
}

/** keccak256(secret ++ creator ++ uint128 burnTag ++ accountHash) >> 8. */
export function commitmentOf(secret, xId, creator, handle) {
  const h = keccak256(encodePacked(["bytes32", "address", "uint128", "bytes32"], [secret, getAddress(creator), burnTagOf(xId), accountHashOf(xId, handle)]));
  return BigInt(h) >> 8n;
}

/** uint256(keccak256(idSecret ++ uint128 xId)) >> 8: the sealed account's track-record ID. */
export function repIdOf(idSecret, xId) {
  const h = keccak256(encodePacked(["bytes32", "uint128"], [idSecret, BigInt(xId)]));
  return BigInt(h) >> 8n;
}

// ── Reclaim Protocol zkTLS claims (must match circuits/sealed_bond/src/reclaim.nr) ─────────────────────────
// A Reclaim attestor fetches the page over TLS with the dev, checks the regexes below against what the
// server returned, and signs (EIP-191) the text
//   "0x" + keccak256("http\n" + parameters + "\n" + context) + "\n" + owner + "\n" + timestampS + "\n" + epoch
// where parameters and context are canonical JSON (sorted keys). The circuit rebuilds those strings from the
// private values, so only the attestor's address, the claim time and the public floors reach the chain.
export const RECLAIM_ATTESTOR = "0x244897572368Eadf65bfBc5aec98D8e5443a9072"; // Reclaim's public attestor
export const RECLAIM_ATTESTOR_URL = "wss://attestor.reclaimprotocol.org/ws";
export const RECLAIM_USER_AGENT = "reclaim/0.0.1";
const utf8 = (x) => new TextEncoder().encode(x);

/** RFC 8785 style canonical JSON for plain objects, arrays, strings and numbers (what Reclaim signs). */
export function canonical(v) {
  if (v === null || typeof v !== "object") return JSON.stringify(v);
  if (Array.isArray(v)) return "[" + v.map(canonical).join(",") + "]";
  return "{" + Object.keys(v).filter((k) => v[k] !== undefined).sort().map((k) => JSON.stringify(k) + ":" + canonical(v[k])).join(",") + "}";
}

export const ETHOS_URL_PREFIX = "https://api.ethos.network/api/v2/score/userkey?userkey=service:x.com:username:";
export const ETHOS_CLIENT = "sealed-dev-bond";
/** The public request for the Ethos score of an X handle (the handle is lowercase, as bonded). */
export const ethosParams = (handle) => ({
  body: "",
  headers: { "User-Agent": RECLAIM_USER_AGENT, "X-Ethos-Client": ETHOS_CLIENT },
  method: "GET",
  responseMatches: [{ type: "regex", value: '"score":(?<score>[0-9]+)' }],
  responseRedactions: [{ regex: '"score":[0-9]+' }],
  url: ETHOS_URL_PREFIX + handle,
});

// No-post X proof: X's own account endpoint for the signed-in session. The session cookies, CSRF token, bearer
// token and browser user agent travel as Reclaim secret headers, so the public headers are empty.
export const XSESSION_URL = "https://api.x.com/1.1/account/verify_credentials.json";
export const XSESSION_PARAMS = {
  body: "",
  headers: {},
  method: "GET",
  responseMatches: [
    { type: "regex", value: '"id_str":"(?<id_str>[0-9]+)"' },
    { type: "regex", value: '"screen_name":"(?<screen_name>[A-Za-z0-9_]+)"' },
    { type: "regex", value: '"followers_count":(?<followers_count>[0-9]+)' },
    { type: "regex", value: '"statuses_count":(?<statuses_count>[0-9]+)' },
  ],
  responseRedactions: [
    { regex: '"id_str":"[0-9]+"' },
    { regex: '"screen_name":"[A-Za-z0-9_]+"' },
    { regex: '"followers_count":[0-9]+' },
    { regex: '"statuses_count":[0-9]+' },
  ],
  url: XSESSION_URL,
};

/** Constant pieces of the identifier preimages, shared with gen-reclaim.mjs (Noir globals). */
export const RECLAIM_PIECES = {
  X_PRE: "http\n" + canonical(XSESSION_PARAMS) + "\n" + '{"extractedParameters":{"followers_count":"',
  X_ID: '","id_str":"',
  X_SCREEN: '","screen_name":"',
  X_POSTS: '","statuses_count":"',
  E_PRE: "http\n" + canonical(ethosParams("")).slice(0, -2), // up to "...username:"
  E_MID: '"}\n{"extractedParameters":{"score":"',
  PH: '"},"providerHash":"0x',
  END: '"}',
};

const SECP_N = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;
const pad = (u8, n) => { const o = new Array(n).fill(0); u8.forEach((b, i) => (o[i] = b)); return o; };

/** The text a Reclaim attestor signs for a claim. */
export function reclaimSignedText(c) {
  const ctx = c.context ? canonical(JSON.parse(c.context)) : "";
  const identifier = keccak256(toHex(`${c.provider}\n${c.parameters}\n${ctx}`)).toLowerCase();
  if (c.identifier && c.identifier.toLowerCase() !== identifier) throw new Error("claim identifier does not match its parameters and context");
  return { identifier, text: [identifier, c.owner.toLowerCase(), String(c.timestampS), String(c.epoch)].join("\n") };
}

/** Checks a Reclaim claim's signature and the shared parts; returns the attestor and the circuit's claim fields. */
async function claimFields(proof, prefix) {
  const c = proof.claim ?? proof.claimData;
  if (c.provider !== "http") throw new Error(`claim provider ${c.provider} is not http`);
  if (!/^0x[0-9a-f]{40}$/.test(c.owner.toLowerCase())) throw new Error("bad claim owner");
  if (!/^[0-9]{10}$/.test(String(c.timestampS))) throw new Error("claim time must be 10 digits (seconds)");
  if (!/^[1-9][0-9]{0,3}$/.test(String(c.epoch))) throw new Error("claim epoch must be 1-4 digits");
  const ctx = JSON.parse(c.context);
  if (!/^0x[0-9a-f]{64}$/.test(ctx.providerHash ?? "")) throw new Error("bad providerHash in claim context");
  const { text } = reclaimSignedText(c);
  const sigHex = proof.signature ?? proof.signatures?.[0];
  const msg = utf8(text);
  const hash = keccak256(new Uint8Array([...utf8(`\x19Ethereum Signed Message:\n${msg.length}`), ...msg]));
  const pk = hexToBytes(await recoverPublicKey({ hash, signature: sigHex })).slice(1);
  const sig = hexToBytes(sigHex);
  let sBig = BigInt(bytesToHex(sig.slice(32, 64)));
  if (sBig > SECP_N / 2n) sBig = SECP_N - sBig;
  return {
    ctx,
    attestor: BigInt(keccak256(bytesToHex(pk))) & ((1n << 160n) - 1n),
    timestamp: BigInt(c.timestampS) * 1000n, // the contract keeps attestation times in ms
    fields: {
      [`${prefix}_owner`]: [...utf8(c.owner.toLowerCase().slice(2))],
      [`${prefix}_provider_hash`]: [...utf8(ctx.providerHash.slice(2))],
      [`${prefix}_epoch`]: Number(c.epoch),
      [`${prefix}_signature`]: [...sig.slice(0, 32), ...hexToBytes(toHex(sBig, { size: 32 }))],
      [`${prefix}_pub_x`]: [...pk.slice(0, 32)], [`${prefix}_pub_y`]: [...pk.slice(32, 64)],
    },
  };
}

/** Checks a Reclaim claim of Ethos's score for the bonded handle and builds the circuit's Ethos inputs. */
export async function ethosInputs(proof, handle, minScore) {
  const c = proof.claim ?? proof.claimData;
  if (c.parameters !== canonical(ethosParams(handle))) throw new Error(`claim is not the circuit's Ethos request for @${handle}`);
  const r = await claimFields(proof, "e");
  const score = String(r.ctx.extractedParameters?.score ?? "");
  if (Object.keys(r.ctx).join() !== "extractedParameters,providerHash" || Object.keys(r.ctx.extractedParameters).join() !== "score") throw new Error("unexpected claim context");
  if (!/^(0|[1-9][0-9]{0,3})$/.test(score)) throw new Error("score must be 1-4 digits");
  if (Number(score) < Number(minScore)) throw new Error(`Ethos score ${score} is below ${minScore}`);
  return { attestor: r.attestor, timestamp: r.timestamp, score: Number(score), fields: { e_score: pad(utf8(score), 4), e_score_len: score.length, ...r.fields } };
}

// No-post X proof: the bond helper's "Sign in with X" check (relayer/api/x-callback.ts). The dev approves read
// access in X's own app; the helper reads the account once and signs only these values for the launch wallet.
export const XCHECK_DOMAIN = { name: "Ghost Bond X check", version: "1", chainId: 97 };
export const XCHECK_TYPES = {
  XCheck: [
    { name: "wallet", type: "address" }, { name: "xId", type: "uint256" }, { name: "handleHash", type: "bytes32" },
    { name: "followers", type: "uint32" }, { name: "post1At", type: "uint64" }, { name: "post10At", type: "uint64" },
    { name: "checkedAt", type: "uint64" },
  ],
};
export const XCHECK_TYPEHASH = keccak256(toHex("XCheck(address wallet,uint256 xId,bytes32 handleHash,uint32 followers,uint64 post1At,uint64 post10At,uint64 checkedAt)"));
export const XCHECK_DOMAIN_SEP = domainSeparator(XCHECK_DOMAIN);

/** 10+ own posts or replies in the 30 days before the check, newest within 7 days, 10th newest 14+ days before it. */
export const isActive = (c) => c.post10At > 0 && c.post1At <= c.checkedAt && c.post1At + 7 * 86400 >= c.checkedAt
  && c.post10At + 30 * 86400 > c.checkedAt && c.post10At + 14 * 86400 <= c.post1At;

/** Checks an X check signed by the bond helper for the launch wallet `creator`; returns the account and the signature parts. */
export async function xSessionInputs(check, creator) {
  const c = typeof check === "string" ? JSON.parse(check) : check;
  if (c.v !== 1) throw new Error("not a Ghost Bond X check");
  if (creator && c.wallet.toLowerCase() !== creator.toLowerCase()) throw new Error("this X check was made for another launch wallet");
  if (!/^[a-z0-9_]{1,15}$/.test(c.handle) || !/^[1-9][0-9]{0,19}$/.test(String(c.xId))) throw new Error("bad account in the X check");
  const message = { wallet: getAddress(c.wallet), xId: BigInt(c.xId), handleHash: keccak256(toHex(c.handle)), followers: Number(c.followers),
    post1At: BigInt(c.post1At), post10At: BigInt(c.post10At), checkedAt: BigInt(c.checkedAt) };
  const hash = hashTypedData({ domain: XCHECK_DOMAIN, types: XCHECK_TYPES, primaryType: "XCheck", message });
  const pk = hexToBytes(await recoverPublicKey({ hash, signature: c.sig })).slice(1);
  const signer = getAddress(toHex(BigInt(keccak256(bytesToHex(pk))) & ((1n << 160n) - 1n), { size: 20 }));
  if (signer !== getAddress(c.signer)) throw new Error("the X check's signature doesn't match its signer");
  return {
    xId: BigInt(c.xId), xHandle: c.handle, followers: Number(c.followers), active: isActive(c), signer, pk, signature: c.sig,
    timestamp: BigInt(c.checkedAt) * 1000n,
    fields: { c_followers: Number(c.followers), c_post1: Number(c.post1At), c_post10: Number(c.post10At) },
  };
}
const CLAIM_EMPTY = (p) => ({
  [`${p}_owner`]: new Array(40).fill(0), [`${p}_provider_hash`]: new Array(64).fill(0), [`${p}_epoch`]: 0,
  [`${p}_signature`]: new Array(64).fill(0), [`${p}_pub_x`]: new Array(32).fill(0), [`${p}_pub_y`]: new Array(32).fill(0),
});
const XSESSION_EMPTY = { c_followers: 0, c_post1: 0, c_post10: 0 };
const ETHOS_EMPTY = { e_score: new Array(4).fill(0), e_score_len: 0, ...CLAIM_EMPTY("e") };

// ── Burned list (must match circuits/sealed_bond/src/burned.nr and SealedBondBurnList) ───────────────────
// Poseidon2 zero hashes of the empty depth-10 tree and its root with only the sentinel leaf (0, 0, 0),
// printed by circuits/burn_tree (the same Poseidon2 the bond circuit uses).
export const BURN_ZEROS = [
  "0x00", "0x0b63a53787021a4a962a452c2921b3663aff1ffd8d5510540f8e659e782956f1",
  "0x0e34ac2c09f45a503d2908bcb12f1cbae5fa4065759c88d501c097506a8b2290", "0x21f9172d72fdcdafc312eee05cf5092980dda821da5b760a9fb8dbdf607c8a20",
  "0x2373ea368857ec7af97e7b470d705848e2bf93ed7bef142a490f2119bcf82d8e", "0x120157cfaaa49ce3da30f8b47879114977c24b266d58b0ac18b325d878aafddf",
  "0x01c28fe1059ae0237b72334700697bdf465e03df03986fe05200cadeda66bd76", "0x2d78ed82f93b61ba718b17c2dfe5b52375b4d37cbbed6f1fc98b47614b0cf21b",
  "0x067243231eddf4222f3911defbba7705aff06ed45960b27f6f91319196ef97e1", "0x1849b85f3c693693e732dfc4577217acc18295193bede09ce8b97ad910310972",
];
export const BURN_EMPTY_ROOT = "0x0c6bd69ec2bd83283b3e5b8a7b912c9397467fc5ed96e4a22df0be5916ec3eec";
/** Witness for an empty burned list: the sentinel leaf at index 0. */
export const BURN_EMPTY_WITNESS = { lowValue: 0n, lowNextIndex: 0n, lowNextValue: 0n, lowIndex: 0, path: BURN_ZEROS, root: BURN_EMPTY_ROOT };

/** EIP-712 domain separator from a domain object (name, version, chainId, verifyingContract). */
export function domainSeparator(domain) {
  // hashTypedData with an empty message type is not allowed, so compute it directly.
  const fields = [];
  const types = [];
  const values = [];
  if (domain.name !== undefined) { fields.push("string name"); types.push("bytes32"); values.push(keccak256(toHex(domain.name))); }
  if (domain.version !== undefined) { fields.push("string version"); types.push("bytes32"); values.push(keccak256(toHex(domain.version))); }
  if (domain.chainId !== undefined) { fields.push("uint256 chainId"); types.push("uint256"); values.push(BigInt(domain.chainId)); }
  if (domain.verifyingContract !== undefined) { fields.push("address verifyingContract"); types.push("address"); values.push(domain.verifyingContract); }
  const typeHash = keccak256(toHex(`EIP712Domain(${fields.join(",")})`));
  const enc = "0x" + [typeHash, ...values.map((v, i) => encodeWord(types[i], v))].map((x) => x.slice(2)).join("");
  return keccak256(enc);
}

function encodeWord(type, v) {
  if (type === "bytes32") return v;
  if (type === "uint256") return toHex(v, { size: 32 });
  if (type === "address") return toHex(BigInt(v), { size: 32 });
  throw new Error("type " + type);
}

/** Digest the oracle signs, given a domain separator. */
export function attestationDigest(domainSep, a, typeHash = XGENERAL_TYPEHASH) {
  const structHash = keccak256(
    encodePacked(
      ["bytes32", "uint256", "bytes32", "uint256", "bytes32"],
      [typeHash, BigInt(a.tweetId), keccak256(toHex(a.xHandle)), BigInt(a.xId), keccak256(toHex(a.substring))],
    ),
  );
  return keccak256(encodePacked(["bytes2", "bytes32", "bytes32"], ["0x1901", domainSep, structHash]));
}

export function splitHalves(hex32) {
  const h = hex32.slice(2).padStart(64, "0");
  return [BigInt("0x" + h.slice(0, 32)), BigInt("0x" + h.slice(32))];
}

/** Prover.toml for the circuit. */
export async function proverInputs({ secret, idSecret, attestation, signature, creator, domainSep, typeHash = XGENERAL_TYPEHASH, xIdMax, ethos = null, minScore = 0, burned = BURN_EMPTY_WITNESS, xSession = null, oracle = null, minFollowers = 0, minPosts = 0 }) {
  const xs = xSession ? await xSessionInputs(xSession, creator) : null;
  if (!xs && (minFollowers || minPosts)) throw new Error("follower and activity floors need the X check (--x-session)");
  if (xs && xs.followers < minFollowers) throw new Error(`the account has ${xs.followers} followers, below the floor asked for`);
  if (minPosts !== 0 && minPosts !== 10) throw new Error("the activity floor is 0 or 10");
  if (xs && minPosts && !xs.active) throw new Error("the account doesn't meet the activity rule (10 own posts in 30 days, spread over 14+ days, newest within 7)");
  if (xs) { domainSep = XCHECK_DOMAIN_SEP; typeHash = XCHECK_TYPEHASH; }
  const a = xs ? { tweetId: 0n, xHandle: xs.xHandle, xId: xs.xId, substring: "" } : attestation;
  if (!xs && a.substring !== bondCode(idSecret)) throw new Error("attested code is not this bond identity's 8 words");
  if (a.xHandle !== a.xHandle.toLowerCase()) throw new Error("handle must be lowercase");
  const hb = new TextEncoder().encode(a.xHandle);
  if (hb.length < 1 || hb.length > HANDLE_MAX) throw new Error("handle length");
  if (BigInt(a.xId) >= BigInt(xIdMax)) throw new Error("account is newer than the age bound");
  const digest = xs ? null : attestationDigest(domainSep, a, typeHash);
  const pk = xs ? xs.pk : hexToBytes(await recoverPublicKey({ hash: digest, signature })).slice(1); // drop 0x04
  const sig = hexToBytes(xs ? xs.signature : signature);
  let r = sig.slice(0, 32);
  let sBig = BigInt(bytesToHex(sig.slice(32, 64)));
  if (sBig > SECP_N / 2n) sBig = SECP_N - sBig; // circuit wants low-s; same signature validity
  const s = hexToBytes(toHex(sBig, { size: 32 }));
  // the signer: Flap's X Verifier oracle for the post path, the bond helper's X check signer for the no-post path
  const oracleAddr = BigInt(keccak256(bytesToHex(pk))) & ((1n << 160n) - 1n);
  const handle = new Array(HANDLE_MAX).fill(0);
  hb.forEach((b, i) => (handle[i] = b));
  const [dHi, dLo] = splitHalves(domainSep);
  const [tHi, tLo] = splitHalves(typeHash);
  if (!idSecret) throw new Error("idSecret missing");
  const commitment = commitmentOf(secret, a.xId, creator, a.xHandle);
  const repId = repIdOf(idSecret, a.xId);
  const arr = (u8) => "[" + Array.from(u8).map((x) => `"${x}"`).join(", ") + "]";
  const e = ethos ? await ethosInputs(ethos, a.xHandle, minScore) : null;
  const ef = { ...(e ? e.fields : ETHOS_EMPTY), ...(xs ? xs.fields : XSESSION_EMPTY) };
  const eLines = Object.entries(ef).map(([k, v]) => (Array.isArray(v) ? `${k} = ${arr(v)}` : `${k} = "${v}"`));
  const toml = [
    `secret = ${arr(hexToBytes(secret))}`,
    `x_id = "${BigInt(a.xId)}"`,
    `tweet_id = "${BigInt(a.tweetId)}"`,
    `handle = ${arr(handle)}`,
    `handle_len = "${hb.length}"`,
    `signature = ${arr([...r, ...s])}`,
    `oracle_pub_x = ${arr(pk.slice(0, 32))}`,
    `oracle_pub_y = ${arr(pk.slice(32, 64))}`,
    `id_secret = ${arr(hexToBytes(idSecret))}`,
    ...eLines,
    `b_low_value = "${BigInt(burned.lowValue)}"`,
    `b_low_next_index = "${BigInt(burned.lowNextIndex)}"`,
    `b_low_next_value = "${BigInt(burned.lowNextValue)}"`,
    `b_low_index = "${burned.lowIndex}"`,
    `b_path = [${burned.path.map((x) => `"${BigInt(x)}"`).join(", ")}]`,
    `commitment = "${commitment}"`,
    `creator = "${BigInt(getAddress(creator))}"`,
    `domain_hi = "${dHi}"`,
    `domain_lo = "${dLo}"`,
    `type_hi = "${tHi}"`,
    `type_lo = "${tLo}"`,
    `oracle_addr = "${oracleAddr}"`,
    `x_id_max = "${BigInt(xIdMax)}"`,
    `rep_id = "${repId}"`,
    `ethos_on = "${e ? 1 : 0}"`,
    `min_score = "${e ? BigInt(minScore) : 0n}"`,
    `ethos_attestor = "${e ? e.attestor : 0n}"`,
    `ethos_timestamp = "${e ? e.timestamp : 0n}"`,
    `burned_root = "${BigInt(burned.root)}"`,
    `x_source = "${xs ? 1 : 0}"`,
    `x_timestamp = "${xs ? xs.timestamp : 0n}"`,
    `min_followers = "${minFollowers}"`,
    `min_posts = "${minPosts}"`,
  ].join("\n") + "\n";
  const ethosOut = e ? { minScore: Number(minScore), attestor: getAddress(toHex(e.attestor, { size: 20 })), timestamp: e.timestamp.toString() } : null;
  const xOut = xs ? { signer: xs.signer, timestamp: xs.timestamp.toString(), xId: xs.xId, xHandle: xs.xHandle, active: xs.active, followers: xs.followers } : null;
  return { toml, inputs: tomlToInputs(toml), commitment, repId, ethos: ethosOut, xSession: xOut, burnedRoot: toHex(BigInt(burned.root), { size: 32 }), oracleAddr: getAddress(toHex(oracleAddr, { size: 20 })), digest };
}

/** Approximate account-creation time for an X numeric user ID (snowflake IDs, used since 2013-2016). */
export function xIdToDate(xId) {
  const id = BigInt(xId);
  if (id < 1n << 32n) return null; // pre-snowflake sequential ID: older than about 2013
  return new Date(Number((id >> 22n) + 1288834974657n));
}

/** Smallest snowflake ID minted at or after `date`: xId < this means the account existed before `date`. */
export function dateToXIdBound(date) {
  const ms = BigInt(date.getTime()) - 1288834974657n;
  if (ms <= 0n) throw new Error("date before X snowflake epoch");
  return ms << 22n;
}

export function assertHex(v, name) {
  if (!isHex(v)) throw new Error(`${name} must be 0x hex`);
  return v;
}

/** The circuit inputs as an object (for noir_js in a browser), from the Prover.toml text proverInputs builds. */
export function tomlToInputs(toml) {
  const o = {};
  for (const line of toml.split("\n")) {
    const m = line.match(/^(\w+) = (.*)$/);
    if (m) o[m[1]] = JSON.parse(m[2]);
  }
  return o;
}
