// Sealed Dev Bond: setup proof.
//
// Proves, without revealing the X account, that the dev controls it, one of two ways (x_source):
//   x_source = 0, bond post: steps 1-2 below (Flap's X Verifier);
//   x_source = 1, no post: a Reclaim zkTLS attestor signed what X's API returned to the dev's signed-in
//                 session (see reclaim.nr). Nothing is ever posted.
// and in both cases steps 3-7:
//   1. Flap's X Verifier oracle signed an XGeneralProof attestation
//      {tweetId, xHandle, xId, substring} (EIP-712, secp256k1 ECDSA);
//   2. the attested substring is the dev's bond code: 8 ordinary BIP-39 words picked by
//      keccak256(id_secret) (88 bits), so only the person who posted it knows id_secret. There is no
//      label to search for, and the same post serves every later launch (it can be deleted once attested);
//   3. commitment == keccak256(secret ++ uint128(xId) ++ address(creator) ++ keccak256(handle)) >> 8,
//      binding the sealed account to this launch's creator. A fresh `secret` per launch keeps launches of
//      the same account unlinkable through the commitment. Revealing (secret, xId, handle) opens it;
//   4. xId < x_id_max (X hands out account IDs in increasing order, so this is
//      an account-age bound: the account existed before the date x_id_max maps to);
//   5. rep_id == keccak256(id_secret ++ uint128(xId)) >> 8: a pseudonymous ID for the
//      sealed account that stays the same across launches (the dev keeps id_secret),
//      so bonds kept and broken add up to a track record without naming the account;
//   6. optional (ethos_on = 1): a Reclaim zkTLS attestor signed Ethos's score for the same X handle,
//      and that score is at least min_score (see reclaim.nr). The score and the handle stay private;
//   7. the account is not on the burned list (accounts already revealed by a broken bond), so a burned
//      account cannot start a fresh track record with a new id_secret (see burned.nr).
//
// The reveal later happens on-chain with the raw attestation: the contract checks it
// with XGeneralVerifier.verify() and recomputes `commitment` from (secret, xId, creator).

use keccak256::keccak256;
use crate::ethos::address_of;
mod ethos;
mod words;
mod reclaim;
mod reclaim_consts;
mod burned;

global HANDLE_MAX: u32 = 15; // X handles are at most 15 characters
global CODE_WORDS: u32 = 8;
global SUB_MAX: u32 = 71; // 8 words of up to 8 letters + 7 spaces

/// The dev's bond code: 8 BIP-39 words, lowercase, single spaces. Word i is bits [11i, 11i + 11) of
/// keccak256(id_secret), big-endian.
pub fn bond_code(id_secret: [u8; 32]) -> ([u8; SUB_MAX], u32) {
    let n = keccak256(id_secret, 32);
    // first 11 bytes = 88 bits
    let mut acc: Field = 0;
    for i in 0..11 {
        acc = acc * 256 + n[i] as Field;
    }
    let bits: [bool; 88] = acc.to_be_bits();
    let mut out = [0 as u8; SUB_MAX];
    let mut pos: u32 = 0;
    for w in 0..CODE_WORDS {
        let mut idx: u32 = 0;
        for b in 0..11 {
            idx = idx * 2 + (if bits[11 * w + b] { 1 } else { 0 });
        }
        if w > 0 {
            out[pos] = 32;
            pos += 1;
        }
        let word = words::WORDS[idx];
        let wl = words::WORD_LEN[idx] as u32;
        for c in 0..8 {
            if c < wl {
                out[pos + c] = word[c];
            }
        }
        pos += wl;
    }
    (out, pos)
}

fn u128_to_32(x: u128) -> [u8; 32] {
    let b: [u8; 16] = (x as Field).to_be_bytes();
    let mut out = [0 as u8; 32];
    for i in 0..16 {
        out[16 + i] = b[i];
    }
    out
}

fn halves_to_32(hi: Field, lo: Field) -> [u8; 32] {
    let h: [u8; 16] = hi.to_be_bytes();
    let l: [u8; 16] = lo.to_be_bytes();
    let mut out = [0 as u8; 32];
    for i in 0..16 {
        out[i] = h[i];
        out[16 + i] = l[i];
    }
    out
}

