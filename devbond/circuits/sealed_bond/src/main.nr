// Sealed Dev Bond: setup proof.
//
// Proves, without revealing the X account, that:
//   1. Flap's X Verifier oracle signed an XGeneralProof attestation
//      {tweetId, xHandle, xId, substring} (EIP-712, secp256k1 ECDSA);
//   2. the attested substring is "flapbond:" + hex(keccak256(secret)[0..20]),
//      so only the person who made the tweet can know `secret`;
//   3. commitment == keccak256(secret ++ uint128(xId) ++ address(creator)) >> 8,
//      binding the sealed account to this launch's creator;
//   4. xId < x_id_max (X hands out account IDs in increasing order, so this is
//      an account-age bound: the account existed before the date x_id_max maps to);
//   5. rep_id == keccak256(id_secret ++ uint128(xId)) >> 8: a pseudonymous ID for the
//      sealed account that stays the same across launches (the dev keeps id_secret),
//      so bonds kept and broken add up to a track record without naming the account;
//   6. optional (ethos_on = 1): a Primus zkTLS attestor signed Ethos's score for the same X handle,
//      and that score is at least min_score (see ethos.nr). The score and the handle stay private;
//   7. the account is not on the burned list (accounts already revealed by a broken bond), so a burned
//      account cannot start a fresh track record with a new id_secret (see burned.nr).
//
// The reveal later happens on-chain with the raw attestation: the contract checks it
// with XGeneralVerifier.verify() and recomputes `commitment` from (secret, xId, creator).

use keccak256::keccak256;
mod ethos;
mod burned;

global HANDLE_MAX: u32 = 15; // X handles are at most 15 characters
global PREFIX: [u8; 9] = [102, 108, 97, 112, 98, 111, 110, 100, 58]; // "flapbond:"
global SUB_LEN: u32 = 49; // 9 + 40 hex chars

fn hex_char(n: u8) -> u8 {
    if n < 10 { 48 + n } else { 87 + n } // '0'..'9', 'a'..'f'
}

/// The attested substring for a secret: "flapbond:" + 40 lowercase hex chars.
pub fn bond_substring(secret: [u8; 32]) -> [u8; SUB_LEN] {
    let n = keccak256(secret, 32);
    let mut out = [0 as u8; SUB_LEN];
    for i in 0..9 {
        out[i] = PREFIX[i];
    }
    for i in 0..20 {
        out[9 + 2 * i] = hex_char(n[i] >> 4);
        out[10 + 2 * i] = hex_char(n[i] & 15);
    }
    out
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

pub fn commitment_of(secret: [u8; 32], x_id: u128, creator: Field) -> Field {
    let xb: [u8; 16] = (x_id as Field).to_be_bytes();
    let cb: [u8; 20] = creator.to_be_bytes();
    let mut pre = [0 as u8; 68];
    for i in 0..32 {
        pre[i] = secret[i];
    }
    for i in 0..16 {
        pre[32 + i] = xb[i];
    }
    for i in 0..20 {
        pre[48 + i] = cb[i];
    }
    top31(keccak256(pre, 68))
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

pub fn eip712_digest(
    domain: [u8; 32],
    type_hash: [u8; 32],
    tweet_id: u128,
    handle: [u8; HANDLE_MAX],
    handle_len: u32,
    x_id: u128,
    substring: [u8; SUB_LEN],
) -> [u8; 32] {
    let handle_hash = keccak256(handle, handle_len);
    let sub_hash = keccak256(substring, SUB_LEN);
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
    e_recipient: [u8; 20],
    e_score: [u8; 4],
    e_score_len: u32,
    e_cond: [u8; 160],
    e_cond_len: u32,
    e_addition: [u8; 512],
    e_addition_len: u32,
    e_signature: [u8; 64],
    e_pub_x: [u8; 32],
    e_pub_y: [u8; 32],
    // private: burned-list non-membership witness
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
) {
    // handle: 1..15 bytes, zero padded
    assert((handle_len >= 1) & (handle_len <= HANDLE_MAX));
    for i in 0..HANDLE_MAX {
        if i >= handle_len {
            assert(handle[i] == 0);
        }
    }

    // 1-2. the oracle signed the attestation for this secret's substring
    let substring = bond_substring(secret);
    let digest = eip712_digest(
        halves_to_32(domain_hi, domain_lo),
        halves_to_32(type_hi, type_lo),
        tweet_id,
        handle,
        handle_len,
        x_id,
        substring,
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

    // 3. commitment binds secret, account and creator
    assert(commitment_of(secret, x_id, creator) == commitment);

    // 4. account-age bound
    x_id_max.assert_max_bit_size::<128>();
    assert(x_id < (x_id_max as u128));

    // 5. track-record ID for this sealed account
    assert(rep_id_of(id_secret, x_id) == rep_id);

    // 7. not a burned account
    burned::assert_not_burned(
        x_id,
        b_low_value,
        b_low_next_index,
        b_low_next_value,
        b_low_index,
        b_path,
        burned_root,
    );

    // 6. Ethos score, if claimed
    assert(ethos_on * (1 - ethos_on) == 0);
    if ethos_on == 1 {
        let (score, score_hash) = ethos::score_of(e_score, e_score_len);
        min_score.assert_max_bit_size::<16>();
        assert(score >= (min_score as u32));
        ethos_timestamp.assert_max_bit_size::<64>();
        let digest = ethos::attestation_digest(
            e_recipient,
            handle,
            handle_len,
            score_hash,
            e_cond,
            e_cond_len,
            ethos_timestamp as u64,
            e_addition,
            e_addition_len,
        );
        assert(std::ecdsa_secp256k1::verify_signature(e_pub_x, e_pub_y, e_signature, digest));
        assert(ethos::address_of(e_pub_x, e_pub_y) == ethos_attestor);
    } else {
        assert(min_score == 0);
        assert(ethos_attestor == 0);
        assert(ethos_timestamp == 0);
    }
}
