// Test helper (not part of the bond proof): prints the Poseidon2 hashes the burned list uses, so test
// vectors can be built from the same hash the circuit uses. Prints zeros[0..10] and the empty-tree root
// (only the sentinel leaf (0, 0, 0) at index 0).
use poseidon::poseidon2::Poseidon2;

fn main(dummy: Field) {
    let mut zeros = [0; 11];
    for l in 0..10 {
        zeros[l + 1] = Poseidon2::hash([zeros[l], zeros[l]], 2);
    }
    let mut node = Poseidon2::hash([0, 0, 0], 3);
    for l in 0..10 {
        node = Poseidon2::hash([node, zeros[l]], 2);
    }
    for l in 0..11 {
        println(zeros[l]);
    }
    println(node);
    assert(dummy == 0);
}
