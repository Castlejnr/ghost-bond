# Ghost Bond

**Ghost Bond: public money, private claim.** The trading tax goes to a public vault anyone can check. Holders claim their share to a fresh wallet without showing which note is theirs. The dev puts real BNB behind the launch, tied to an X account they prove without revealing it.

It is our Flap track entry for the BNB Chain Privacy Hackathon: one Flap **Pool Launch** token with two privacy pieces.

- **Ghost Dividends** (vault): Flap's favourite feature, now private. The dev picks the tax split at launch: 30% to 100% goes to a private lane and the rest to Flap's own holder dividends as usual (our launch uses 70/30). In the private lane, holders who shield their tokens are paid BNB dividends, and each holder collects their share to any wallet with a ring signature, so the payout doesn't show which note, or which holding wallet, it came from. Works for every holder, including people who bought on the market.
- **Sealed Dev Bond** (launcher), anon but accountable: the dev bonds a real, Flap-verified X account with a zero-knowledge proof before the raise opens. Selling bonded tokens before the unlock date pays a penalty on every sale to vouchers and holders, marks the sealed record Broken and leaves no trace of the account; the dev can instead choose to have it name the account on-chain and burn it for future bonds, which the top trust level needs. Each sealed account builds a track record of bonds kept and broken that a fresh wallet can't shed (starting over only goes back to New), and anyone can vouch BNB behind a dev: returned with a share of the dev's tokens if the bond is kept, lost to holders if it breaks. The account can be proved with no post at all (a Reclaim zkTLS claim of the signed-in X session) or with one unlabelled 8-word post that can be deleted. Callers, KOLs and influencers can stake BNB on a price target: the bond buys and locks the tokens, a hit pays them back with a reward from a caller pot the dev sets aside, and leaving early shares part of the sale with the wallets that bought after the call and held. The dev fills in Flap's usual tax form and can take a share of the tax, paid only while the bond holds. See [docs/sealed-dev-bond.md](docs/sealed-dev-bond.md).

**Devs bond, callers stake, holders hold, and all of them earn. Keep your word and you're rewarded. Break it and the people who trusted you are compensated.**

## Flap doesn't pick winners

The bond judges nobody. Any dev can still launch on Flap without one. The badge is evidence a dev chooses to offer, built only from bond history on-chain, and only the contract can slash, by rules fixed before the raise opens.

## Build on it

Both pieces are Flap building blocks that any other Flap launch or Flap App can plug in, the way an app store lets anyone build on the same parts:

- **Any Flap token** can pick the Ghost Dividends vault factory (`0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45`) as its tax vault with two settings, note size and round length, and gets the Flap panel as it is.
- **Any Pool Launch** can use the Sealed Dev Bond launcher factory (`0x98ee617b93044BB65b24d9b793b9086E986E0779`) through Flap's Portal, once Flap switches it on. `contracts/script/LaunchGhostBond.s.sol` shows the whole call.
- **Any Flap App or wallet** can add private claims with `sdk/ghostRing.ts`: plain TypeScript on viem that makes note keys and signs and checks claims. The claim relayer takes a signed claim for any Ghost Dividends vault, and the vault's public reads (`vaultStatus`, `getEpoch`, `totalReceived`, `totalClaimed`) let any app show the public money side.
- **Any app** can read a dev's bond record and tier from the launcher (`reputation`, `bondTier`), so the same evidence follows a dev from launch to launch.

## Trust assumptions

- **Flap's X Verifier (post path).** It's Flap's own oracle. The circuit checks the oracle's signature on its attestation of the post, not X itself, so a false signature from the oracle would pass. That's the one trust point on this path, the same one every app on Flap's X Verifier relies on.
- **The public post (post path).** It's 8 ordinary words with no label, posted once on the dev's own account, then deleted. Later launches reuse that one attestation, so no post ever lines up in time with a launch, and nothing in it names the launch. Someone reading that account while the post is up could see the words. The no-post path avoids even that, and only it can prove the follower and post floors.
- **Reclaim's attestor (no-post path).** It sees the matched values (account ID, handle, counts) while it checks them, never the session cookies. The chain sees only the floors.
- **The buyer list for calls.** Our relayer builds it from the pool's public trades and posts its root. Anyone can rebuild it from the chain to check, and a list not posted within 3 days pays the vault.
- **Aged accounts can be bought.** The account-age floor stops fresh throwaways, but an old account can still be bought. So the X proof is supporting evidence, and the slashable bond (staked BNB, locked tokens, every vouch) is the real cost of a rug.

## Known limits, stated plainly

