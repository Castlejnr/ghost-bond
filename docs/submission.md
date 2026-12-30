# Ghost Bond: HackQuest submission

Everything here is ready to paste. Brackets mark the three things the real testnet launch fills in.

## Form fields

| Field | What to enter |
|---|---|
| Project name | Ghost Bond |
| One-line intro | Ghost Bond: tax dividends from a public vault that you claim privately, plus a slashable dev bond that proves an X account without revealing it. |
| Prize track | Flap — Privacy-Powered Token Launches |
| Custom track | Flap |
| Codebase URL | https://github.com/Castlejnr/ghost-bond |
| App website URL | [Flap UI preview link, from the Flap dev group] |
| URL of X post introducing the product | [link to the X post, once posted] |
| Video pitch URL | [link to the demo video, once recorded] |
| Tech stack | Solidity (Foundry), Flap Pool Launch pl-v1, Flap Trigger Service, Flap X Verifier, Flap UI template (React, viem), linkable ring signatures over BN254, Noir circuit with UltraHonk proofs, Reclaim Protocol zkTLS, Vercel |
| Description | The write-up below |

## Write-up

### Public money, private claim

Fees go to a public vault. You claim to a fresh wallet. The dev bond gets slashed if they dump. That's it.

Ghost Bond is a Flap Pool Launch plus Vault where the trading tax splits between Flap's native dividend slot and a public Ghost Dividends vault. Holders claim their share to a fresh wallet with a linkable ring signature. The dev posts a zero-knowledge proof of a real X account and locks BNB that is slashed automatically if they exit early. Rounds and bond releases run on Flap Trigger.

Holder dividends are what Flap tokens use most. Today every payout lands in a wallet anyone can look up, so anyone can see who holds, who earns and how much. Ghost Bond keeps the money in the open and makes only the claim private: anyone can watch the tax come in, see the next round's size and close the round, but nobody has to reveal their bags to get paid.

The dev side is the anti-rug half. Before the raise opens, the dev puts real BNB on the line behind an X account they prove with zero knowledge. Dump the bonded tokens early and the bond is slashed to backers and holders.

### Two privacy pieces, one Pool Launch

- **Ghost Dividends (the Vault).** The dev picks the tax split at launch: 30% to 100% goes to a public vault, and the rest goes to Flap's own holder dividends as usual (our launch uses 70/30). The vault is public: the Flap panel shows the tax this round, the next payout per note, all-time totals and a close-round button anyone can press. Holders who shield their tokens collect their share to a fresh wallet with a ring signature, which proves "one of these notes is mine" without saying which. This works for every holder, including people who bought on the market, and a relayer pays the gas, so the new wallet needs no BNB.
- **Sealed Dev Bond (the Launcher): anon but accountable.** Before the raise opens, the dev proves with zero knowledge that a real, aged X account stands behind the launch, and locks BNB and their tokens behind it. Pulling out early costs them money and marks the record Broken, paid to backers and holders. Naming the account is the dev's own choice, never a committee's. The track record belongs to the X account, not a wallet: a good record can't be faked or bought, starting over only goes back to New, and an account put on the line and broken can never bond again. The proof is a Noir circuit (UltraHonk), fully built and tested: CI compiles it with tamper checks, makes a real proof, makes the same proof in the browser, and checks it with the generated Solidity verifier. The account behind it is attested by Flap's X Verifier from one unlabelled 8-word post, or, on the newer no-post path, by a Reclaim zkTLS claim of the dev's signed-in X session.

Flap bonus items covered: **private Vault claims** (Ghost Dividends) and a **hidden developer identity** (the sealed bond).

### Built the way Flap builds

- **Automatic by default.** Flap Trigger Service closes every dividend round and releases every kept bond on its own, with no bot of ours to run. Holders can sign their next 12 rounds once, and each payout arrives by itself.
- **Permissionless by design.** Anyone can trigger the next dividend round. No one has to reveal their bags. Anyone can also submit a claim or retry a failed close, and if our relayer goes down, every round can still be claimed straight from the vault. Nobody can block a payout.
- **Standard rails, no judging.** Trust levels come only from bond history on-chain. Nobody keeps a list, judges devs or holds a key. Upgrades go through Flap's Guardian only.
- **Flap doesn't pick winners, and neither does the bond.** The bond judges nobody. Any dev can still launch on Flap without one. The badge is evidence a dev chooses to offer, and only the contract can slash, by rules fixed before the raise opens.
- **Community keeps people.** Anyone can vouch BNB behind a dev they believe in. Keep the bond and vouchers get their BNB back plus a share of the dev's tokens. Break it and their BNB goes to holders.