/// First 31 bytes of a hash, big-endian, as a field element (== uint256(hash) >> 8).
fn top31(h: [u8; 32]) -> Field {
    let mut acc: Field = 0;
    for i in 0..31 {
        acc = acc * 256 + h[i] as Field;
    }
    acc
}

/// The account's tag on the burned list: the first 15 bytes of keccak256(x_id ++ 0xb0). It is the same for
/// every secret, so a dev who broke a bond can't come back with a new identity, and it names nobody.
pub fn burn_tag_of(x_id: u128) -> u128 {
    let xb: [u8; 16] = (x_id as Field).to_be_bytes();
    let mut pre = [0 as u8; 17];
    for i in 0..16 {
        pre[i] = xb[i];
    }
    pre[16] = 0xb0;
    let h = keccak256(pre, 17);
    let mut t: u128 = 0;
    for i in 0..15 {
        t = t * 256 + (h[i] as u128);
    }
    t
}

/// keccak256(x_id ++ keccak256(handle)): opens the account in a reveal exit.
pub fn account_hash_of(x_id: u128, handle_hash: [u8; 32]) -> [u8; 32] {
    let xb: [u8; 16] = (x_id as Field).to_be_bytes();
    let mut pre = [0 as u8; 48];
    for i in 0..16 {
        pre[i] = xb[i];
    }
    for i in 0..32 {
        pre[16 + i] = handle_hash[i];
    }
    keccak256(pre, 48)
}

/// keccak256(secret ++ creator ++ burn_tag ++ account_hash) >> 8. A sealed exit opens it with the burn tag and
/// the account hash only, so the account stays unnamed; a reveal exit opens it with the handle and ID.
pub fn commitment_of(secret: [u8; 32], x_id: u128, creator: Field, handle_hash: [u8; 32]) -> Field {
    let cb: [u8; 20] = creator.to_be_bytes();
    let tb: [u8; 16] = (burn_tag_of(x_id) as Field).to_be_bytes();
    let ah = account_hash_of(x_id, handle_hash);
    let mut pre = [0 as u8; 100];
    for i in 0..32 {
        pre[i] = secret[i];
    }
    for i in 0..20 {
        pre[32 + i] = cb[i];
    }
    for i in 0..16 {
        pre[52 + i] = tb[i];
    }
    for i in 0..32 {
        pre[68 + i] = ah[i];
    }
    top31(keccak256(pre, 100))
}

pub fn rep_id_of(id_secret: [u8; 32], x_id: u128) -> Field {
    let xb: [u8; 16] = (x_id as Field).to_be_bytes();
    let mut pre = [0 as u8; 48];
    for i in 0..32 {
        pre[i] = id_secret[i];
    }
    for i in 0..16 {
        pre[32 + i] = xb[i];
    }
    top31(keccak256(pre, 48))
}

/// EIP-712 digest of XCheck(address wallet,uint256 xId,bytes32 handleHash,uint32 followers,uint64 post1At,
/// uint64 post10At,uint64 checkedAt) under the given domain separator and type hash.
pub fn xcheck_digest(
    domain: [u8; 32],
    type_hash: [u8; 32],
    wallet: Field,
    x_id: u128,
    handle_hash: [u8; 32],
    followers: u32,
    post1: u64,
    post10: u64,
    checked: u64,
) -> [u8; 32] {
    let w: [u8; 32] = wallet.to_be_bytes();
    let x = u128_to_32(x_id);
    let f = u128_to_32(followers as u128);
    let p1 = u128_to_32(post1 as u128);
    let p10 = u128_to_32(post10 as u128);
    let c = u128_to_32(checked as u128);
    let mut s = [0 as u8; 256];
    for i in 0..32 {
        s[i] = type_hash[i];
        s[32 + i] = w[i];
        s[64 + i] = x[i];
        s[96 + i] = handle_hash[i];
        s[128 + i] = f[i];
        s[160 + i] = p1[i];
        s[192 + i] = p10[i];
        s[224 + i] = c[i];
    }
    let struct_hash = keccak256(s, 256);
    let mut d = [0 as u8; 66];
    d[0] = 0x19;
    d[1] = 0x01;
    for i in 0..32 {
        d[2 + i] = domain[i];
        d[34 + i] = struct_hash[i];
    }
    keccak256(d, 66)
}

