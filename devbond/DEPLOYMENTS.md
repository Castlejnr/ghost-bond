# Sealed Dev Bond: BNB Testnet (chain 97)

Deployed Dec 24, 2026 by `script/DeploySealedBond.s.sol` through the `BNB testnet` workflow, against the Trigger-wired Ghost Dividends vault factory, with the sealed track record, vouches, the private Ethos score floor and the burned list. (Retired: `0xbC58dd656a8e05293268599c2915B1B886E7e5f7`, first vault factory; `0xe817882fcefEEB73E7570A591dE78ca0Ebca9ec7`, before the track record; `0x4B0B856Bd7EAd20945d9C22Fd5a0F7776b271E45`, before Ethos and the burned list.)

| Contract | Address |
|---|---|
| SealedBondLauncherFactory (lf-v1) | `0xC8196E45025e4654127f27675B82598C6a79b413` |
| UpgradeableBeacon | `0x8591Fd5B905028AeCF62fAe458bFd1C67Ae5fC64` |
| SealedBondLauncher implementation (beacon) | `0x6F3DD4f0E4D9529c22D0D8705cCbB50f4E420f6C` |
| BondHonkVerifier (UltraHonk, circuits/sealed_bond) | `0x312b210706D5c236Fd3a084cE56585788f92396d` |
| SealedBondBurnList (burned accounts, Poseidon2 indexed Merkle tree) | `0xB1e01513C56edb62Ca4431E7bDcCd237dc8b62De` |
| Poseidon2Hasher (vendored zemse/poseidon2-evm Yul) | `0xe65d66f004C10715f7835A6b62d41096a2D97d18` |
| RelationsLib (CREATE2, salt 0) | `0x1D170Ce175764aE26C78168224f29c0F544eb141` |
| ZKTranscriptLib (CREATE2, salt 0) | `0xB8720Dd0Ac653a0BBB0d26AA7b44A2F3D718461D` |

Wired to:

| | |
|---|---|
| Pool Launch Portal (Hub) | `0x000042108465206185A077Edc3F3fd2b49060000` |
| Ghost Dividends vault factory (VAULT slot) | `0xe560f17C56b3058c79CF0F1CEFd8918e22330e8d` |
| Flap Trigger | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Primus Network attestor (Ethos score) | `0x0DE886e31723e64Aa72e51977B14475fB66a9f72` |
| Flap X Verifier | `0x236C4AF8e0674fB22a139DDE4C2A518CBA819932` (oracle `0xDE3C6ceF1e75e8A7EA6eEd7bf65EE627214F0d87`) |
| X Verifier EIP-712 domain | `XGeneralVerifier` v1 → `0x853d04a8e4ef3122527c2136d44b21ee338be170a699394ecd8d0cd1a3dd22db` |

Creating a launch costs the Portal's salt-lock fee (0.005 tBNB) + the Trigger fee (0.0002 tBNB) + the dev's optional BNB stake, and about 3.2M gas with the bond proof. The live Portal refused raises of 2 tBNB or less in a fork test (50% of supply in the pool) and accepted 2.5 tBNB.

## Making a bond (dev side)

```sh
cd devbond/cli && npm ci
node bond.mjs secret                       # prints the line to tweet from the X account being bonded
node bond.mjs attest <tweetId>             # Flap's X Verifier oracle attests it (chain 97)
node bond.mjs prove --creator <wallet> --before 2025-06-01   # needs nargo 1.0.0-beta.26 and bb 5.3.0
```

Paste `bond-proof.json` into the Sealed Dev Bond creation page. `node bond.mjs exit-args` prints the early-exit arguments, which publish the X account.