### Build on it

Both pieces are Flap building blocks that any other Flap launch or Flap App can plug in, the way an app store lets anyone build on the same parts:

- **Any Flap token** can pick the Ghost Dividends vault factory (`0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45`) as its tax vault with two settings, note size and round length, and gets the Flap panel as it is.
- **Any Pool Launch** can use the Sealed Dev Bond launcher factory (`0x98ee617b93044BB65b24d9b793b9086E986E0779`) through Flap's Portal, once Flap switches it on. `contracts/script/LaunchGhostBond.s.sol` shows the whole call.
- **Any Flap App or wallet** can add private claims with `sdk/ghostRing.ts`: plain TypeScript on viem that makes note keys and signs and checks claims. The claim relayer takes a signed claim for any Ghost Dividends vault, and the vault's public reads (`vaultStatus`, `getEpoch`, `totalReceived`, `totalClaimed`) let any app show the public money side.
- **Any app** can read a dev's bond record and tier from the launcher (`reputation`, `bondTier`), so the same evidence follows a dev from launch to launch.

### Flap building blocks used

Pool Launch Launcher and Vault (pl-v1), Flap's DIVIDEND fee slot, Flap Trigger Service, Flap X Verifier and the Flap UI template, plus Reclaim Protocol zkTLS for the no-post X proof.

### Live on BNB testnet

| | Address |
|---|---|
| Launcher factory (Sealed Dev Bond) | `0x98ee617b93044BB65b24d9b793b9086E986E0779` |
| Vault factory (Ghost Dividends) | `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45` |
| Launched token and its vault | [filled in by the real launch] |

### How we checked it

- The Sealed Dev Bond's Noir circuit is fully built and tested: every CI run compiles it with tamper checks, makes a real UltraHonk proof, makes the same proof in the browser, and checks it with the generated Solidity verifier.
- The claim proof was cross-checked against an independent verifier built on @noble/curves, with 613 checks in CI. The check found a real flaw: a holder alone in a round could have claimed it again and again. We fixed it, redeployed, and a test now builds that exact forgery and sees the contract refuse it.
- 86 Foundry tests passing in CI, plus fork tests against Flap's live testnet Portal, including the dev's chosen tax split (70/30, 40/60 and all private) and the dev's penalty reaching the vault.

### Evidence

Real BNB testnet transactions from the test wallet `0xAd61041024cd2Cc9eaDBFc4f06B571B7d3A2af6d`:

