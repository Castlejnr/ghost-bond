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
| Launcher Factory (Sealed Dev Bond, lf-v1) | `0x02a196f0943a79620e61219D57334697F3182434` |
| Vault Factory (Ghost Dividends, pl-v1) | `0x7BC1c9FB466CcbAf60846f8947071Ad3fB07F1e1` |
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
- A full Pool Launch through the Launcher needs a raise above 2 tBNB on the live Portal, which is more than our testnet wallet holds.
