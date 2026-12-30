# Ghost Bond: demo video script (about 2 minutes 15 seconds)

Record on BNB testnet inside the Flap preview, once the real Pool Launch is live. Screen only, with a voice-over. It opens on the anti-rug angle (the dev's BNB at stake, payouts nobody can block), then shows what Flap's team cares about most: payouts that happen by themselves, that anyone can trigger, on standard rails, with the community at the centre. The idea in one line: public money, private claim.

## Shots

| # | Time | On screen | Voice-over |
|---|---|---|---|
| 1 | 0:00–0:12 | The Sealed Bond launch page: the BNB stake, the Tier badge and "What breaks this bond" beside it. | "Most launches ask you to trust the dev. On this one the dev has real BNB at stake. Dump the bonded tokens early and the bond is slashed to holders." |
| 2 | 0:12–0:25 | Title card: "Ghost Bond. Public money, private claim." | "And nobody can block the payouts. The fees go to a public vault anyone can check, anyone can close a round, and nobody has to reveal their bags to get paid." |
| 3 | 0:25–0:45 | Back on the launch page: **Sealed**, "X account created before …", the bond checks list, a voucher's BNB in the vouch list. | "A zero-knowledge circuit proves a real, aged X account stands behind this launch, without saying which one. Anyone can vouch BNB behind them. Keep the bond and vouchers share in the dev's tokens. Break it and their BNB goes to holders." |
| 4 | 0:45–0:55 | The raise fills; BscScan shows the Pool Launch, with Ghost Dividends in the vault slot and Flap's dividend slot beside it. | "The raise fills and Flap's Pool Launch creates the token. The dev picked the split at launch: 70% of the tax to the Ghost Dividends vault, 30% to Flap's normal dividends." |
| 5 | 0:55–1:10 | Vault panel, Public vault box: a few trades and "Tax this round" and "Next payout per note" rise. Then make a ghost key, save it, shield 2 notes. | "Public money: everyone sees the tax coming in and what each note gets next. Holders shield their tokens as notes to earn it." |
| 6 | 1:10–1:25 | The round ends; BscScan shows the close sent by Flap Trigger Service, not by us. Point at the panel's Close round button. | "Automatic by default: Flap's Trigger Service closes every round by itself, with no bot to run. And if it's ever late, anyone can press Close round." |
| 7 | 1:25–1:45 | Paste a fresh wallet, press Ghost claim. BscScan: a ring of notes, the fresh wallet paid, the relayer paying the gas. A second claim for the same note is refused. | "Private claim: the payout goes to a fresh wallet. The proof says one of these notes is mine, not which. Claiming twice is refused." |
| 8 | 1:45–1:55 | "Claim automatically": sign the next rounds once; a later payout lands by itself. | "Or sign your next rounds once, and each payout arrives on its own." |
| 9 | 1:55–2:05 | The fallback card: "If the relayer is down, claim straight from the vault." | "Permissionless by design: anyone can submit a claim or close a round, and nothing depends on our server." |
| 10 | 2:05–2:15 | Repo page and the preview link. | "Ghost Bond: public money, private claim. The dev has BNB at stake, and nobody can block a payout. Built on Flap." |

## Before recording

- Use the joint token's own vault, from vault factory `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45`. Older demo vaults use a retired factory with the weaker claim check.
- Shot 6 must be a real Flap Trigger Service transaction (testnet service `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2`). If its callback ever fails, the panel shows Retry round close, which anyone can press.
- Shot 8 needs claims signed a round ahead, so sign them in the panel right after shielding.
- A broken bond is shown in the tests, not on camera, because the demo bond uses the real account and keeps it.

## If asked in Q&A

Point to the Evidence section of the write-up: the Dec 24 private claim to a fresh wallet on BNB testnet, the CI runs for the 613-check cross-check and the bond circuit, and the Dec 29 fork rehearsal of the full launch.

The bond can't see a second wallet. Privacy is weak with only a few shielded notes, and the panel says so. Reclaim's attestor sees the matched account values while it checks them, never the cookies. Claims still work from the vault if the relayer is down.