- **The no-post X claim is tested with stand-in claims.** A real Ethos claim from Reclaim passes the bond circuit; the X claim uses the same format and gets its first real run when a dev checks their own signed-in account.
- **The bond can't see other wallets.** It covers the dev's bonded share. A dev who buys and sells from a second wallet is not caught by it.
- **Privacy grows with the crowd.** A claim hides among the eligible notes of its round. With only a handful of notes the hiding place is small, so the panel labels each claim's ring strong, fair or weak.
- **The relayer is a convenience, not a dependency.** If it is down, every round can still be claimed straight from the vault until its claim window closes, from any wallet or by anyone holding a signed claim. Only automatic claims wait for it, and a missed round rolls its BNB into the next one.

## Layout

| Path | What |
|---|---|
| `contracts/` | One Foundry project. `src/flap/` is Flap's Pool Launch spec (unchanged); `src/bonding-curve/flap/` is Flap's bonding-curve spec (unchanged). |
| `contracts/src/GhostRing.sol` | Ring-signature verifier over BN254 using the ecAdd/ecMul precompiles |
| `contracts/src/GhostDividendsCore.sol` | All vault logic: notes, epochs, Trigger integration, ghost claims |
| `contracts/src/GhostDividendsPoolLaunch.sol` | pl-v1 vault + factory (the one this entry ships with) |
| `contracts/src/bonding-curve/` | The same vault for bonding-curve tokens (`newTokenV6WithVault`) |
| `contracts/src/devbond/` | Sealed Dev Bond launcher + factory |
| `devbond/` | Sealed Dev Bond circuit (Noir), generated verifier, dev CLI, testnet addresses |
| `ui/sealed-bond-launcher/` | Launcher UI package for Flap's UI template |
| `sdk/` | TypeScript ring signer (plain BigInt + viem), used by the tests through `ffi` |
| `ui/ghost-dividends/` | Vault UI package for Flap's UI template |
| `relayer/` | Two Vercel functions that pay claim gas for a flat fee |

## Run the tests

```bash
cd sdk && npm ci && cd ../contracts
git submodule update --init --recursive
forge test -vv
```

## Deploy (BNB testnet)

Actions → **Deploy to BNB testnet** → Run workflow. Needs the `OPERATOR_KEY` repo secret (a testnet-only key with tBNB).

## Deployed on BNB testnet (chain 97)

| Contract | Address |
|---|---|
| GhostDividendsPoolFactory (pl-v1), Flap Trigger wired | `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45` |
| Vault beacon | `0xe44Cd914F775B5ee67d3acAc76F66060202c599d` |
| Vault implementation | `0x30734Fca8d2C1461ece685fCc966E70A4641Bb36` |
| Flap Trigger service | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Claim relayer | `https://ghostbond.vercel.app` (wallet `0xAd61041024cd2Cc9eaDBFc4f06B571B7d3A2af6d`) |

The vault factory hands every new vault Flap's Trigger. Each close holds back the Trigger fee before splitting the round, so every round schedules the next close by itself. `closeEpoch()` stays open to anyone as a fallback, and the claim relayer calls it for overdue rounds that hold automatic claims.

Retired: `0x7BC1c9FB466CcbAf60846f8947071Ad3fB07F1e1` (claim signature without the key image in its challenge; fixed here, see docs/ghost-dividends.md). `0xe560f17C56b3058c79CF0F1CEFd8918e22330e8d` (Trigger wired, but a round that paid out its whole pool left no fee for the next close; seen on testnet Dec 24, fixed in this factory).

Earlier deployment, used for the demo run below (no Trigger): factory `0xF56aA4fe4EabC09136D9539253F6171D48538Aac`, demo vault `0x0f9a86C4Da1f22216F466B39ee0728Fa0a33CD36` on a stand-in ERC20 `0x16286923B7761ac249A654f4E16dcCc391D820F1`.

### Testnet demo run (Dec 24, 2026)

4 demo holders shielded 2 notes each (8 notes). 0.04 tBNB was paid in as tax. Epoch 1 closed with no earners, so the 0.04 carried over. Epoch 2 then split it across the 8 notes, 0.005 tBNB each. A ghost claim with a ring of all 8 notes paid one share to a fresh wallet, minus a 0.0001 tBNB relayer fee. The holder's wallet never touched the claim transaction. Vault state after the claim: `claims=1`, `totalClaimed=0.005 tBNB`, balance 0.035 tBNB left for the other 7 notes.

A second ghost claim went through the HTTP relayer (`https://ghostbond.vercel.app/api/relay`), the same path the Flap panel uses. Transaction `0x700f04939bc6f8e45a11ac5264eae1c2d70866744901e53fa5f11e90385c07f3`: ring of 8 notes, 0.0049 tBNB to a fresh wallet that had never been used. The relayer paid the gas and kept the 0.0001 tBNB fee.
