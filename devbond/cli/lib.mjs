// Shared helpers for the Sealed Dev Bond CLI. Every value here must match
// circuits/sealed_bond/src/main.nr and contracts/src/devbond/SealedBondLauncher.sol.
import {
  keccak256, encodePacked, toHex, hexToBytes, bytesToHex, hashTypedData, recoverPublicKey,
  getAddress, isHex,
} from "viem";
import { randomBytes } from "node:crypto";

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
export async function proverInputs({ secret, idSecret, attestation, signature, creator, domainSep, typeHash = XGENERAL_TYPEHASH, xIdMax }) {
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
    `commitment = "${commitment}"`,
    `creator = "${BigInt(getAddress(creator))}"`,
    `domain_hi = "${dHi}"`,
    `domain_lo = "${dLo}"`,
    `type_hi = "${tHi}"`,
    `type_lo = "${tLo}"`,
    `oracle_addr = "${oracleAddr}"`,
    `x_id_max = "${BigInt(xIdMax)}"`,
    `rep_id = "${repId}"`,
  ].join("\n") + "\n";
  return { toml, commitment, repId, oracleAddr: getAddress(toHex(oracleAddr, { size: 20 })), digest };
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