pub fn eip712_digest(
    domain: [u8; 32],
    type_hash: [u8; 32],
    tweet_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    x_id: u128,
    substring: [u8; SUB_MAX],
    sub_len: u32,
) -> [u8; 32] {
    let handle_hash = keccak256(handle, handle_len);
    let sub_hash = keccak256(substring, sub_len);
    let t = u128_to_32(tweet_id);
    let x = u128_to_32(x_id);
    let mut s = [0 as u8; 160];
    for i in 0..32 {
        s[i] = type_hash[i];
        s[32 + i] = t[i];
        s[64 + i] = handle_hash[i];
        s[96 + i] = x[i];
        s[128 + i] = sub_hash[i];
    }
    let struct_hash = keccak256(s, 160);
    let mut d = [0 as u8; 66];
    d[0] = 0x19;
    d[1] = 0x01;
    for i in 0..32 {
        d[2 + i] = domain[i];
        d[34 + i] = struct_hash[i];
    }
    keccak256(d, 66)
}

fn main(
    // private: the sealed X account and its attestation
    secret: [u8; 32],
    x_id: u128,
    tweet_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    signature: [u8; 64],
    oracle_pub_x: [u8; 32],
    oracle_pub_y: [u8; 32],
    id_secret: [u8; 32],
    // private: Ethos score attestation (all zero when ethos_on = 0)
    e_score: [u8; 4],
    e_score_len: u32,
    e_provider_hash: [u8; 64],
    e_owner: [u8; 40],
    e_epoch: u32,
    e_signature: [u8; 64],
    e_pub_x: [u8; 32],
    e_pub_y: [u8; 32],
    // private: the X check (x_source = 1), signed by the bond helper's signer after the dev's Sign in with X
    c_followers: u32,
    c_post1: u64,
    c_post10: u64,
    b_low_value: Field,
    b_low_next_index: Field,
    b_low_next_value: Field,
    b_low_index: u32,
    b_path: [Field; 10],
    // public
    commitment: pub Field,
    creator: pub Field,
    domain_hi: pub Field,
    domain_lo: pub Field,
    type_hi: pub Field,
    type_lo: pub Field,
    oracle_addr: pub Field,
    x_id_max: pub Field,
    rep_id: pub Field,
    ethos_on: pub Field,
    min_score: pub Field,
    ethos_attestor: pub Field,
    ethos_timestamp: pub Field,
    burned_root: pub Field,
    x_source: pub Field,
    x_timestamp: pub Field,
    min_followers: pub Field,
    min_posts: pub Field,
) {
    // handle: 1..15 bytes, zero padded
    assert((handle_len >= 1) & (handle_len <= HANDLE_MAX));
    for i in 0..HANDLE_MAX {
        if i >= handle_len {
            assert(handle[i] == 0);
        } else {
            // lowercase X handle characters: a-z, 0-9, _
            let c = handle[i];
            assert(((c >= 97) & (c <= 122)) | ((c >= 48) & (c <= 57)) | (c == 95));
        }
    }

    assert(x_source * (1 - x_source) == 0);
    min_followers.assert_max_bit_size::<32>();
    min_posts.assert_max_bit_size::<32>();
    if x_source == 1 {
        // no post: the bond helper read the account after the dev approved Sign in with X in X's own app, and
        // signed (EIP-712, domain and type in domain_hi..type_lo, signer in oracle_addr) only these values,
        // tied to the launch wallet
        let t = seconds_of(x_timestamp);
        let digest = xcheck_digest(
            halves_to_32(domain_hi, domain_lo),
            halves_to_32(type_hi, type_lo),
            creator,
            x_id,
            keccak256(handle, handle_len),
            c_followers,
            c_post1,
            c_post10,
            t,
        );
        assert(std::ecdsa_secp256k1::verify_signature(oracle_pub_x, oracle_pub_y, signature, digest));
        assert(address_of(oracle_pub_x, oracle_pub_y) == oracle_addr);
        assert(c_followers >= min_followers as u32);
        // activity: 10+ own posts or replies in the 30 days before the check, the newest in the last 7 days and
        // the 10th newest at least 14 days before it (a burst right before the check doesn't pass)
        assert((min_posts == 0) | (min_posts == 10));
        if min_posts == 10 {
            assert(c_post1 <= t);
            assert(c_post1 + 7 * 86400 >= t);
            assert(c_post10 + 30 * 86400 > t);
            assert(c_post10 + 14 * 86400 <= c_post1);
        }
    } else {
        assert(x_timestamp == 0);
        // the post path can't see follower or post counts
        assert(min_followers == 0);
        assert(min_posts == 0);
        bond_post(id_secret, domain_hi, domain_lo, type_hi, type_lo, tweet_id, handle, handle_len, x_id, signature, oracle_pub_x, oracle_pub_y, oracle_addr);
    }

    // 3. commitment binds secret, account and creator
    assert(commitment_of(secret, x_id, creator, keccak256(handle, handle_len)) == commitment);

    // 4. account-age bound
    x_id_max.assert_max_bit_size::<128>();
    assert(x_id < (x_id_max as u128));

    // 5. track-record ID for this sealed account
    assert(rep_id_of(id_secret, x_id) == rep_id);

    // 7. not a burned account (checked by its burn tag, which names nobody)
    burned::assert_not_burned(
        burn_tag_of(x_id),
        b_low_value,
        b_low_next_index,
        b_low_next_value,
        b_low_index,
        b_path,
        burned_root,
    );

    // 6. Ethos score, if claimed
    ethos_check(ethos_on, min_score, ethos_attestor, ethos_timestamp, x_source, handle, handle_len, e_score, e_score_len, e_provider_hash, e_owner, e_epoch, e_signature, e_pub_x, e_pub_y);
}

