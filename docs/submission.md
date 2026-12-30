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
| Tech stack | Solidity (Foundry), Flap Pool Launch pl-v1, Flap Trigger Service, Flap X Verifier, Flap UI template (React, viem), linkable ring signatures over BN254, Noir + UltraHonk, Reclaim Protocol zkTLS, Vercel |
| Description | The write-up below |

## Write-up

### Public money, private claim

Fees go to a public vault. You claim to a fresh wallet. The dev bond gets slashed if they dump. That's it.

Holder dividends are what Flap tokens use most. Today every payout lands in a wallet anyone can look up, so anyone can see who holds, who earns and how much. Ghost Bond keeps the money in the open and makes only the claim private: anyone can watch the tax come in, see the next round's size and close the round, but nobody has to reveal their bags to get paid.

The dev side is the anti-rug half. Before the raise opens, the dev puts real BNB on the line behind an X account they prove with zero knowledge. Dump the bonded tokens early and the bond is slashed to backers and holders.

### Two privacy pieces, one Pool Launch

- **Ghost Dividends (the Vault).** 30% of the trading tax goes to Flap's own holder dividends as usual. The other 70% goes to a public vault: the Flap panel shows the tax this round, the next payout per note, all-time totals and a close-round button anyone can press. Holders who shield their tokens collect their share to a fresh wallet with a ring signature, which proves "one of these notes is mine" without saying which. This works for every holder, including people who bought on the market, and a relayer pays the gas, so the new wallet needs no BNB.
- **Sealed Dev Bond (the Launcher).** Before the raise opens, the dev proves with zero knowledge that a real, aged X account stands behind the launch, and locks BNB and their tokens behind it. Pulling out early costs them money and marks the record Broken, paid to backers and holders. Naming the account is the dev's own choice, never a committee's.

Flap bonus items covered: **private Vault claims** (Ghost Dividends) and a **hidden developer identity** (the sealed bond).

### Built the way Flap builds

- **Automatic by default.** Flap Trigger Service closes every dividend round and releases every kept bond on its own, with no bot of ours to run. Holders can sign their next 12 rounds once, and each payout arrives by itself.
- **Permissionless by design.** Anyone can trigger the next dividend round. No one has to reveal their bags. Anyone can also submit a claim or retry a failed close, and if our relayer goes down, every round can still be claimed straight from the vault. Nobody can block a payout.
- **Standard rails, no judging.** Trust levels come only from bond history on-chain. Nobody keeps a list, judges devs or holds a key. Upgrades go through Flap's Guardian only.
- **Community keeps people.** Anyone can vouch BNB behind a dev they believe in. Keep the bond and vouchers get their BNB back plus a share of the dev's tokens. Break it and their BNB goes to holders.

### Flap building blocks used

Pool Launch Launcher and Vault (pl-v1), Flap's DIVIDEND fee slot, Flap Trigger Service, Flap X Verifier and the Flap UI template, plus Reclaim Protocol zkTLS for the no-post X proof.

### Live on BNB testnet

| | Address |
|---|---|
| Launcher factory (Sealed Dev Bond) | `0xbcA6AA777D0F1D124E8Dd74765480f6e0A0B7501` |
| Vault factory (Ghost Dividends) | `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45` |
| Launched token and its vault | [filled in by the real launch] |

### How we checked it

- The claim proof was cross-checked against an independent verifier built on @noble/curves, with 613 checks in CI. The check found a real flaw: a holder alone in a round could have claimed it again and again. We fixed it, redeployed, and a test now builds that exact forgery and sees the contract refuse it.
- 83 Foundry tests passing in CI, plus fork tests against Flap's live testnet Portal, including the 30/70 tax split and the dev's penalty reaching the vault.
- The bond circuit proves in CI and its generated verifier checks the proof on-chain.

### Known limits, stated plainly

- The bond covers the dev's bonded share. It can't see a second wallet.
- Privacy grows with the crowd. With only a few shielded notes, a claim hides among only a few, so the panel labels every ring strong, fair or weak.
- Reclaim's attestor sees the matched account values while it checks them, never the cookies. The chain sees only the floors.
- The relayer is a convenience. Claims never depend on it.

### Next

Paying the private lane in stock tokens or USDT, which many Flap tokens already use for dividends.