| What | Transaction |
|---|---|
| Vault factory deployed (first version) | [`0x9da09f71…a7fa19`](https://testnet.bscscan.com/tx/0x9da09f715b7ca6ae67997cc0b77e2cbac47731d2bfcf156c9e43a773a9a7fa19) |
| Demo vault `0x0f9a86C4Da1f22216F466B39ee0728Fa0a33CD36` created | [`0x3d44232b…3fa5c1`](https://testnet.bscscan.com/tx/0x3d44232b2f4e5ddd586cfcb7ce82dca312623bc487ff5462220d8969e93fa5c1) |
| Four holders shield their tokens | [`0xb6a5bc2b…186ba0`](https://testnet.bscscan.com/tx/0xb6a5bc2bca022bbfd81884b689142e08c2231eab45031571235f6a26ca186ba0), [`0x022ad367…e4e2e7`](https://testnet.bscscan.com/tx/0x022ad3677f9d6f0c49e49792c4f33531d3973de8ab1ea7257b0fb9f5a3e4e2e7), [`0x4f00c56f…9edfcb`](https://testnet.bscscan.com/tx/0x4f00c56fedaa8ea954aedc8d32aaf9c58c026c01cb445513a453e2d6f49edfcb), [`0xf7d74438…812460`](https://testnet.bscscan.com/tx/0xf7d74438ece958ded356a354855fe4185817b64a8dccb314a28d146f00812460) |
| 0.04 tBNB sent into the vault, standing in for trading tax | [`0xe09fa2b5…a00c1c`](https://testnet.bscscan.com/tx/0xe09fa2b5ab6430b3c5a87356b9f1b310970c8c2b4c61f54f342ae8331ea00c1c) |
| Rounds closed (anyone can call it) | [`0xa0d78252…127201`](https://testnet.bscscan.com/tx/0xa0d78252a73ffc3d1df251c236a3c711183d8a48ac15310389eb83d494127201), [`0xff1c0cc8…af9ad7`](https://testnet.bscscan.com/tx/0xff1c0cc8591435de82329a80d683d920b237ad7d02efaf2e78f348598daf9ad7) |
| Private claim, ring of 8 notes, paid straight from the vault | [`0x4e839374…45d76a`](https://testnet.bscscan.com/tx/0x4e839374d83097ea777a1b80da5d9e0372235f657a2d6beb89ee13b06645d76a) |
| Private claim to fresh wallet `0x7328e6d417A29947bf4f0aCDD0b9E8307c86a5f6`, sent by the relayer, which paid the gas | [`0x700f0493…5c07f3`](https://testnet.bscscan.com/tx/0x700f04939bc6f8e45a11ac5264eae1c2d70866744901e53fa5f11e90385c07f3) |
| Second demo vault with Flap Trigger `0x1E427b89EA8461f95EC88D57a139B995Dd791Ac7`: created, then a round closed | [`0x95b72fcd…6befd6`](https://testnet.bscscan.com/tx/0x95b72fcd24cf88ae8cd7ca624cbe4d23f414461c297180eaed65b1caf06befd6), [`0x3eb025cd…6ac8b3`](https://testnet.bscscan.com/tx/0x3eb025cdbce33dcd5abb62c3240ce1a96db1f73a682c034d78e9cf2e956ac8b3) |
| Current vault factory `0x8EbB…9b45` deployed (Dec 25) | [`0x29284a71…79eb9b`](https://testnet.bscscan.com/tx/0x29284a71870ee0c7dd3bed8ad5d4cfdb5e21b933af7a7c88fc2bb921e479eb9b) |
| Current launcher factory `0x98ee…0779` deployed, with the dev's choice of tax split (Dec 30) | [`0x1d8e497a…c57e2`](https://testnet.bscscan.com/tx/0x1d8e497a588be7f7b66ab2e794012538561f30899b93df896d66ca04368c57e2) |

The Dec 24 claims ran on the first vault factory, which we retired on Dec 25 after the reference check found the forged-claim flaw below. The current factory has not paid a live claim yet; its full path is covered by the tests and the rehearsal.

CI on the current code, all green:

- [Contracts and ring signer cross-check](https://github.com/Castlejnr/ghost-bond/actions/runs/52718058410): 86 Foundry tests pass, and "613 checks passed against @noble/curves bn254".
- [Sealed Dev Bond circuit](https://github.com/Castlejnr/ghost-bond/actions/runs/52718058409): Noir compile with tamper checks, a real UltraHonk proof, the browser prover, and the generated Solidity verifier accepting the real proof (3 real-proof tests), plus 43 bond tests and the fork tests below.

Dec 29 rehearsal: the whole real launch ran in one go on a fork of live BNB testnet (`test_dryRun_realLaunchInOneGo`): Pool Launch through our launcher, tax into the vault, a paid round and a private claim to a fresh wallet. It was a fork, so it has no transaction hashes, and two steps were stand-ins: Flap switching on our launcher and the dev's bond proof.

### Where it stands

The contracts are live on BNB testnet and the private claim has paid a fresh wallet there. The one real Pool Launch with both pieces waits on Flap switching on our launcher factory and about 0.56 more test BNB. Until then, the evidence above is what we can show.

### Trust assumptions

- **Flap's X Verifier (post path).** It's Flap's own oracle. The circuit checks the oracle's signature on its attestation of the post, not X itself, so a false signature from the oracle would pass. That's the one trust point on this path, the same one every app on Flap's X Verifier relies on.
- **The public post (post path).** It's 8 ordinary words with no label, posted once on the dev's own account, then deleted. Later launches reuse that one attestation, so no post ever lines up in time with a launch, and nothing in it names the launch. Someone reading that account while the post is up could see the words. The no-post path avoids even that, and only it can prove the follower and post floors.
- **Reclaim's attestor (no-post path).** It sees the matched values (account ID, handle, counts) while it checks them, never the session cookies. The chain sees only the floors.
- **Aged accounts can be bought.** The account-age floor stops fresh throwaways, but an old account can still be bought. So the X proof is supporting evidence, and the slashable bond (staked BNB, locked tokens, every vouch) is the real cost of a rug.

### Known limits, stated plainly

- The bond covers the dev's bonded share. It can't see a second wallet.
- Privacy grows with the crowd. With only a few shielded notes, a claim hides among only a few, so the panel labels every ring strong, fair or weak.
- The relayer is a convenience. Claims never depend on it.

### Next

Paying the private lane in stock tokens or USDT, which many Flap tokens already use for dividends.
