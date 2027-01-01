# Sealed Dev Bond

The launch side of Ghost Bond: a Flap **Pool Launch Launcher** where the dev stakes a real X account on their own launch, without showing which account it is.

**Ghost Bond: public money, private claim.** Every fee and every bond sits in public contracts anyone can check. Holders claim to a fresh wallet without showing which note is theirs, and the dev puts real BNB behind the launch, tied to an X account they prove without naming it.

## In plain words

**Devs bond, callers stake, holders hold, and all of them earn. Keep your word and you're rewarded. Break it and the people who trusted you are compensated.**

- **Backers** buy into the raise knowing a real, aged X account stands behind the dev.
- **Holders** get the dev's BNB stake and every vouch if the bond breaks, paid like tax through the Ghost Dividends vault, which they claim privately to any wallet.
- **Vouchers** are the dev's community: anyone can lock BNB behind a dev they believe in. Keep the bond and vouchers get their BNB back plus a share of the dev's tokens. If the dev sells bonded tokens before the unlock date, part of every such sale goes to the vouchers, and their own BNB goes to holders.
- **Callers** (callers, KOLs and influencers, one party doing one job) stake BNB on a price target. The bond buys the token and locks it. Hit the target and they get the tokens back plus a reward from a caller pot the dev sets aside. Leave early and part of the sale goes to the wallets that bought after the call and held.
- **The dev** is anon but accountable: the account stays sealed, and the record stays with it. Breaking the bond always costs money and marks their sealed record Broken for good. Naming the account on-chain is the dev's choice: devs who put the account itself on the line can reach the top trust level, and a named account can never bond again.
- **The contract sets every rule.** Trust levels and the burned list come only from bond history on-chain. Nobody keeps a list, judges devs or holds a key.

Flap parts used: Pool Launch Launcher and Vault (pl-v1), the X Verifier, the Trigger service and the Flap UI template, plus Reclaim Protocol zkTLS for the no-post X proof and the Ethos score.

## Trust assumptions

- **Flap's X Verifier (post path).** It's Flap's own oracle. The circuit checks the oracle's signature on its attestation of the post, not X itself, so a false signature from the oracle would pass. That's the one trust point on this path, the same one every app on Flap's X Verifier relies on.
- **The public post (post path).** It's 8 ordinary words with no label, posted once on the dev's own account, then deleted. Later launches reuse that one attestation, so no post ever lines up in time with a launch, and nothing in it names the launch. Someone reading that account while the post is up could see the words. The no-post path avoids even that, and only it can prove the follower and post floors.
- **Reclaim's attestor (no-post path).** It sees the matched values (account ID, handle, counts) while it checks them, never the session cookies. The chain sees only the floors.
- **The buyer list (calls).** Our relayer builds the list from public pool trades and posts its root. It can't take anything, but it could post a wrong list; anyone can rebuild the list from the chain and check the root, and an unposted list pays the vault after 3 days.
- **Aged accounts can be bought.** The account-age floor stops fresh throwaways, but an old account can still be bought. So the X proof is supporting evidence, and the slashable bond (staked BNB, locked tokens, every vouch) is the real cost of a rug.

## The problem

Most launchpad devs are strangers to their buyers, and a dev who dumps their allocation loses nothing but the tokens they sold. Doxxing the dev up front fixes that but drives honest builders away.

## What it does

1. **Bond (private).** The dev proves they control an X account, one of two ways, and nothing on X ties it to a launch:
   - **No post (main path).** Reclaim Protocol's zkTLS attestor signs what X's own API (`account/verify_credentials`) returned to the dev's signed-in session: the account ID, handle, follower and post counts. The session cookies travel as Reclaim secret headers, so they are never in the signed claim. No Reclaim account is needed. Nothing is ever posted.
   - **One code post (fallback).** The dev posts 8 ordinary words (BIP-39 words picked by their identity secret, 88 bits, so nobody can grind another secret onto the same words) inside any normal post, with no label to search for. Flap's **X Verifier** oracle attests it once, the dev deletes the post, and every later launch reuses that attestation, so no post ever lines up in time with a launch.

   The dev then makes a zero-knowledge proof that says: *this X account is proved by one of those two attestations, it was created before a chosen date, and this commitment hides that account and binds it to my wallet.* The handle, the account ID and any post never reach the chain.
