// Helpers shared by the attestation checks.
use keccak256::keccak256;

/// Ethereum address of a secp256k1 public key (x, y), as a Field.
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