fn bond_post(
    id_secret: [u8; 32],
    domain_hi: Field,
    domain_lo: Field,
    type_hi: Field,
    type_lo: Field,
    tweet_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    x_id: u128,
    signature: [u8; 64],
    oracle_pub_x: [u8; 32],
    oracle_pub_y: [u8; 32],
    oracle_addr: Field,
) {
    // 1-2. the oracle signed the attestation for this identity's 8-word code
    let (substring, sub_len) = bond_code(id_secret);
    let digest = eip712_digest(
        halves_to_32(domain_hi, domain_lo),
        halves_to_32(type_hi, type_lo),
        tweet_id,
        handle,
        handle_len,
        x_id,
        substring,
        sub_len,
    );
    assert(std::ecdsa_secp256k1::verify_signature(oracle_pub_x, oracle_pub_y, signature, digest));

    // the public key is the oracle's (address = last 20 bytes of keccak(pubkey))
    let mut pk = [0 as u8; 64];
    for i in 0..32 {
        pk[i] = oracle_pub_x[i];
        pk[32 + i] = oracle_pub_y[i];
    }
    let ph = keccak256(pk, 64);
    let mut addr: Field = 0;
    for i in 12..32 {
        addr = addr * 256 + ph[i] as Field;
    }
    assert(addr == oracle_addr);
}

/// Attestation times are public in ms (as the contract keeps them); Reclaim signs whole seconds.
fn seconds_of(ms: Field) -> u64 {
    ms.assert_max_bit_size::<64>();
    let t = ms as u64;
    assert(t % 1000 == 0);
    t / 1000
}

fn ethos_check(
    ethos_on: Field,
    min_score: Field,
    ethos_attestor: Field,
    ethos_timestamp: Field,
    x_source: Field,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    e_score: [u8; 4],
    e_score_len: u32,
    e_provider_hash: [u8; 64],
    e_owner: [u8; 40],
    e_epoch: u32,
    e_signature: [u8; 64],
    e_pub_x: [u8; 32],
    e_pub_y: [u8; 32],
) {
    assert(ethos_on * (1 - ethos_on) == 0);
    if ethos_on == 1 {
        min_score.assert_max_bit_size::<16>();
        let (att, score) = reclaim::ethos_claim(
            handle,
            handle_len,
            e_score,
            e_score_len,
            e_provider_hash,
            e_owner,
            seconds_of(ethos_timestamp),
            e_epoch,
            e_signature,
            e_pub_x,
            e_pub_y,
        );
        assert(score >= min_score as u64);
        assert(att == ethos_attestor);
    } else {
        assert(min_score == 0);
        assert(ethos_timestamp == 0);
        assert(ethos_attestor == 0);
    }
}
