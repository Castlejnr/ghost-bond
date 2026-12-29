# Ghost Bond: Flap handoff (factory pair demo)

One entry for the Flap track: a **Sealed Dev Bond** Launcher with a **Ghost Dividends** Vault in its VAULT slot, on Pool Launch (pl-v1).

## What's in this ZIP

| Path | What |
|---|---|
| `ghost-dividends.zip` | Verified Vault UI source package (`yarn vault:package` + `vault:verify-package`, passed `vault:check` and `vault:e2e` on PC, iPad and H5) |
| `sealed-dev-bond-launcher.zip` | Launcher UI ZIP (`yarn launcher:package`, `launcher-config-preview/v1`, surfaces `launcher-config` + `launcher-ui`) |
| `sources/ghost-dividends/` | Vault UI source directory |
| `sources/sealed-bond-launcher/` | Launcher UI source directory |
| `SHA256SUMS` | Hashes of the two ZIPs |

## BNB Testnet (chain 97)

| | Address |
|---|---|
| Launcher Factory (Sealed Dev Bond, lf-v1) | `0xbcA6AA777D0F1D124E8Dd74765480f6e0A0B7501` |
| Vault Factory (Ghost Dividends, pl-v1) | `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45` |
| Vault acceptance token | `0xf8ac72e7adefbce6ff22d9a9238512933e247777` |
| Pool Launch Portal | `0x000042108465206185A077Edc3F3fd2b49060000` |
| Flap Trigger (used by both factories) | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Flap X Verifier (used by the Launcher) | `0x236C4AF8e0674fB22a139DDE4C2A518CBA819932` |

## External endpoint to review

The Vault UI calls one relayer so a private claim can pay out to a wallet with no BNB:

- `GET https://ghostbond.vercel.app/api/info`: relayer address, fee and balance
- `POST https://ghostbond.vercel.app/api/relay`: forwards a ring-signed claim after an on-chain dry run

The payout wallet and fee are inside the signed claim, so the relayer can only send it or refuse it. Holders can also claim from their own wallet with no relayer.

## Test details

- The Vault's demo run on testnet (earlier factory, no Trigger) is recorded in the repository README.
- A full Pool Launch through these two factories runs end to end on a fork of the live BNB Testnet Portal (`test_dryRun_realLaunchInOneGo`): the Launcher is created with the bond proof, the raise fills, the token launches with Ghost Dividends in the VAULT slot and Flap's dividends beside it, tax reaches the vault, a round pays and a private claim pays a fresh wallet. The only steps stood in for are switching the Launcher factory on, which is yours, and the dev's real bond proof.
- The Launcher factory needs switching on (`setLauncherFactoryMultiplier`) before the real launch. The raise is 2.52 tBNB, just above the Portal's 2.5 tBNB floor for a 50% pool share.
