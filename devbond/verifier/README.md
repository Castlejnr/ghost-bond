# Sealed bond verifier

`src/BondHonkVerifier.sol` is generated, never edited by hand:

```sh
cd devbond/circuits/sealed_bond
nargo compile && nargo execute
bb prove -b target/sealed_bond.json -w target/sealed_bond.gz -o target/proof --write_vk -t evm
bb write_solidity_verifier -k target/proof/vk -o ../../verifier/src/BondHonkVerifier.sol -t evm
cd ../../verifier && forge build --sizes
```

Toolchain: nargo 1.0.0-beta.26, bb 5.3.0 (from `@aztec/bb.js@5.3.0`). The CI workflow `devbond.yml` runs exactly this.