2. **No proof, no launch.** The Launcher checks the proof when it is created through `Portal.newLauncher`. Buyers see "Bond sealed · X account created before \<date\>" and how the account was proved on the launch page.
3. **Raise and launch.** Backers fund the pool. The contribution that fills the target launches the token through Flap's Pool Launch (`launchTaxTokenV2`), with the **Ghost Dividends vault** in the VAULT slot. The dev picks the tax split at creation: 30% to 100% goes to the vault and the rest to Flap's own holder dividends (at 100% there is no dividend slot). Half the supply seeds the pool; the rest comes back to the Launcher: the backers' share and the dev's bonded share.
4. **Kept.** After the unlock date, **Flap Trigger Service** calls the Launcher back and releases the dev's tokens and BNB stake (the release takes about 76k gas, far under the service's 2,000,000 callback cap). The service runs at or after the time asked for, never before, so the page says "unlocks after". If a callback ever fails, anyone can retry it on the service or call `settle()` directly. The X account is never revealed.
5. **Broken.** Before the unlock date, the dev's tokens can only leave through an early sale. Every early sale, however small, gives the penalty share of its BNB to vouchers (to holders if nobody vouched), and the dev keeps the rest. The first one also pays the dev's BNB stake and every vouch to holders through the Ghost Dividends vault and marks the sealed track record Broken. After the unlock date there is no penalty: tokens still held go back to the dev. What the dev chose at creation decides the rest:
   - **Sealed break (default):** `earlyExitSealed()` takes no account data at all, so nothing on-chain points to the account, not even a hash someone could check a guess against.
   - **Account on the line (`revealOnBreak`, opt-in):** the only exit is `earlyExit`, which must carry the X handle, the account ID and that launch's secret, writes the account on-chain and burns it for future bonds. A dev who opts in risks their public name as well as their money, which is why only they can reach Trusted.

   Neither exit needs a post or a fresh attestation: the commitment already binds the account.

There is no key holder, committee or decryption network: breaking the rule and paying for it are the same transaction.

## Every side has something on the line

**The dev's tax share.** The dev fills in Flap's usual tax form at creation: buy and sell tax (each up to 10%), how long the tax runs, and the split between Ghost Dividends (at least 30%), the dev's own share, burn and the pool, with the rest going to Flap's holder dividends. The dev's share is paid only while the bond holds, in one of two ways shown on the launch page:
- **Held until unlock:** paid all at once when the bond is kept, and it counts 1.5 times on the dev's record. On a break all of it goes to holders.
- **Paid as it comes in:** the dev can take it any time while the bond holds. On a break only the unpaid part goes to holders.

**Calls.** Any wallet can call the token while it trades, from 0.01 BNB, with a target from 2x to 10x and no deadline.
- The call's BNB buys the token on its pool and the tokens stay locked in the bond.
- **Hit:** once the pool's price, averaged over about 30 minutes, reaches the target, the caller gets the tokens back plus a reward at once. The reward comes from the caller pot (0 to 20% of the dev's bonded tokens, set aside at launch). Each open call weighs BNB staked × time locked × (target − 1), and a hit takes its weight's share of what is left in the pot.
- **Leave early:** the locked tokens are sold. If nobody bought after the call, the caller keeps it all. Otherwise the caller keeps 90% of the stake when the sale brings back at least the stake, and 90% down to 50% of the sale when it brings back less. The rest goes to the wallets that bought after the call and sold or sent none of it before the exit, by BNB bought × time held.
- **The dev breaks first:** an open call counts as broken and settles the same way as leaving early. No new calls open after a break. Calls stay open past the unlock date while the pot lasts.
- Every caller has a public record of hits, early exits and broken calls.

**The buyer list.** The buyers are found only from the pool's public trades, so anyone can rebuild the list. Our relayer posts its Merkle root on the calls contract, and each buyer claims their part with a proof, on the calls page. If no list is posted within 3 days, the buyers' part goes to the vault instead.

