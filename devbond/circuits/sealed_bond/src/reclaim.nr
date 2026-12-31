// Reclaim Protocol zkTLS claims, checked privately.
//
// A Reclaim attestor fetched the page over TLS together with the dev, checked the request's regexes against
// what the server returned, and signed (EIP-191 personal_sign) the text
//   "0x" ++ hex(keccak256("http\n" ++ parameters ++ "\n" ++ context)) ++ "\n" ++ "0x" ++ owner ++ "\n"
//   ++ decimal(timestampS) ++ "\n" ++ decimal(epoch)
// where parameters is the canonical JSON of the request (url, method, public headers, regexes) and context is
// {"extractedParameters":{...the regex groups...},"providerHash":"0x..."}. The circuit rebuilds both strings
// from fixed pieces (reclaim_consts.nr, generated from devbond/cli/lib.mjs) and the private values, so the
// handle, the X id and the counts never reach the chain. Two claims are used:
//   - x_claim: X's own account endpoint for the dev's signed-in session (the no-post X proof). Cookies and
//     tokens were Reclaim secret headers, so they are not in the parameters at all;
//   - ethos_claim: Ethos's public score API for the bonded handle.
// Public: the attestor's address (from the recovered key), the claim time and the floors.

use keccak256::keccak256;
use crate::ethos::address_of;
use crate::reclaim_consts::{
    XA, XA_LEN, XB, XB_LEN, XC, XC_LEN, XD, XD_LEN, XE, XE_LEN, XF, XF_LEN, XG, XG_LEN, XH, XH_LEN, XI, XI_LEN,
    XJ, XJ_LEN, XK, XK_LEN, XL, XL_LEN, XM, XM_LEN, XN, XN_LEN, X_MAX, X_GEO_MAX, X_HEADERS_MAX, X_RUNTIME_MAX,
    X_TOKEN_MAX, E_PRE, E_PRE_LEN, E_MID, E_MID_LEN, PH, PH_LEN, END, END_LEN,
};

pub global HANDLE_MAX: u32 = 15;
pub global COUNT_MAX: u32 = 10;
pub global ID_DIGITS_MAX: u32 = 20;
pub global SCORE_MAX: u32 = 4;
pub global E_MAX: u32 = 460; // E_PRE + 15 + E_MID + 4 + PH + 64 + END
// "\x19Ethereum Signed Message:\n"
global EIP191: [u8; 26] = [25, 69, 116, 104, 101, 114, 101, 117, 109, 32, 83, 105, 103, 110, 101, 100, 32, 77, 101, 115, 115, 97, 103, 101, 58, 10];

fn hex_char(n: u8) -> u8 {
    if n < 10 { 48 + n } else { 87 + n }
}

fn is_lower_hex(c: u8) -> bool {
    ((c >= 48) & (c <= 57)) | ((c >= 97) & (c <= 102))
}

/// Decimal digits of x (no leading zeros), left-aligned in 20 bytes; returns (digits, count).
pub fn decimal(x: u64) -> ([u8; 20], u32) {
    let mut rev = [0 as u8; 20];
    let mut v = x;
    let mut n: u32 = 0;
    for i in 0..20 {
        if (v != 0) | (i == 0) {
            rev[i] = 48 + (v % 10) as u8;
            v = v / 10;
            n += 1;
        }
    }
    let mut out = [0 as u8; 20];
    for i in 0..20 {
        if i < n {
            out[i] = rev[n - 1 - i];
        }
    }
    (out, n)
}

/// A decimal count with no leading zeros (zero itself is "0"), padded with zeros after `len` digits.
pub fn count_of<let N: u32>(d: [u8; N], len: u32) -> u64 {
    assert((len >= 1) & (len <= N));
    assert((len == 1) | (d[0] != 48));
    let mut v: u64 = 0;
    for i in 0..N {
        if i < len {
            assert((d[i] >= 48) & (d[i] <= 57));
            v = v * 10 + ((d[i] - 48) as u64);
        } else {
            assert(d[i] == 0);
        }
    }
    v
}

