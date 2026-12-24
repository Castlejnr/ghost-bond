// Burned-account check: X accounts revealed by a broken bond are kept on-chain in an indexed Merkle tree
// (SealedBondBurnList, Poseidon2 over BN254, depth 10). Each leaf is (value, nextIndex, nextValue) and the
// leaves form a sorted linked list. Showing that x is not in the tree = showing a "low" leaf with
// value < x < nextValue (nextValue 0 = end of list) under the current root. The account ID stays private.

use poseidon::poseidon2::Poseidon2;

pub global DEPTH: u32 = 10;

pub fn leaf_hash(value: Field, next_index: Field, next_value: Field) -> Field {
    Poseidon2::hash([value, next_index, next_value], 3)
}

pub fn root_of(leaf: Field, index: u32, path: [Field; DEPTH]) -> Field {
    let mut node = leaf;
    let mut i = index;
    for l in 0..DEPTH {
        let left_child = (i & 1) == 0;
        node = if left_child { Poseidon2::hash([node, path[l]], 2) } else { Poseidon2::hash([path[l], node], 2) };
        i = i >> 1;
    }
    assert(i == 0);
    node
}

pub fn assert_not_burned(
    x: u128,
    low_value: Field,
    low_next_index: Field,
    low_next_value: Field,
    low_index: u32,
    path: [Field; DEPTH],
    root: Field,
) {
    low_value.assert_max_bit_size::<128>();
    low_next_value.assert_max_bit_size::<128>();
    low_next_index.assert_max_bit_size::<32>();
    assert(root_of(leaf_hash(low_value, low_next_index, low_next_value), low_index, path) == root);
    assert((low_value as u128) < x);
    assert((low_next_value == 0) | (x < (low_next_value as u128)));
}