**One page of outcomes**

| Who | Keeps their word | Breaks it |
|---|---|---|
| Dev | Tokens and BNB stake back after unlock, tax share paid, record Kept | Each early sale pays a penalty to vouchers; stake and vouches go to holders; held tax share goes to holders; record Broken |
| Voucher | BNB back plus a share of the dev's tokens | Their BNB goes to holders; they get the penalty share of every early sale |
| Caller | Target hits: tokens back plus a reward from the pot | Leaves early: part of the sale goes to buyers who came after the call and held |
| Holder | Tax dividends, private claims through Ghost Dividends | Also gets the dev's stake, the vouches and the held tax share |
| Buyer after a call | Holds the token | Gets a share of an early-leaving caller's sale |

**Fair to the people who hold.** Tokens held by the bond, the desk and the calls contract give up their Flap dividends, so that slice goes to real holders.

## Reputation that stays sealed

A bond from a fresh account with nothing to lose means little, so the bond also carries reputation, all without naming the account:

- **Proven account age, chosen by the dev.** The proof can show the account is older than 30 days, 1 year or 3 years. The page shows the tier.
- **A sealed track record.** The proof fixes a track-record ID, `keccak256(idSecret ++ xId) >> 8`. The dev keeps `idSecret` and reuses it on every launch from the same X account, so every bond adds to one record in the factory: launches, bonds kept, bonds broken, and **BNB-days kept** (stake times lock days, so tiny or short bonds can't farm a record). Only the factory's own Launchers can write to it, and only a proof for that X account can post under that ID. Tiers: **New**, **Proven** (at least 1 BNB-day kept), **Trusted** (3 kept bonds and 30 BNB-days, never broken, at least one of them with the account on the line), **Broke a bond**. Tiers are worked out only from what the factory's own Launchers wrote; the factory has no owner and no setters, and only Flap's Guardian can upgrade it.
- **Ethos score, proved privately.** The dev can add a floor on their Ethos score. Reclaim's attestor signs what Ethos's public API returned for `service:x.com:username:<handle>`. Inside the same proof the circuit rebuilds the signed Reclaim claim, checks the attestor's signature, checks that `<handle>` is the bonded handle, and checks that the score is at least the floor. Only the floor, the attestor's address and the claim time reach the chain; the Launcher accepts only the factory's Reclaim attestor and claims under 30 days old. Ethos's score already rolls up vouches backed by staked ETH, reviews and slashes, so this brings that history in without naming the account.
- **Slashable vouches, rewarded when kept.** Anyone but the dev can lock BNB behind a launch while the raise is open (vouching closes when it fills, so every voucher carries the whole lock). If the bond is kept, vouchers take their BNB back plus the **voucher reward**: a share of the dev's bonded tokens (0 to 30%, set by the dev at creation), split by amount vouched. If the raise misses, they take it back. If the dev breaks the bond, every vouch goes to holders with the dev's stake and the reward is gone. So vouching is paid for being right and costs for being wrong, and a dev who offers a reward signals they expect to keep the bond. The page shows the reward, each voucher's share and the total BNB lost if the bond breaks.

- **Account checks, proved privately.** With the no-post proof the dev can also prove floors on follower and post counts, read from X's own reply to the signed-in session (`followers_count`, `statuses_count`, hashed and checked inside the circuit). The page shows only the floors, such as "at least 1000 followers", never the counts or the handle. Followers can be bought, so they are one check among several and never decide a tier on their own.
- **Bond tier, Tier 1 to 3.** One badge earned only when every rule on its list passes (in the spirit of Pinksale's SAFU badge), worked out by the Launcher from its own settings, proofs and the sealed record. **Tier 3:** a BNB stake and a lock of 30+ days. **Tier 2:** also an account at least a year old, a record never broken, a stake of 0.5+ BNB, and either 100+ followers and posts or an Ethos floor of 1200+. **Tier 1:** also the account on the line, a Proven or Trusted record, a stake of 1+ BNB and a lock of 90+ days. The page also shows when the account was last checked and what the dev controls (no bonded tokens before the unlock date, no minting, no liquidity).
- **What can't be proven.** No tool can prove that an account wasn't bought or isn't a second account. The bond makes that pointless instead: the track record is tied to the dev's own identity secret, so a bought account starts at New, and the BNB at stake is lost either way.

This borrows from Ethos (vouches backed by stake, reputation that builds over time) and closes the gap where a voucher loses nothing when the person they vouched for runs a scam.

- **Named accounts can't start over.** A break that names the account puts its **burn tag** (the first 15 bytes of `keccak256(xId ++ 0xb0)`) on a public **burned list** (`SealedBondBurnList`, an indexed Merkle tree, Poseidon2, depth 10). Only the factory, and so only a named break, can add to it. Every bond proof also shows, without naming its account, that its tag is not on that list. A sealed break burns nothing on purpose: any mark that is the same for every launch of an account could be worked out from a guessed account ID, so it would let anyone check a suspected account. A dev who broke a sealed bond can come back only at New, with no history. So a dev who broke a bond can't come back with the same X account and a new identity secret to show a clean record. The list keeps its last 64 roots valid, so a burn between proving and launching doesn't void a proof.

A dev can still start a fresh track-record ID with a new secret if they never broke a bond, but then the record shows New: good history has to be earned and can't be copied.

**Limit:** the bond covers the dev's bonded share. It can't see tokens the dev buys and sells from other wallets.

## Privacy

A sealed break leaves nothing about the account on-chain, so even someone who already suspects a given account can't check it. The trade-off is that a dev who broke a sealed bond can start again at New; only devs who put their account on the line, and so can reach Trusted, are blocked for good.

- **Nothing on X to scrape:** with the no-post path there is no post at all. With the code post, the 8 words carry no label, are posted once per account for every launch, and can be deleted after the attestation, so searching X or matching post times to launches finds nothing. Each launch also uses a fresh secret, so two launches from one account can't be linked through their commitments; only the track-record ID, which the dev chose to carry, links them.
- **Hidden developer identity:** an UltraHonk zero-knowledge proof (Noir) verifies either the X Verifier's secp256k1 ECDSA signature over its EIP-712 `XGeneralProof` for the 8-word code, or a Reclaim zkTLS claim of X's `verify_credentials` (the circuit rebuilds the claim's canonical request and context from the private ID, handle and counts, keccak-hashes it, and checks the attestor's EIP-191 secp256k1 signature), keccak-hashes the handle inside the circuit, checks an account-age bound, derives the track-record ID and, optionally, verifies a Reclaim claim of the account's Ethos score the same way. Public: a commitment, the creator wallet, the oracle address, the domain, the age bound, the track-record ID, and the Ethos floor, attestor and time.
- **Private Vault claims:** the tax and any early-exit penalty are paid to holders by Ghost Dividends, claimed with a ring signature to a fresh wallet.

## The bond helper page (a dev tool, not the entry)

Making a bond takes one page. The dev opens the bond helper on a computer, opens Reclaim's check (a QR code for the phone, or a link) and signs in to X there, with nothing to install. The page then makes the bond proof in the dev's own browser, about two minutes on two CPU cores in CI, and hands `bond-proof.json` to the Sealed Bond launch form on Flap. The secrets never leave that browser. What our server sees, stated plainly: it opens the Reclaim session, and Reclaim's signed result (which holds the handle, X ID and counts) passes through it once, in memory, on its way to the dev's page. It stores and logs none of it, and Reclaim deletes its copy once the page has it. The proof itself is checked by the bond circuit, not by our server. The page lives outside the Flap mini-app only because Flap's template doesn't allow WebAssembly, which the prover needs. The entry itself is the Flap mini-app and its contracts; the helper page is a tool devs use before launching.

## Flap building blocks

| Block | Use |
|---|---|
| Pool Launch Launcher (lf-v1) | `SealedBondLauncherFactory` / `SealedBondLauncher`: locks its salt, raises, launches once, receives the reserve through `initializeDistribution` |
| Pool Launch (`launchTaxTokenV2`) | the dev's tax form: buy and sell tax, tax duration, and the split over the VAULT (Ghost Dividends plus the dev's share), DIVIDEND, DEFLATION and LP slots |
| Pool Launch Vault (pl-v1) | Ghost Dividends in the VAULT slot, receives tax and the forfeited stake |
| Flap dividends | bond, desk and calls contracts renounce their dividends, so the slice goes to real holders |
| X Verifier | the oracle attestation of the 8-word code post (fallback path) |
| Trigger | schedules the bond's unlock settlement at launch |
| Reclaim Protocol zkTLS | signs the dev's signed-in X account (no-post path) and Ethos score, both checked inside the bond proof |
| Flap UI template | Launcher UI (`launcher-config-preview/v1`): creation with the bond, track record and tier, BNB at risk, raise, vouch, claim, refund, settle |

## Pieces

| Path | What |
|---|---|
| `contracts/src/devbond/` | Launcher, factory (Guardian-only beacon upgrades), interfaces |
| `devbond/circuits/sealed_bond/` | Noir circuit |
| `devbond/verifier/` | generated UltraHonk verifier (17.6 KB runtime), linked libraries via the CREATE2 deployer |
| `devbond/cli/` | dev tool: identity and 8-word code, X Verifier attestation, proof (either path), early-exit arguments |
| `devbond/reclaim/` | Reclaim zkTLS: the signed-in X session (`xsession.mjs`), the Ethos score (`ethos.mjs`) and a no-secrets probe of the claim format (`probe.mjs`) |
| `devbond/helper/` (served at `/bond/` on the relayer) | The bond helper page, a tool for devs: open Reclaim's check (QR or link), sign in to X, and the bond proof is made in the dev's own browser (noir_js + bb.js) |
| `ui/sealed-bond-launcher/` | Flap Launcher UI |
| `devbond/DEPLOYMENTS.md` | BNB Testnet addresses |

## Tests

- 31 unit tests: bond checked at creation, a sealed break that carries no account data and burns nothing but costs the same, a dev who opted in to reveal can't use the sealed exit, Trusted only once a bond with the account on the line is kept, a no-post bond (with fresh-attestation and source checks), voucher rewards paid on a kept bond and lost on a broken one, vouching closed once the raise fills, a proof copied to another wallet is refused, account-age bound, raise and refunds, pro-rata claims, kept bond via Trigger, early exit reveal, slash and stake to the vault, a vault that refuses the stake, Guardian-only upgrades, vouches returned when kept or when the raise misses and lost to holders when broken, a track record built across three launches up to Trusted, zero-stake bonds that don't count, only Launchers can write the record, a proof can't post under another track-record ID, an Ethos floor is shown and can't be raised past the proof, and stale attestations or a factory with no Reclaim attestor are refused.
- Real proofs against the generated verifier for both paths: they verify, fail for another creator, and create a Launcher (about 3.4M gas).
- Fork tests against the live Pool Launch Portal on BNB Testnet: broken bond, kept bond, the full entry with the Ghost vault receiving tax and the forfeited stake, the dev's tax split at 40/60 and all private, and the smallest raise the Portal accepts.
- Burned list: Poseidon2 on-chain (vendored from zemse/poseidon2-evm) and in the circuit give the same empty root; a broken bond puts the account on the list; sorted inserts, duplicates and access are checked.
- 40 circuit tamper checks: a wrong commitment, handle, creator, oracle, domain, type hash, tweet, account ID, a no-post attestation from another attestor, for another account or with a changed time, age bound, track-record ID or identity secret, an Ethos floor above the score, another attestor, a changed attestation time or score, a score claim with Ethos off, or a wrong burned-list root or low leaf makes the proof impossible. A bond without Ethos still proves.
- **Reclaim, stated plainly:** Primus Network's only BNB Testnet attestor refused every connection from Dec 24 on, so the bond moved to Reclaim Protocol's public attestor, which needs no account or fee. A real Ethos claim from it passes the bond circuit and proves in CI. The no-post X claim uses the same format and is tested with stand-in claims until a dev runs it with their own signed-in session. Reclaim's attestor learns the matched values (account, handle, counts) while it checks them, though never the cookies; the chain learns only the floors.
