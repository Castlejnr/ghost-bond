# Sealed Dev Bond: BNB Testnet (chain 97)

Deployed Dec 24, 2026 by `script/DeploySealedBond.s.sol` through the `BNB testnet` workflow, against the Trigger-wired Ghost Dividends vault factory, with the sealed track record, vouches with voucher rewards, the private Ethos score floor, the burned list by burn tag, the no-post X proof and the dev's choice on reveal. (Retired: `0xbC58dd656a8e05293268599c2915B1B886E7e5f7`, first vault factory; `0xe817882fcefEEB73E7570A591dE78ca0Ebca9ec7`, before the track record; `0x4B0B856Bd7EAd20945d9C22Fd5a0F7776b271E45`, before Ethos and the burned list; `0xC8196E45025e4654127f27675B82598C6a79b413`, before voucher rewards and the no-post proof; `0x02a196f0943a79620e61219D57334697F3182434` and `0xA5E4Cb64261114AfE85aEd0dbecbA8E1D96B03e5`, before sealed breaks left no trace and the new vault factory.)

| Contract | Address |
|---|---|
| SealedBondLauncherFactory (lf-v1) | `0x16dB5C1DbaDDdC10e28813E709b01b22AE00177F` |
| UpgradeableBeacon | read `beacon()` on the factory |
| SealedBondLauncher implementation (beacon) | `0xCfBffC816c16f3f2De6A0b1C1D3F7d20d64F9D0e` |
| BondHonkVerifier (UltraHonk, circuits/sealed_bond) | `0xC33b104a8A6D4b84CBeb235310D680C8c860C658` |
| SealedBondBurnList (burn tags, Poseidon2 indexed Merkle tree) | `0x6683F6e0aB0F31Dc78Aeb571014Beb7f6aC82926` |
| Poseidon2Hasher (vendored zemse/poseidon2-evm Yul) | `0x829beAeD5F3B91dAAD6F96490021AFB7F2d8eCd7` |
| RelationsLib (CREATE2, salt 0) | `0x68d8cbFe6d532E97c2e8739e6091df2E9bEbe89c` |
| ZKTranscriptLib (CREATE2, salt 0) | `0x985cB0d2dD643C2B252Ea563d8E65Ef339a86886` |

Wired to:

| | |
|---|---|
| Pool Launch Portal (Hub) | `0x000042108465206185A077Edc3F3fd2b49060000` |
| Ghost Dividends vault factory (VAULT slot) | `0x7BC1c9FB466CcbAf60846f8947071Ad3fB07F1e1` |
| Flap Trigger | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Primus Network attestor (no-post X proof and Ethos score) | `0x0DE886e31723e64Aa72e51977B14475fB66a9f72` |
| Flap X Verifier | `0x236C4AF8e0674fB22a139DDE4C2A518CBA819932` (oracle `0xDE3C6ceF1e75e8A7EA6eEd7bf65EE627214F0d87`) |
| X Verifier EIP-712 domain | `XGeneralVerifier` v1 → `0x853d04a8e4ef3122527c2136d44b21ee338be170a699394ecd8d0cd1a3dd22db` |

Creating a launch costs the Portal's salt-lock fee (0.005 tBNB) + the Trigger fee (0.0002 tBNB) + the dev's optional BNB stake, and about 3.2M gas with the bond proof. The live Portal refused raises of 2 tBNB or less in a fork test (50% of supply in the pool) and accepted 2.5 tBNB.

## Making a bond (dev side)

```sh
cd devbond/cli && npm ci
node bond.mjs identity                     # once per X account: makes bond-identity.json, prints your 8 words
# no post (main path): on your own computer, signed in to X
node ../primus/xsession.mjs attest         # see the notes at the top of that file
node bond.mjs prove --creator <wallet> --before 2025-06-01 --x-session x-session.json
# or one code post (fallback): post the 8 words once inside any normal post, then
node bond.mjs attest <postId>              # Flap's X Verifier oracle attests it; delete the post afterwards
node bond.mjs prove --creator <wallet> --before 2025-06-01   # needs nargo 1.0.0-beta.26 and bb 5.3.0
```

Paste `bond-proof.json` into the Sealed Dev Bond creation page, choose the voucher reward and whether to put the X account on the line. `node bond.mjs exit-args` prints the early-exit arguments: `earlyExitSealed` names nobody, `earlyExit` publishes the X account.
