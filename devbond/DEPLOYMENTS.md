# Sealed Dev Bond: BNB Testnet (chain 97)

Deployed Dec 30, 2026 by `script/DeploySealedBond.s.sol` through the `BNB testnet` workflow, against the Trigger-wired Ghost Dividends vault factory, with the sealed track record, vouches with voucher rewards, the private Ethos score floor, the burned list by burn tag, the no-post X proof with private follower and post floors, the dev's choice on reveal, the Tier 1 to 3 bond badge, Reclaim Protocol in place of Primus, and the dev's choice of tax split (30% to 100% to the private vault). (Retired: `0xbC58dd656a8e05293268599c2915B1B886E7e5f7`, first vault factory; `0xe817882fcefEEB73E7570A591dE78ca0Ebca9ec7`, before the track record; `0x4B0B856Bd7EAd20945d9C22Fd5a0F7776b271E45`, before Ethos and the burned list; `0xC8196E45025e4654127f27675B82598C6a79b413`, before voucher rewards and the no-post proof; `0x02a196f0943a79620e61219D57334697F3182434` and `0xA5E4Cb64261114AfE85aEd0dbecbA8E1D96B03e5`, before sealed breaks left no trace and the new vault factory; `0x16dB5C1DbaDDdC10e28813E709b01b22AE00177F`, before account floors and bond tiers; `0xCFF12955652507cdac23271759b336BaF474dd40`, before the vault's ring-signature fix; `0xD6e04736824597F7a77d03A18A63608ED62fEa93`, on Primus; `0xbcA6AA777D0F1D124E8Dd74765480f6e0A0B7501`, fixed 30/70 tax split.)

| Contract | Address |
|---|---|
| SealedBondLauncherFactory (lf-v1) | `0x98ee617b93044BB65b24d9b793b9086E986E0779` |
| UpgradeableBeacon | read `beacon()` on the factory |
| SealedBondLauncher implementation (beacon) | read `implementation()` on the beacon |
| BondHonkVerifier (UltraHonk, circuits/sealed_bond) | `0x246709C2e111C08aF3D7793c2aB8fa23e37E2e7E` |
| SealedBondBurnList (burn tags, Poseidon2 indexed Merkle tree) | `0x387cc7Ce0C42FB971B56d378375Fc175da9d4381` |
| Poseidon2Hasher (vendored zemse/poseidon2-evm Yul) | `0x9c377e5272553e7ACf629aBF01a0D5c2d42315c7` |
| RelationsLib (CREATE2, salt 0) | `0x1bf0b7aA5025b245d73B6931507da2E088743264` |
| ZKTranscriptLib (CREATE2, salt 0) | `0xFDF3958F8355cB468eBd32D43Fd9C94dEEB5fdb6` |

Wired to:

| | |
|---|---|
| Pool Launch Portal (Hub) | `0x000042108465206185A077Edc3F3fd2b49060000` |
| Ghost Dividends vault factory (VAULT slot) | `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45` |
| Flap Trigger | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Reclaim Protocol attestor (no-post X proof and Ethos score; Primus `0x0DE8…9f72` before) | `0x244897572368Eadf65bfBc5aec98D8e5443a9072` |
| Flap X Verifier | `0x236C4AF8e0674fB22a139DDE4C2A518CBA819932` (oracle `0xDE3C6ceF1e75e8A7EA6eEd7bf65EE627214F0d87`) |
| X Verifier EIP-712 domain | `XGeneralVerifier` v1 → `0x853d04a8e4ef3122527c2136d44b21ee338be170a699394ecd8d0cd1a3dd22db` |

Creating a launch costs the Portal's salt-lock fee (0.005 tBNB) + the Trigger fee (0.0002 tBNB) + the dev's optional BNB stake, and about 3.2M gas with the bond proof. The live Portal refused raises of 2 tBNB or less in a fork test (50% of supply in the pool) and accepted 2.5 tBNB.

## Making a bond (dev side)

```sh
cd devbond/cli && npm ci && (cd ../reclaim && npm install)
node bond.mjs identity                     # once per X account: makes bond-identity.json, prints your 8 words
# no post (main path): on your own computer, signed in to X; no Reclaim account needed
(cd ../reclaim && node xsession.mjs && node ethos.mjs <handle>)   # see the notes at the top of each file
mv ../reclaim/x-session.json ../reclaim/ethos-claim.json .
node bond.mjs prove --creator <wallet> --before 2025-06-01 --x-session x-session.json --min-followers 100 --min-posts 100 --ethos ethos-claim.json --min-score 1200
# or one code post (fallback): post the 8 words once inside any normal post, then
node bond.mjs attest <postId>              # Flap's X Verifier oracle attests it; delete the post afterwards
node bond.mjs prove --creator <wallet> --before 2025-06-01   # needs nargo 1.0.0-beta.26 and bb 5.3.0
```

Paste `bond-proof.json` into the Sealed Dev Bond creation page, choose the voucher reward and whether to put the X account on the line. `node bond.mjs exit-args` prints the early-exit arguments: `earlyExitSealed` names nobody, `earlyExit` publishes the X account.