/// The attestor's address, if it signed this claim identifier at this time.
pub fn signer(
    identifier: [u8; 32],
    owner: [u8; 40],
    timestamp_s: u64,
    epoch: u32,
    signature: [u8; 64],
    pub_x: [u8; 32],
    pub_y: [u8; 32],
) -> Field {
    for i in 0..40 {
        assert(is_lower_hex(owner[i]));
    }
    let (td, tn) = decimal(timestamp_s);
    assert(tn == 10);
    assert((epoch >= 1) & (epoch <= 9999));
    let (ed, en) = decimal(epoch as u64);
    let len = 121 + en; // 66 + 1 + 42 + 1 + 10 + 1 + epoch digits
    let mut m = [0 as u8; 154]; // 26 + 3 + 125
    for i in 0..26 {
        m[i] = EIP191[i];
    }
    m[26] = 49; // "1"
    m[27] = 50; // "2"
    m[28] = 48 + (len - 120) as u8;
    let b = 29;
    m[b] = 48;
    m[b + 1] = 120; // "0x"
    for i in 0..32 {
        m[b + 2 + 2 * i] = hex_char(identifier[i] >> 4);
        m[b + 3 + 2 * i] = hex_char(identifier[i] & 15);
    }
    m[b + 66] = 10;
    m[b + 67] = 48;
    m[b + 68] = 120;
    for i in 0..40 {
        m[b + 69 + i] = owner[i];
    }
    m[b + 109] = 10;
    for i in 0..10 {
        m[b + 110 + i] = td[i];
    }
    m[b + 120] = 10;
    for i in 0..4 {
        if i < en {
            m[b + 121 + i] = ed[i];
        }
    }
    let digest = keccak256(m, 29 + len);
    assert(std::ecdsa_secp256k1::verify_signature(pub_x, pub_y, signature, digest));
    address_of(pub_x, pub_y)
}

/// Copies the first `n` bytes of `src` into `m` at `at`; returns the new end.
fn put<let M: u32, let N: u32>(m: &mut [u8; M], at: u32, src: [u8; N], n: u32) -> u32 {
    assert(n <= N);
    for i in 0..N {
        if i < n {
            m[at + i] = src[i];
        }
    }
    at + n
}

fn put_hash<let M: u32>(m: &mut [u8; M], at: u32, provider_hash: [u8; 64]) -> u32 {
    for i in 0..64 {
        assert(is_lower_hex(provider_hash[i]));
    }
    let mut p = put(m, at, PH, PH_LEN);
    p = put(m, p, provider_hash, 64);
    put(m, p, END, END_LEN)
}

/// Bytes in [32, 126] other than { and }: inside the claim's headers object or browserRuntime object, such a value
/// can't close the object early or open a nested one, so the keys around it are the provider's.
fn assert_no_braces<let N: u32>(v: [u8; N], len: u32) {
    assert(len <= N);
    for i in 0..N {
        if i < len {
            let c = v[i];
            assert((c >= 32) & (c <= 126) & (c != 123) & (c != 125));
        } else {
            assert(v[i] == 0);
        }
    }
}

/// 1..N bytes of A-Z a-z 0-9 : _ . - (Reclaim's runtime ids); no quote, so it can't end its JSON string.
fn assert_token<let N: u32>(v: [u8; N], len: u32) {
    assert((len >= 1) & (len <= N));
    for i in 0..N {
        if i < len {
            let c = v[i];
            assert(((c >= 65) & (c <= 90)) | ((c >= 97) & (c <= 122)) | ((c >= 48) & (c <= 58)) | (c == 95) | (c == 46) | (c == 45));
        } else {
            assert(v[i] == 0);
        }
    }
}

/// The launch wallet as 40 lowercase hex characters.
fn wallet_hex(creator: Field) -> [u8; 40] {
    let b: [u8; 32] = creator.to_be_bytes();
    let mut out = [0 as u8; 40];
    for i in 0..12 {
        assert(b[i] == 0);
    }
    for i in 0..20 {
        out[2 * i] = hex_char(b[12 + i] >> 4);
        out[2 * i + 1] = hex_char(b[12 + i] & 15);
    }
    out
}

