# Sealed Dev Bond

The launch side of Ghost Bond: a Flap **Pool Launch Launcher** where the dev stakes a real X account on their own launch, without showing which account it is.

## The problem

Anonymous devs are the norm on launchpads, and a dev who dumps their allocation loses nothing but the tokens they sold. Doxxing the dev up front fixes that but drives honest builders away.

## What it does

1. **Bond (private).** The dev proves they control an X account, one of two ways, and nothing on X ties it to a launch:
   - **No post (main path).** A Primus zkTLS attestor attests what X's own API (`account/verify_credentials`) returned to the dev's signed-in session: the account ID and handle, both hashed. The session stays on the dev's computer, and the attestor only relays encrypted traffic. Nothing is ever posted.
   - **One code post (fallback).** The dev posts 8 ordinary words (BIP-39 words picked by their identity secret, 88 bits, so nobody can grind another secret onto the same words) inside any normal post, with no label to search for. Flap's **X Verifier** oracle attests it once, the dev deletes the post, and every later launch reuses that attestation, so no post ever lines up in time with a launch.

   The dev then makes a zero-knowledge proof that says: *this X account is proved by one of those two attestations, it was created before a chosen date, and this commitment hides that account and binds it to my wallet.* The handle, the account ID and any post never reach the chain.
2. **No proof, no launch.** The Launcher checks the proof when it is created through `Portal.newLauncher`. Buyers see "Bond sealed · X account created before \<date\>" and how the account was proved on the launch page.
3. **Raise and launch.** Backers fund the pool. The contribution that fills the target launches the token through Flap's Pool Launch (`launchTaxTokenV2`), with the **Ghost Dividends vault** in the VAULT slot. Half the supply seeds the pool; the rest comes back to the Launcher: the backers' share and the dev's bonded share.
4. **Kept.** After the unlock date, Flap's **Trigger** (or anyone) releases the dev's tokens and BNB stake. The X account is never revealed.
5. **Broken.** Before the unlock date, the dev's tokens can only leave through `earlyExit`, which must carry the X handle, the account ID and that launch's secret. The contract checks them against the commitment (which already binds the handle), so no post or attestation is needed, writes the X account on-chain, hands part of the dev's tokens to backers, and pays the dev's BNB stake to holders through the Ghost Dividends vault.

There is no key holder, committee or decryption network: breaking the rule and revealing the account are the same transaction.

## Reputation that stays sealed

A bond from a fresh account with nothing to lose means little, so the bond also carries reputation, all without naming the account:

