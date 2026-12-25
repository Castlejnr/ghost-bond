// No-post X proof: a Primus zkTLS attestor signed what X's own API returned to the dev's signed-in session,
// so the dev never posts anything. Checked privately, like the Ethos attestation (same Primus format, see
// ethos.nr):
//   request  = https://api.x.com/1.1/account/verify_credentials.json (the account the session belongs to), with the session's
//              headers; url, headers and cookies stay private here and never reach the chain;
//   response = $.id_str, $.screen_name, $.followers_count and $.statuses_count, attested hashed (SHA256_EX):
//              data is {"id_str":"<h>","screen_name":"<h>","followers_count":"<h>","statuses_count":"<h>"};
//   the digits of id_str must equal x_id, screen_name must equal the bonded handle, and the follower and post
//   counts must reach the public floors. Only the floors reach the chain, never the counts.

use keccak256::keccak256;
use sha256::sha256_var;
use crate::ethos::address_of;

pub global URL: [u8; 53] = [104, 116, 116, 112, 115, 58, 47, 47, 97, 112, 105, 46, 120, 46, 99, 111, 109, 47, 49, 46, 49, 47, 97, 99, 99, 111, 117, 110, 116, 47, 118, 101, 114, 105, 102, 121, 95, 99, 114, 101, 100, 101, 110, 116, 105, 97, 108, 115, 46, 106, 115, 111, 110];
pub global URL_LEN: u32 = 53;
pub global RESOLVE: [u8; 116] = [105, 100, 95, 115, 116, 114, 106, 115, 111, 110, 36, 46, 105, 100, 95, 115, 116, 114, 115, 99, 114, 101, 101, 110, 95, 110, 97, 109, 101, 106, 115, 111, 110, 36, 46, 115, 99, 114, 101, 101, 110, 95, 110, 97, 109, 101, 102, 111, 108, 108, 111, 119, 101, 114, 115, 95, 99, 111, 117, 110, 116, 106, 115, 111, 110, 36, 46, 102, 111, 108, 108, 111, 119, 101, 114, 115, 95, 99, 111, 117, 110, 116, 115, 116, 97, 116, 117, 115, 101, 115, 95, 99, 111, 117, 110, 116, 106, 115, 111, 110, 36, 46, 115, 116, 97, 116, 117, 115, 101, 115, 95, 99, 111, 117, 110, 116];
pub global RESOLVE_LEN: u32 = 116;
pub global D1: [u8; 11] = [123, 34, 105, 100, 95, 115, 116, 114, 34, 58, 34];
pub global D2: [u8; 17] = [34, 44, 34, 115, 99, 114, 101, 101, 110, 95, 110, 97, 109, 101, 34, 58, 34];
pub global D4: [u8; 21] = [34, 44, 34, 102, 111, 108, 108, 111, 119, 101, 114, 115, 95, 99, 111, 117, 110, 116, 34, 58, 34];
pub global D5: [u8; 20] = [34, 44, 34, 115, 116, 97, 116, 117, 115, 101, 115, 95, 99, 111, 117, 110, 116, 34, 58, 34];
pub global D3: [u8; 2] = [34, 125];
pub global DATA_LEN: u32 = 327; // 11 + 64 + 17 + 64 + 21 + 64 + 20 + 64 + 2
pub global REQ_MAX: u32 = 1600; // url ++ header ++ method ++ body
pub global COND_MAX: u32 = 200;
pub global ADD_MAX: u32 = 512;
pub global MSG_MAX: u32 = 1171; // 20 + 32 + 32 + 327 + 200 + 8 + 512
pub global COUNT_MAX: u32 = 10; // decimal digits of a count (below 2^32)
pub global HANDLE_MAX: u32 = 15;

/// A decimal count with no leading zeros (zero itself is "0"), padded with zeros after `len` digits.
fn count_of(d: [u8; COUNT_MAX], len: u32) -> u64 {
    assert((len >= 1) & (len <= COUNT_MAX));
    assert((len == 1) | (d[0] != 48));
    let mut v: u64 = 0;
    for i in 0..COUNT_MAX {
        if i < len {
            assert((d[i] >= 48) & (d[i] <= 57));
            v = v * 10 + ((d[i] - 48) as u64);
        } else {
            assert(d[i] == 0);
        }
    }
    v
}

fn hex_char(n: u8) -> u8 {
    if n < 10 { 48 + n } else { 87 + n }
}

