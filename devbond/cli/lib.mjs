// Shared helpers for the Sealed Dev Bond CLI. Every value here must match
// circuits/sealed_bond/src/main.nr and contracts/src/devbond/SealedBondLauncher.sol.
import {
  keccak256, encodePacked, toHex, hexToBytes, bytesToHex, hashTypedData, recoverPublicKey,
  getAddress, isHex,
} from "viem";
import { randomBytes, createHash } from "node:crypto";

export const PREFIX = "flapbond:";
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
  return bytesToHex(randomBytes(32));
}

/** "flapbond:" + first 20 bytes of keccak256(secret), lowercase hex. This goes in the tweet. */
export function bondSubstring(secret) {
  const n = keccak256(secret);
  return PREFIX + n.slice(2, 42);
}

/** uint256(keccak256(secret ++ uint128 xId ++ address creator)) >> 8 */
export function commitmentOf(secret, xId, creator) {
  const h = keccak256(encodePacked(["bytes32", "uint128", "address"], [secret, BigInt(xId), getAddress(creator)]));
  return BigInt(h) >> 8n;
}

/** uint256(keccak256(idSecret ++ uint128 xId)) >> 8: the sealed account's track-record ID. */
export function repIdOf(idSecret, xId) {
  const h = keccak256(encodePacked(["bytes32", "uint128"], [idSecret, BigInt(xId)]));
  return BigInt(h) >> 8n;
}

// ── Ethos score through Primus zkTLS (must match circuits/sealed_bond/src/ethos.nr) ──────────────────────
export const ETHOS_URL_PREFIX = "https://api.ethos.network/api/v2/score/userkey?userkey=service:x.com:username:";
export const ETHOS_REQ_SUFFIX = "{}GET"; // header ++ method ++ body as the Primus SDK serializes them
export const ETHOS_RESOLVE = "score" + "json" + "$.score";
const E = { COND_MAX: 160, ADD_MAX: 512, SCORE_MAX: 4 };
const utf8 = (x) => new TextEncoder().encode(x);
const headerString = (h) => (typeof h === "string" ? h : JSON.stringify(h ?? {}));

/** Primus PrimusZKTLS.encodeAttestation, in JS (bytes that the attestor signs the keccak256 of). */
export function primusPacked(att) {
  const reqs = Array.isArray(att.request) ? att.request : [att.request];
  const reqStr = reqs.map((r) => r.url + headerString(r.header) + r.method + (r.body ?? "")).join("");
  const rr = Array.isArray(att.responseResolves) ? att.responseResolves : [att.responseResolves];
  const resStr = rr.flatMap((x) => x.oneUrlResponseResolve ?? x).map((x) => x.keyName + x.parseType + x.parsePath).join("");
  const ts = new Uint8Array(8);
  new DataView(ts.buffer).setBigUint64(0, BigInt(att.timestamp));
  return new Uint8Array([
    ...hexToBytes(att.recipient), ...hexToBytes(keccak256(toHex(reqStr))), ...hexToBytes(keccak256(toHex(resStr))),
    ...utf8(att.data), ...utf8(att.attConditions), ...ts, ...utf8(att.additionParams ?? ""),
  ]);
}