- **Proven account age, chosen by the dev.** The proof can show the account is older than 30 days, 1 year or 3 years. The page shows the tier.
- **A sealed track record.** The proof fixes a track-record ID, `keccak256(idSecret ++ xId) >> 8`. The dev keeps `idSecret` and reuses it on every launch from the same X account, so every bond adds to one record in the factory: launches, bonds kept, bonds broken, and **BNB-days kept** (stake times lock days, so tiny or short bonds can't farm a record). Only the factory's own Launchers can write to it, and only a proof for that X account can post under that ID. Tiers: **New**, **Proven** (at least 1 BNB-day kept), **Trusted** (3 kept bonds and 30 BNB-days, never broken), **Broke a bond** (that bond already revealed the account).
- **Ethos score, proved privately.** The dev can add a floor on their Ethos score. A Primus zkTLS attestor (Primus Network runs on BNB Testnet) attests what Ethos's public API returned for `service:x.com:username:<handle>`, with the score hashed. Inside the same proof the circuit rebuilds the signed Primus message, checks the attestor's signature, checks that `<handle>` is the very handle Flap's X Verifier attested, and checks that the score is at least the floor. Only the floor, the attestor's address and the attestation time reach the chain; the Launcher accepts only the factory's Primus attestor and attestations under 30 days old. Ethos's score already rolls up vouches backed by staked ETH, reviews and slashes, so this brings that history in without naming the account.
- **Slashable vouches, rewarded when kept.** Anyone but the dev can lock BNB behind a launch while the raise is open (vouching closes when it fills, so every voucher carries the whole lock). If the bond is kept, vouchers take their BNB back plus the **voucher reward**: a share of the dev's bonded tokens (0 to 30%, set by the dev at creation), split by amount vouched. If the raise misses, they take it back. If the dev breaks the bond, every vouch goes to holders with the dev's stake and the reward is gone. So vouching is paid for being right and costs for being wrong, and a dev who offers a reward signals they expect to keep the bond. The page shows the reward, each voucher's share and the total BNB lost if the bond breaks.

This borrows from Ethos (vouches backed by stake, reputation that builds over time) and closes the gap where a voucher loses nothing when the person they vouched for runs a scam.

- **Burned accounts can't start over.** Breaking a bond reveals the account and puts it on a public **burned list** (`SealedBondBurnList`, an indexed Merkle tree, Poseidon2, depth 10). Every bond proof also shows, without naming its account, that the account is not on that list. So a dev who broke a bond can't come back with the same X account and a new identity secret to show a clean record. The list keeps its last 64 roots valid, so a burn between proving and launching doesn't void a proof.

A dev can still start a fresh track-record ID with a new secret if they never broke a bond, but then the record shows New: good history has to be earned and can't be copied.

**Limit:** the bond covers the dev's bonded share. It can't see tokens the dev buys and sells from other wallets.

## Privacy

- **Nothing on X to scrape:** with the no-post path there is no post at all. With the code post, the 8 words carry no label, are posted once per account for every launch, and can be deleted after the attestation, so searching X or matching post times to launches finds nothing. Each launch also uses a fresh secret, so two launches from one account can't be linked through their commitments; only the track-record ID, which the dev chose to carry, links them.
- **Hidden developer identity:** an UltraHonk zero-knowledge proof (Noir) verifies either the X Verifier's secp256k1 ECDSA signature over its EIP-712 `XGeneralProof` for the 8-word code, or a Primus zkTLS attestation of X's `verify_credentials` (keccak of the packed attestation, the attestor's ECDSA signature, SHA-256 of the ID digits and handle), keccak-hashes the handle inside the circuit, checks an account-age bound, derives the track-record ID and, optionally, verifies a Primus zkTLS attestation of the account's Ethos score (keccak of the packed attestation, the attestor's ECDSA signature, SHA-256 of the score digits). Public: a commitment, the creator wallet, the oracle address, the domain, the age bound, the track-record ID, and the Ethos floor, attestor and time.
- **Private Vault claims:** the tax and any early-exit penalty are paid to holders by Ghost Dividends, claimed with a ring signature to a fresh wallet.

## Flap building blocks

| Block | Use |
|---|---|
| Pool Launch Launcher (lf-v1) | `SealedBondLauncherFactory` / `SealedBondLauncher`: locks its salt, raises, launches once, receives the reserve through `initializeDistribution` |
| Pool Launch Vault (pl-v1) | Ghost Dividends in the VAULT slot, receives tax and the forfeited stake |
| X Verifier | the oracle attestation of the 8-word code post (fallback path) |
| Trigger | schedules the bond's unlock settlement at launch |
| Primus zkTLS (BNB Testnet) | attests the dev's signed-in X account (no-post path) and Ethos score, both checked inside the bond proof |
| Flap UI template | Launcher UI (`launcher-config-preview/v1`): creation with the bond, track record and tier, BNB at risk, raise, vouch, claim, refund, settle |

## Pieces

| Path | What |
|---|---|
| `contracts/src/devbond/` | Launcher, factory (Guardian-only beacon upgrades), interfaces |
| `devbond/circuits/sealed_bond/` | Noir circuit |
| `devbond/verifier/` | generated UltraHonk verifier (17.6 KB runtime), linked libraries via the CREATE2 deployer |
| `devbond/cli/` | dev tool: identity and 8-word code, X Verifier attestation, proof (either path), early-exit arguments |
| `devbond/primus/` | Primus Network zkTLS on BNB Testnet: the signed-in X session (`xsession.mjs`) and the Ethos score (`ethos.mjs`) |
| `ui/sealed-bond-launcher/` | Flap Launcher UI |
| `devbond/DEPLOYMENTS.md` | BNB Testnet addresses |

## Tests

- 29 unit tests: bond checked at creation, a no-post bond (with fresh-attestation and source checks), voucher rewards paid on a kept bond and lost on a broken one, vouching closed once the raise fills, a proof copied to another wallet is refused, account-age bound, raise and refunds, pro-rata claims, kept bond via Trigger, early exit reveal, slash and stake to the vault, a vault that refuses the stake, Guardian-only upgrades, vouches returned when kept or when the raise misses and lost to holders when broken, a track record built across three launches up to Trusted, zero-stake bonds that don't count, only Launchers can write the record, a proof can't post under another track-record ID, an Ethos floor is shown and can't be raised past the proof, and stale attestations or a factory with no Primus attestor are refused.
- Real proofs against the generated verifier for both paths: they verify, fail for another creator, and create a Launcher (about 3.4M gas).
- Fork tests against the live Pool Launch Portal on BNB Testnet: broken bond, kept bond, the full entry with the Ghost vault receiving tax and the forfeited stake, and the smallest raise the Portal accepts.
- Burned list: Poseidon2 on-chain (vendored from zemse/poseidon2-evm) and in the circuit give the same empty root; a broken bond puts the account on the list; sorted inserts, duplicates and access are checked.
- 28 circuit tamper checks: a wrong commitment, handle, creator, oracle, domain, type hash, tweet, account ID, a no-post attestation from another attestor, for another account or with a changed time, age bound, track-record ID or identity secret, an Ethos floor above the score, another attestor, a changed attestation time or score, a score claim with Ethos off, or a wrong burned-list root or low leaf makes the proof impossible. A bond without Ethos still proves.
- Primus (Ethos score and the no-post X session): the circuit is tested with a stand-in attestor key in Primus's exact attestation format. Primus Network's BNB Testnet contracts answer (fee 0.0001 tBNB per attestation), but its one testnet attestor refused every connection on Dec 24, so live Primus attestations are still to come. The code-post path works live today.