/// Decimal digits of x (no leading zeros), right-aligned in 39 bytes; returns (digits, count).
fn decimal(x: u128) -> ([u8; 39], u32) {
    let mut out = [0 as u8; 39];
    let mut v = x;
    let mut n: u32 = 0;
    // write least significant first, then shift left
    let mut rev = [0 as u8; 39];
    for i in 0..39 {
        if (v != 0) | (i == 0) {
            rev[i] = 48 + (v % 10) as u8;
            v = v / 10;
            n += 1;
        }
    }
    for i in 0..39 {
        if i < n {
            out[i] = rev[n - 1 - i];
        }
    }
    (out, n)
}

pub fn verify(
    x_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    recipient: [u8; 20],
    req: [u8; REQ_MAX],
    req_len: u32,
    cond: [u8; COND_MAX],
    cond_len: u32,
    timestamp: u64,
    addition: [u8; ADD_MAX],
    addition_len: u32,
    signature: [u8; 64],
    pub_x: [u8; 32],
    pub_y: [u8; 32],
    followers: [u8; COUNT_MAX],
    followers_len: u32,
    posts: [u8; COUNT_MAX],
    posts_len: u32,
    min_followers: u32,
    min_posts: u32,
) -> Field {
    assert(count_of(followers, followers_len) >= min_followers as u64);
    assert(count_of(posts, posts_len) >= min_posts as u64);
    let followers_hash = sha256_var(followers, followers_len as u64);
    let posts_hash = sha256_var(posts, posts_len as u64);
    assert(req_len <= REQ_MAX);
    assert(cond_len <= COND_MAX);
    assert(addition_len <= ADD_MAX);
    // the request goes to X's own account endpoint; the next byte starts the headers' JSON
    for i in 0..URL_LEN {
        assert(req[i] == URL[i]);
    }
    assert(req[URL_LEN] == 123); // '{'
    let req_hash = keccak256(req, req_len);
    let res_hash = keccak256(RESOLVE, RESOLVE_LEN);
    let (digits, nd) = decimal(x_id);
    let id_hash = sha256_var(digits, nd as u64);
    let mut hb = [0 as u8; HANDLE_MAX];
    for i in 0..HANDLE_MAX {
        hb[i] = handle[i];
    }
    let handle_hash = sha256_var(hb, handle_len as u64);
    let mut m = [0 as u8; MSG_MAX];
    for i in 0..20 {
        m[i] = recipient[i];
    }
    for i in 0..32 {
        m[20 + i] = req_hash[i];
        m[52 + i] = res_hash[i];
    }
    let b = 84;
    for i in 0..11 {
        m[b + i] = D1[i];
    }
    for i in 0..32 {
        m[b + 11 + 2 * i] = hex_char(id_hash[i] >> 4);
        m[b + 12 + 2 * i] = hex_char(id_hash[i] & 15);
    }
    for i in 0..17 {
        m[b + 75 + i] = D2[i];
    }
    for i in 0..32 {
        m[b + 92 + 2 * i] = hex_char(handle_hash[i] >> 4);
        m[b + 93 + 2 * i] = hex_char(handle_hash[i] & 15);
    }
    for i in 0..21 {
        m[b + 156 + i] = D4[i];
    }
    for i in 0..32 {
        m[b + 177 + 2 * i] = hex_char(followers_hash[i] >> 4);
        m[b + 178 + 2 * i] = hex_char(followers_hash[i] & 15);
    }
    for i in 0..20 {
        m[b + 241 + i] = D5[i];
    }
    for i in 0..32 {
        m[b + 261 + 2 * i] = hex_char(posts_hash[i] >> 4);
        m[b + 262 + 2 * i] = hex_char(posts_hash[i] & 15);
    }
    m[b + 325] = D3[0];
    m[b + 326] = D3[1];
    let tail = b + DATA_LEN;
    let ts: [u8; 8] = (timestamp as Field).to_be_bytes();
    for i in 0..COND_MAX {
        if i < cond_len {
            m[tail + i] = cond[i];
        }
    }
    for i in 0..8 {
        m[tail + cond_len + i] = ts[i];
    }
    for i in 0..ADD_MAX {
        if i < addition_len {
            m[tail + cond_len + 8 + i] = addition[i];
        }
    }
    let digest = keccak256(m, tail + cond_len + 8 + addition_len);
    assert(std::ecdsa_secp256k1::verify_signature(pub_x, pub_y, signature, digest));
    address_of(pub_x, pub_y)
}
