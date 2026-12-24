# Sealed Dev Bond

The launch side of Ghost Bond: a Flap **Pool Launch Launcher** where the dev stakes a real X account on their own launch, without showing which account it is.

## The problem

Anonymous devs are the norm on launchpads, and a dev who dumps their allocation loses nothing but the tokens they sold. Doxxing the dev up front fixes that but drives honest builders away.

## What it does

1. **Bond (private).** Before the raise opens, the dev tweets a code like `flapbond:7d3a…` from their X account. Flap's **X Verifier** oracle attests the tweet. The dev then makes a zero-knowledge proof that says: *Flap's X Verifier signed an attestation for this code, the account was created before a chosen date, and this commitment hides that account and binds it to my wallet.* The handle, the account ID and the tweet never reach the chain.
2. **No proof, no launch.** The Launcher checks the proof when it is created through `Portal.newLauncher`. Buyers see "Bond sealed · X account created before \<date\>" on the launch page. The tweet carries only the code, so nobody can tie it to the token.
3. **Raise and launch.** Backers fund the pool. The contribution that fills the target launches the token through Flap's Pool Launch (`launchTaxTokenV2`), with the **Ghost Dividends vault** in the VAULT slot. Half the supply seeds the pool; the rest comes back to the Launcher: the backers' share and the dev's bonded share.
4. **Kept.** After the unlock date, Flap's **Trigger** (or anyone) releases the dev's tokens and BNB stake. The X account is never revealed.
5. **Broken.** Before the unlock date, the dev's tokens can only leave through `earlyExit`, which must carry the raw X Verifier attestation and the bond secret. The contract checks the oracle signature and the commitment, writes the X account on-chain, hands part of the dev's tokens to backers, and pays the dev's BNB stake to holders through the Ghost Dividends vault.

There is no key holder, committee or decryption network: breaking the rule and revealing the account are the same transaction.

**Limit:** the bond covers the dev's bonded share. It can't see tokens the dev buys and sells from other wallets.

## Privacy

- **Hidden developer identity:** an UltraHonk zero-knowledge proof (Noir) verifies the X Verifier's secp256k1 ECDSA signature over its EIP-712 `XGeneralProof`, keccak-hashes the handle and code inside the circuit, and checks an account-age bound, with only a commitment, the creator wallet, the oracle address, the domain and the age bound public.
- **Private Vault claims:** the tax and any early-exit penalty are paid to holders by Ghost Dividends, claimed with a ring signature to a fresh wallet.

## Flap building blocks

| Block | Use |
|---|---|
| Pool Launch Launcher (lf-v1) | `SealedBondLauncherFactory` / `SealedBondLauncher`: locks its salt, raises, launches once, receives the reserve through `initializeDistribution` |
| Pool Launch Vault (pl-v1) | Ghost Dividends in the VAULT slot, receives tax and the forfeited stake |
| X Verifier | the oracle attestation the bond proof and the reveal both check |
| Trigger | schedules the bond's unlock settlement at launch |
| Flap UI template | Launcher UI (`launcher-config-preview/v1`): creation with the bond, raise, claim, refund, settle |

## Pieces

| Path | What |
|---|---|
| `contracts/src/devbond/` | Launcher, factory (Guardian-only beacon upgrades), interfaces |
| `devbond/circuits/sealed_bond/` | Noir circuit (185k gates) |
| `devbond/verifier/` | generated UltraHonk verifier (17.6 KB runtime), linked libraries via the CREATE2 deployer |
| `devbond/cli/` | dev tool: bond secret and tweet line, X Verifier attestation, proof, early-exit arguments |
| `ui/sealed-bond-launcher/` | Flap Launcher UI |
| `devbond/DEPLOYMENTS.md` | BNB Testnet addresses |

## Tests

- 16 unit tests: bond checked at creation, a proof copied to another wallet is refused, account-age bound, raise and refunds, pro-rata claims, kept bond via Trigger, early exit reveal, slash and stake to the vault, a vault that refuses the stake, Guardian-only upgrades.
- A real proof against the generated verifier: verifies, and fails for another creator; creating a Launcher with it costs about 3.2M gas.
- Fork tests against the live Pool Launch Portal on BNB Testnet: broken bond, kept bond, the full entry with the Ghost vault receiving tax and the forfeited stake, and the smallest raise the Portal accepts.
- Circuit tamper checks: a wrong commitment, creator, oracle, domain, type hash, tweet, account ID or age bound makes the proof impossible.
