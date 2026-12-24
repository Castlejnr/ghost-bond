# Sealed Dev Bond: BNB Testnet (chain 97)

Deployed Dec 24, 2026 by `script/DeploySealedBond.s.sol` through the `BNB testnet` workflow, against the Trigger-wired Ghost Dividends vault factory, with the sealed track record and vouches. (Retired: `0xbC58dd656a8e05293268599c2915B1B886E7e5f7`, first vault factory; `0xe817882fcefEEB73E7570A591dE78ca0Ebca9ec7`, before the track record.)

| Contract | Address |
|---|---|
| SealedBondLauncherFactory (lf-v1) | `0x4B0B856Bd7EAd20945d9C22Fd5a0F7776b271E45` |
| UpgradeableBeacon | `0xe095b72054a25a632e03397e208F571a08ec7Be5` |
| SealedBondLauncher implementation (beacon) | `0x6Ea3D5f1673B8072b63Ed388268fbbE932775bE3` |
| BondHonkVerifier (UltraHonk, circuits/sealed_bond) | `0x32317d7ea0527066FB269Acbb298C852FDf9AA9b` |
| RelationsLib (CREATE2, salt 0) | `0x2149e7d253C3C49e5D109AFc5DFff28137581114` |
| ZKTranscriptLib (CREATE2, salt 0) | `0xBe7dDc09c13dBF2f781fE248ADBDE4458b5B9cdF` |

Wired to:

| | |
|---|---|
| Pool Launch Portal (Hub) | `0x000042108465206185A077Edc3F3fd2b49060000` |
| Ghost Dividends vault factory (VAULT slot) | `0xe560f17C56b3058c79CF0F1CEFd8918e22330e8d` |
| Flap Trigger | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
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