/// No-post X proof (Reclaim Builder, our private X provider): the attestor read X's Edit profile page for the
/// signed-in session (served only to the account's owner) and signed that it belongs to account `x_id`, whose
/// screen name is `screen` (any case; must equal the lowercase bonded handle), with this follower count, for
/// the launch wallet `creator` (the session's contextAddress). The values Reclaim's runtime fills in (headers,
/// a country hint, runtime and TEE ids) stay private; they're only checked to keep the JSON structure ours.
pub fn x_claim(
    x_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    creator: Field,
    screen: [u8; HANDLE_MAX],
    followers: [u8; COUNT_MAX],
    followers_len: u32,
    geo: [u8; X_GEO_MAX],
    geo_len: u32,
    headers: [u8; X_HEADERS_MAX],
    headers_len: u32,
    runtime: [u8; X_RUNTIME_MAX],
    runtime_len: u32,
    tokens: [[u8; X_TOKEN_MAX]; 4],
    token_lens: [u32; 4],
    provider_hash: [u8; 64],
    owner: [u8; 40],
    timestamp_s: u64,
    epoch: u32,
    signature: [u8; 64],
    pub_x: [u8; 32],
    pub_y: [u8; 32],
) -> (Field, u64) {
    let nf = count_of(followers, followers_len);
    // the screen name, lowercased, is the bonded handle
    for i in 0..HANDLE_MAX {
        let c = screen[i];
        if i < handle_len {
            let upper = (c >= 65) & (c <= 90);
            assert(upper | (c == handle[i]));
            if upper {
                assert(c + 32 == handle[i]);
            }
        } else {
            assert(c == 0);
        }
    }
    (x_id as Field).assert_max_bit_size::<64>();
    let (idd, idn) = decimal(x_id as u64);
    assert(idn <= ID_DIGITS_MAX);
    assert(geo_len <= X_GEO_MAX);
    for i in 0..X_GEO_MAX {
        if i < geo_len {
            assert((geo[i] >= 65) & (geo[i] <= 90));
        } else {
            assert(geo[i] == 0);
        }
    }
    assert_no_braces(headers, headers_len);
    assert_no_braces(runtime, runtime_len);
    for t in 0..4 {
        assert_token(tokens[t], token_lens[t]);
    }
    for i in 0..64 {
        assert(is_lower_hex(provider_hash[i]));
    }
    let mut m = [0 as u8; X_MAX];
    // parameters
    let mut p = put(&mut m, 0, XA, XA_LEN);
    p = put(&mut m, p, geo, geo_len);
    p = put(&mut m, p, XB, XB_LEN);
    p = put(&mut m, p, headers, headers_len);
    p = put(&mut m, p, XC, XC_LEN);
    p = put(&mut m, p, followers, followers_len);
    p = put(&mut m, p, XD, XD_LEN);
    p = put(&mut m, p, idd, idn);
    p = put(&mut m, p, XE, XE_LEN);
    p = put(&mut m, p, screen, handle_len);
    // the regexes, then the context
    p = put(&mut m, p, XF, XF_LEN);
    p = put(&mut m, p, runtime, runtime_len);
    p = put(&mut m, p, XG, XG_LEN);
    p = put(&mut m, p, wallet_hex(creator), 40);
    p = put(&mut m, p, XH, XH_LEN);
    p = put(&mut m, p, followers, followers_len);
    p = put(&mut m, p, XD, XD_LEN);
    p = put(&mut m, p, idd, idn);
    p = put(&mut m, p, XE, XE_LEN);
    p = put(&mut m, p, screen, handle_len);
    p = put(&mut m, p, XI, XI_LEN);
    p = put(&mut m, p, tokens[0], token_lens[0]);
    p = put(&mut m, p, XJ, XJ_LEN);
    p = put(&mut m, p, tokens[1], token_lens[1]);
    p = put(&mut m, p, XK, XK_LEN);
    p = put(&mut m, p, provider_hash, 64);
    p = put(&mut m, p, XL, XL_LEN);
    p = put(&mut m, p, tokens[2], token_lens[2]);
    p = put(&mut m, p, XM, XM_LEN);
    p = put(&mut m, p, tokens[3], token_lens[3]);
    p = put(&mut m, p, XN, XN_LEN);
    let identifier = keccak256(m, p);
    (signer(identifier, owner, timestamp_s, epoch, signature, pub_x, pub_y), nf)
}

/// Ethos score of the bonded handle; returns (attestor, score).
pub fn ethos_claim(
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    score: [u8; SCORE_MAX],
    score_len: u32,
    provider_hash: [u8; 64],
    owner: [u8; 40],
    timestamp_s: u64,
    epoch: u32,
    signature: [u8; 64],
    pub_x: [u8; 32],
    pub_y: [u8; 32],
) -> (Field, u64) {
    let s = count_of(score, score_len);
    let mut m = [0 as u8; E_MAX];
    let mut p = put(&mut m, 0, E_PRE, E_PRE_LEN);
    p = put(&mut m, p, handle, handle_len);
    p = put(&mut m, p, E_MID, E_MID_LEN);
    p = put(&mut m, p, score, score_len);
    p = put_hash(&mut m, p, provider_hash);
    let identifier = keccak256(m, p);
    (signer(identifier, owner, timestamp_s, epoch, signature, pub_x, pub_y), s)
}
