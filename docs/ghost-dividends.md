# Ghost Dividends — private tax dividends for every holder

_Ghost Bond: public money, private claim. The tax goes to a public vault anyone can check, holders claim to a fresh wallet without showing which note is theirs, and the dev puts real BNB behind the launch. This page covers the holder side; the dev side is in [sealed-dev-bond.md](sealed-dev-bond.md)._

## Flap's favourite feature, now private

Holder dividends are what Flap tokens use most: in Q3 about $56M of token tax went to dividends, roughly twice what went to marketing wallets. Ghost Dividends keeps Flap's own dividends and adds a private lane next to them.

**One line:** private Vault claims for every holder: a Flap vault that turns a token's trading tax into BNB dividends that every holder can collect to a brand-new wallet, with a zero-knowledge ring proof. The money is public; only who claims is private.

## Flap bonus items covered

- **Private Vault claims** (named in Flap's bonus list): every dividend claim from the vault is private. A zero-knowledge ring proof shows the claimer owns one of the shielded notes without revealing which, and pays out to any fresh wallet.
- **Hidden developer identity** (Sealed Dev Bond, the launch side of this entry): the dev's X account stays sealed behind a zero-knowledge proof and a broken rule costs them real money and marks the record Broken, without naming the account unless the dev chose that at launch.

## The problem

Tax-dividend tokens leak their holders. Every payout is a public transfer from the vault to the holder's wallet, so anyone can list who earns what, size their position, and follow the money to wherever they spend it. The other private-payout designs we found for Flap mostly cover only people who joined the raise, so holders who buy later on the market get nothing private.

## What Ghost Dividends does

1. **Shield.** Any holder, including market buyers, locks tokens into the vault as fixed-size *notes* (for example 1,000,000 tokens each). Each note carries a fresh *ghost public key*; only the holder knows its secret. One backed-up *ghost key* derives the secrets for all of their notes.
2. **Earn.** The token's tax is split in two at launch, by the dev's choice (30% to 100% to the vault; our launch uses 70%): the rest goes to Flap's own holder dividends, paid in BNB to every holder automatically, and the vault's share arrives as BNB (`receive()`, no external calls). Revenue is pooled per epoch; when the epoch closes (Flap Trigger Service, or anyone once due) the pool is split evenly across every note that was shielded for the whole epoch. Any other BNB sent in — like the Sealed Dev Bond's early-exit penalty — is pooled and paid the same way.
3. **Ghost claim.** To collect a note's share, the holder signs a *linkable ring signature* over a ring of eligible notes (theirs plus up to 15 others), naming any payout wallet. The vault checks the proof on-chain and pays that wallet. The proof shows "one of these notes is mine" without revealing which.
4. **Exit.** A holder can unshield a note at any time; tokens return to the owner and the note stops earning from that epoch.
5. **Or claim automatically.** A holder can sign claims for the next 1 to 12 rounds at once. Each round's base point H_e is fixed in advance, so these signatures are valid before the round even starts. The relayer keeps them and sends each one when its round closes, like an auto-send, and the holder never has to come back. It checks every claim against the vault before keeping it, and dry-runs it before sending.

Unclaimed shares roll into the next epoch, so nothing gets stuck.

### Rounds run on Flap Trigger Service

Each close asks Flap Trigger Service to close the next round after its time, paying the service fee (read with `getFee()` every time) from the vault's own revenue, and holding that fee back before it splits the round. The callback checks its caller and request id, handles late delivery, and does a fixed amount of work: about 200k gas with 3 notes or 60, a tenth of the service's 2,000,000 cap (`test_triggerCloseGasFlatAndUnderCap`). If a callback ever fails, the request is marked FAILED and anyone can call `retryTrigger`; the panel shows Retry round close, and the claim relayer retries on its own. `closeEpoch()` stays open to anyone as the last fallback.

## The zero-knowledge part

The claim proof is an event-linkable ring signature over BN254 (alt_bn128), a Fiat–Shamir sigma-protocol OR-proof — the same family Monero uses:

- *Statement:* I know x such that P_π = x·G for one ring member P_π, and the key image I = x·H_e uses the same x.
- *Zero knowledge:* the verifier learns nothing about π.
- *No double claims:* H_e is a per-epoch base point (hash-to-curve of vault and epoch), so I is the same whenever one note signs in the same epoch. The vault stores spent key images.
- *Unlinkable across epochs:* key images for different epochs can't be matched to each other (DDH), so a holder's claims over time can't be chained together.
- *Bound to the payout:* the signed message includes chain id, vault, epoch, ring, recipient and relayer fee. Nobody can change where the money goes.

**Why not a SNARK?** Flap's UI template (the required frontend) allows only `react`, `viem`, `decimal.js` and `lucide-react`, and blocks WASM, workers and browser storage. A circom/snarkjs prover can't run inside it. This proof is a few hundred lines of plain TypeScript BigInt arithmetic, signs a 16-member ring in about 100 ms in the browser, needs no trusted setup, and verifies with BNB Chain's ecAdd/ecMul precompiles (about 600k gas for a ring of 16, 980k for 32).

## Privacy, honestly

| Public | Private |
|---|---|
| Which wallets shielded how many notes, and when | Which payout wallet belongs to which holder |
| How much each epoch paid per note | Which note any single claim came from |
| That a claim happened, and its payout wallet | Links between one holder's claims in different epochs |

**If the relayer is down, nothing is lost.** Claims never depend on it: every round stays claimable straight from the vault contract, from your own wallet or by anyone you hand a signed claim to, until that round's claim window closes. Automatic claims are only a convenience on top.

Payout wallets never need BNB first: the claim fixes a relayer fee, any relayer (or anyone holding a *claim ticket*) can submit it, and the relayer can only send or refuse, never redirect. Submitting from your own holding wallet still works but would link the two; the UI warns about this.

Automatic claims trade a little privacy for convenience: every round you sign pays the same wallet, so those rounds can be linked to each other (not to your notes). Use separate payout wallets per batch if that matters to you.

The hiding place for each claim is its ring (all eligible notes up to 16, otherwise 15 random decoys plus your own). This is the honest weak spot: with only a few holders shielded, a claim hides among only a few notes, so the panel shows each ring as strong, fair or weak before you sign. Fixed note sizes mean every claim in an epoch pays the same amount, so amounts don't give holders away.

## The split, and who gets what

| Tax share | Paid by | Who earns it | Private? |
|---|---|---|---|
| The rest (30% in our launch) | Flap's own dividend slot (DIVIDEND, in BNB) | Every holder with at least 0.01% of supply, automatically | No, it lands in the holding wallet |
| 30% to 100%, the dev's choice (70% in our launch) | Ghost Dividends (VAULT slot) | Shielded notes, claimed to any wallet | Yes |

The portal leaves the vault out of Flap's dividends, so a token earns in one lane at a time: in a normal wallet it earns the public share, and once shielded it earns its share of the private one. At 100% private there is no Flap dividend slot. Shielding is the holder's choice, and nothing changes for people who just hold.

## Next

- **Payouts in other assets.** Many Flap tokens pay dividends in stock tokens or USDT. Ghost Dividends pays in BNB only for now; paying the private lane in another asset is the next step.

## Flap building blocks used
- **Flap holder dividends:** the launch keeps Flap's own DIVIDEND slot (whatever the dev leaves for it, 30% in our launch; BNB, 0.01% share floor), so every holder is paid the way Flap tokens usually pay.

- **Pool Launch vault (pl-v1):** `GhostDividendsPoolFactory` is created by the Direct Launch Portal through a VAULT fee slot (`vaultData = abi.encode(noteSize, epochLength)`); beacon-upgradeable, Guardian-only upgrades, native BNB quote, no reserve distribution. A bonding-curve version (`newTokenV6WithVault`) shares the same core.
- **Flap Trigger:** each epoch close schedules the next one; the callback checks the sender and request id and re-checks timing, and stays far under the 2M gas cap.
- **Flap UI template:** a Vault UI package (`ui/ghost-dividends`) with the ring signer built in, en and zh.
- **Spec rules:** `receive()` under 100k gas, literal bilingual revert strings, no privileged parameters, no commission.

## How we checked the proof

A home-made proof needs outside checking, so we checked ours against code we didn't write.

- **Against a reference library.** `sdk/crosscheck.ts` rebuilds the verifier from scratch on `@noble/curves` (a widely used, audited elliptic-curve library) and runs 613 checks in CI: the curve constants, 200 random point additions and multiplications, 100 hash-to-curve points landing on the curve, our signatures verifying under the independent verifier for rings of 1 to 32, every tampered field (message, ring member, key image, a response) failing, and the same note giving the same key image in a round.
- **What it found.** Our first version left the key image out of the hash that ties the proof together (a "weak Fiat–Shamir" challenge). When a note was alone in its ring, its holder could have solved for a fresh key image on every try and claimed the same round again and again. The vault contract accepted such a forged proof. We fixed it by hashing the key image into every step (`c = H(m, I, L, R)`), in the contract, the SDK, the relayer and the panel, and redeployed the vault factory. `test_ringOfOneCannotMintSecondKeyImage` now builds that exact forgery and the contract refuses it; the cross-check keeps it from coming back.
- **Browser and chain checked against each other.** Every signature in the Foundry tests comes from the same TypeScript signer the Flap panel uses, so a mismatch between browser and contract fails the build.

This is not a formal audit. It is the same construction as Monero-style linkable ring signatures, checked by an independent implementation.

## Testing

50 Foundry test runs (one shared suite run against both the Pool Launch and bonding-curve factories) cover: epoch split and carry-over, every note claiming once, double claims blocked even with a new ring and recipient, recipient and fee can't be swapped, outsiders can't sign, ring members must be eligible, unshielding stops earnings, unclaimed shares rolling forward, key images changing per epoch, Trigger scheduling and replay protection, extra inflows paid like tax, `receive()` gas, Trigger closes that stay flat and under the gas cap, rounds that keep scheduling after paying out everything, and the ring-of-one forgery being refused. Signatures in the tests come from the same TypeScript signer the UI uses, so the browser code and the on-chain verifier are checked against each other.

## Design defaults

- Note size and epoch length are set by the token creator at launch (epoch 10 minutes to 30 days).
- Claims for an epoch are open during the next epoch; then unclaimed BNB rolls forward.
- Ring size: at least min(4, eligible notes), at most 32.
- Up to 20 notes per shield transaction.
- Trigger fees are paid from the vault's pool; without a Trigger address, anyone can close a due epoch.