/** Checks a Primus Ethos attestation against the bonded handle and builds the circuit's Ethos inputs. */
export async function ethosInputs(file, handle, minScore) {
  const pub = file.public_data[0];
  const att = pub.attestation;
  const reqs = Array.isArray(att.request) ? att.request : [att.request];
  if (reqs.length !== 1) throw new Error("expected one request");
  const r = reqs[0];
  if (r.url !== ETHOS_URL_PREFIX + handle) throw new Error(`attestation is for ${r.url}, not the bonded handle @${handle}`);
  if (headerString(r.header) + r.method + (r.body ?? "") !== ETHOS_REQ_SUFFIX) {
    throw new Error(`request header/method/body "${headerString(r.header) + r.method + (r.body ?? "")}" differ from the circuit's "${ETHOS_REQ_SUFFIX}"`);
  }
  const score = String(file.private_data.find((d) => d.id === "score")?.content ?? "");
  if (!/^(0|[1-9][0-9]{0,3})$/.test(score)) throw new Error("score content must be 1-4 digits");
  if (Number(score) < Number(minScore)) throw new Error(`Ethos score ${score} is below ${minScore}`);
  const sh = createHash("sha256").update(score).digest("hex");
  if (att.data !== JSON.stringify({ score: sh })) throw new Error(`attested data ${att.data} is not the hashed score`);
  const cond = utf8(att.attConditions), add = utf8(att.additionParams ?? "");
  if (cond.length > E.COND_MAX || add.length > E.ADD_MAX) throw new Error("attConditions/additionParams too long for the circuit");
  const digest = keccak256(bytesToHex(primusPacked(att)));
  const sigHex = pub.signature ?? pub.signatures?.[0];
  const pubKey = await recoverPublicKey({ hash: digest, signature: sigHex });
  const pk = hexToBytes(pubKey).slice(1);
  const sig = hexToBytes(sigHex);
  let sBig = BigInt(bytesToHex(sig.slice(32, 64)));
  if (sBig > SECP_N / 2n) sBig = SECP_N - sBig;
  const pad = (u8, n) => { const o = new Array(n).fill(0); u8.forEach((b, i) => (o[i] = b)); return o; };
  return {
    attestor: BigInt(keccak256(bytesToHex(pk))) & ((1n << 160n) - 1n),
    timestamp: BigInt(att.timestamp),
    score: Number(score),
    fields: {
      e_recipient: [...hexToBytes(att.recipient)],
      e_score: pad(utf8(score), E.SCORE_MAX), e_score_len: utf8(score).length,
      e_cond: pad(cond, E.COND_MAX), e_cond_len: cond.length,
      e_addition: pad(add, E.ADD_MAX), e_addition_len: add.length,
      e_signature: [...sig.slice(0, 32), ...hexToBytes(toHex(sBig, { size: 32 }))],
      e_pub_x: [...pk.slice(0, 32)], e_pub_y: [...pk.slice(32, 64)],
    },
  };
}

const ETHOS_EMPTY = {
  e_recipient: new Array(20).fill(0), e_score: new Array(4).fill(0), e_score_len: 0,
  e_cond: new Array(160).fill(0), e_cond_len: 0, e_addition: new Array(512).fill(0), e_addition_len: 0,
  e_signature: new Array(64).fill(0), e_pub_x: new Array(32).fill(0), e_pub_y: new Array(32).fill(0),
};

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

const SECP_N = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;

/** Prover.toml for the circuit. */
export async function proverInputs({ secret, idSecret, attestation, signature, creator, domainSep, typeHash = XGENERAL_TYPEHASH, xIdMax, ethos = null, minScore = 0, burned = BURN_EMPTY_WITNESS }) {
  const a = attestation;
  if (a.substring !== bondSubstring(secret)) throw new Error("attested substring does not match this secret");
  if (a.xHandle !== a.xHandle.toLowerCase()) throw new Error("handle must be lowercase");
  const hb = new TextEncoder().encode(a.xHandle);
  if (hb.length < 1 || hb.length > HANDLE_MAX) throw new Error("handle length");
  if (BigInt(a.xId) >= BigInt(xIdMax)) throw new Error("account is newer than the age bound");
  const digest = attestationDigest(domainSep, a, typeHash);
  const pub = await recoverPublicKey({ hash: digest, signature });
  const pk = hexToBytes(pub).slice(1); // drop 0x04
  const sig = hexToBytes(signature);
  let r = sig.slice(0, 32);
  let sBig = BigInt(bytesToHex(sig.slice(32, 64)));
  if (sBig > SECP_N / 2n) sBig = SECP_N - sBig; // circuit wants low-s; same signature validity
  const s = hexToBytes(toHex(sBig, { size: 32 }));
  const oracleAddr = BigInt(keccak256(bytesToHex(pk))) & ((1n << 160n) - 1n);
  const handle = new Array(HANDLE_MAX).fill(0);
  hb.forEach((b, i) => (handle[i] = b));
  const [dHi, dLo] = splitHalves(domainSep);
  const [tHi, tLo] = splitHalves(typeHash);
  const commitment = commitmentOf(secret, a.xId, creator);
  if (!idSecret) throw new Error("idSecret missing");
  const repId = repIdOf(idSecret, a.xId);
  const arr = (u8) => "[" + Array.from(u8).map((x) => `"${x}"`).join(", ") + "]";
  const e = ethos ? await ethosInputs(ethos, a.xHandle, minScore) : null;
  const ef = e ? e.fields : ETHOS_EMPTY;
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
  ].join("\n") + "\n";
  const ethosOut = e ? { minScore: Number(minScore), attestor: getAddress(toHex(e.attestor, { size: 20 })), timestamp: e.timestamp.toString() } : null;
  return { toml, commitment, repId, ethos: ethosOut, burnedRoot: toHex(BigInt(burned.root), { size: 32 }), oracleAddr: getAddress(toHex(oracleAddr, { size: 20 })), digest };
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
