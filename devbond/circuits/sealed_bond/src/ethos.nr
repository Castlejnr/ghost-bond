// Ethos score through a Primus zkTLS attestation, checked privately.
//
// Primus attestors sign keccak256 of
//   recipient(20) ++ keccak256(url ++ header ++ method ++ body) ++ keccak256(keyName ++ parseType ++ parsePath)
//   ++ data ++ attConditions ++ uint64(timestamp ms, big-endian) ++ additionParams
// (primus-labs/zktls-contracts PrimusZKTLS.encodeAttestation). For the Sealed Dev Bond:
//   - the request is Ethos's public score API for `service:x.com:username:<handle>`, and <handle> is the
//     same handle Flap's X Verifier attested, so the score belongs to the bonded account;
//   - the response field is `$.score`, attested hashed (SHA256_EX): data carries sha256(score digits), and
//     the digits stay private here;
//   - the score must be at least `min_score`.
// Only the attestor's address, the attestation time and min_score are public.

use keccak256::keccak256;
use sha256::sha256_var;

// "https://api.ethos.network/api/v2/score/userkey?userkey=service:x.com:username:"
pub global URL_PREFIX: [u8; 78] = [104, 116, 116, 112, 115, 58, 47, 47, 97, 112, 105, 46, 101, 116, 104, 111, 115, 46, 110, 101, 116, 119, 111, 114, 107, 47, 97, 112, 105, 47, 118, 50, 47, 115, 99, 111, 114, 101, 47, 117, 115, 101, 114, 107, 101, 121, 63, 117, 115, 101, 114, 107, 101, 121, 61, 115, 101, 114, 118, 105, 99, 101, 58, 120, 46, 99, 111, 109, 58, 117, 115, 101, 114, 110, 97, 109, 101, 58];
// header ++ method ++ body as the Primus SDK serializes them for this request: "{}" ++ "GET" ++ ""
pub global REQ_SUFFIX: [u8; 5] = [123, 125, 71, 69, 84];
// keccak256("score" ++ "json" ++ "$.score")
pub global RESOLVE_PRE: [u8; 16] = [115, 99, 111, 114, 101, 106, 115, 111, 110, 36, 46, 115, 99, 111, 114, 101];
// data = {"score":"<64 hex>"}
pub global DATA_PREFIX: [u8; 10] = [123, 34, 115, 99, 111, 114, 101, 34, 58, 34];
pub global DATA_SUFFIX: [u8; 2] = [34, 125];
pub global DATA_LEN: u32 = 76; // 10 + 64 + 2
pub global HANDLE_MAX: u32 = 15;
pub global REQ_MAX: u32 = 98; // 78 + 15 + 5
pub global COND_MAX: u32 = 160;
pub global ADD_MAX: u32 = 512;
pub global MSG_MAX: u32 = 828; // 20 + 32 + 32 + 76 + 160 + 8 + 512
pub global SCORE_MAX: u32 = 4; // Ethos scores are 0..2800

fn hex_char(n: u8) -> u8 {
    if n < 10 { 48 + n } else { 87 + n }
}

pub fn request_hash(handle: [u8; HANDLE_MAX], handle_len: u32) -> [u8; 32] {
    let mut req = [0 as u8; REQ_MAX];
    for i in 0..78 {
        req[i] = URL_PREFIX[i];
    }
    for i in 0..HANDLE_MAX {
        if i < handle_len {
            req[78 + i] = handle[i];
        }
    }
    for i in 0..5 {
        req[78 + handle_len + i] = REQ_SUFFIX[i];
    }
    keccak256(req, 78 + handle_len + 5)
}

/// Builds the signed message and returns its keccak256.
pub fn attestation_digest(
    recipient: [u8; 20],
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    score_hash: [u8; 32],
    cond: [u8; COND_MAX],
    cond_len: u32,
    timestamp: u64,
    addition: [u8; ADD_MAX],
    addition_len: u32,
) -> [u8; 32] {
    assert(cond_len <= COND_MAX);
    assert(addition_len <= ADD_MAX);
    let req_hash = request_hash(handle, handle_len);
    let res_hash = keccak256(RESOLVE_PRE, 16);
    let mut m = [0 as u8; MSG_MAX];
    for i in 0..20 {
        m[i] = recipient[i];
    }
    for i in 0..32 {
        m[20 + i] = req_hash[i];
        m[52 + i] = res_hash[i];
    }
    for i in 0..10 {
        m[84 + i] = DATA_PREFIX[i];
    }
    for i in 0..32 {
        m[94 + 2 * i] = hex_char(score_hash[i] >> 4);
        m[95 + 2 * i] = hex_char(score_hash[i] & 15);
    }
    m[158] = DATA_SUFFIX[0];
    m[159] = DATA_SUFFIX[1];
    // variable tail: attConditions ++ timestamp ++ additionParams
    let ts: [u8; 8] = (timestamp as Field).to_be_bytes();
    let base = 84 + DATA_LEN;
    for i in 0..COND_MAX {
        if i < cond_len {
            m[base + i] = cond[i];
        }
    }
    for i in 0..8 {
        m[base + cond_len + i] = ts[i];
    }
    for i in 0..ADD_MAX {
        if i < addition_len {
            m[base + cond_len + 8 + i] = addition[i];
        }
    }
    keccak256(m, base + cond_len + 8 + addition_len)
}

/// Decimal digits (no sign, no leading zeros except "0") to a number; returns (value, sha256(digits)).
pub fn score_of(digits: [u8; SCORE_MAX], len: u32) -> (u32, [u8; 32]) {
    assert((len >= 1) & (len <= SCORE_MAX));
    let mut v: u32 = 0;
    for i in 0..SCORE_MAX {
        if i < len {
            assert((digits[i] >= 48) & (digits[i] <= 57));
            v = v * 10 + (digits[i] - 48) as u32;
        } else {
            assert(digits[i] == 0);
        }
    }
    if len > 1 {
        assert(digits[0] != 48);
    }
    (v, sha256_var(digits, len as u64))
}

pub fn address_of(pub_x: [u8; 32], pub_y: [u8; 32]) -> Field {
    let mut pk = [0 as u8; 64];
    for i in 0..32 {
        pk[i] = pub_x[i];
        pk[32 + i] = pub_y[i];
    }
    let ph = keccak256(pk, 64);
    let mut addr: Field = 0;
    for i in 12..32 {
        addr = addr * 256 + ph[i] as Field;
    }
    addr
}
