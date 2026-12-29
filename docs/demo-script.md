# Ghost Bond: demo video script (about 2 minutes 15 seconds)

Record on BNB testnet inside the Flap preview, once the real Pool Launch is live. Screen only, with a voice-over. The lines lead with what Flap's team cares about most: payouts that happen by themselves, that anyone can trigger, on standard rails, with the community at the centre.

## Shots

| # | Time | On screen | Voice-over |
|---|---|---|---|
| 1 | 0:00–0:12 | A normal tax-dividend token on BscScan: payouts going from the vault to named wallets. | "Holder dividends are Flap's favourite feature. But every payout lands in a wallet anyone can look up." |
| 2 | 0:12–0:25 | Title card: "Ghost Bond. Flap's favourite feature, now private." | "Ghost Bond keeps Flap's dividends and adds a private lane. And the dev backs the launch with real money, without revealing who they are." |
| 3 | 0:25–0:45 | The Sealed Bond launch page: **Sealed**, the Tier badge, "X account created before …", the bond checks list, a voucher's BNB in the vouch list. | "The dev proves a real, aged X account stands behind this launch, without saying which one. Anyone can vouch BNB behind them. Keep the bond and vouchers share in the dev's tokens. Break it and their BNB goes to holders." |
| 4 | 0:45–0:55 | The raise fills; BscScan shows the Pool Launch, with Ghost Dividends in the vault slot and Flap's dividend slot beside it. | "The raise fills and Flap's Pool Launch creates the token. 30% of the tax goes to Flap's normal dividends, 70% to the private vault." |
| 5 | 0:55–1:10 | Vault panel: make a ghost key, save it, shield 2 notes. A few trades; the vault balance rises. | "Holders shield their tokens as notes. Trading tax flows in." |
| 6 | 1:10–1:25 | The round ends; BscScan shows the close sent by Flap Trigger Service, not by us. The panel shows the share per note. | "Automatic by default: Flap's Trigger Service closes every round by itself. No bot to run." |
| 7 | 1:25–1:45 | Paste a brand-new wallet, press Ghost claim. BscScan: a ring of notes, the fresh wallet paid, the relayer paying the gas. A second claim for the same note is refused. | "The payout goes to a wallet that has never been used. The proof says one of these notes is mine, not which. Claiming twice is refused." |
| 8 | 1:45–1:55 | "Claim automatically": sign the next rounds once; a later payout lands by itself. | "Or sign your next rounds once, and each payout arrives on its own." |
| 9 | 1:55–2:05 | The fallback card: "If the relayer is down, claim straight from the vault." | "Permissionless by design: anyone can submit a claim or close a round, and nothing depends on our server." |
| 10 | 2:05–2:15 | Repo page and the preview link. | "Ghost Bond: holders get paid without being tracked, and the dev backs their honesty with real money. Built on Flap." |

## Before recording

- Use the joint token's own vault, from vault factory `0x8EbB71F1c26c46B1C37e5BD035A8149F8cba9b45`. Older demo vaults use a retired factory with the weaker claim check.
- Shot 6 must be a real Flap Trigger Service transaction (testnet service `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2`). If its callback ever fails, the panel shows Retry round close, which anyone can press.
- Shot 8 needs claims signed a round ahead, so sign them in the panel right after shielding.
- A broken bond is shown in the tests, not on camera, because the demo bond uses the real account and keeps it.

## If asked in Q&A

The bond can't see a second wallet. Privacy is weak with only a few shielded notes, and the panel says so. Reclaim's attestor sees the matched account values while it checks them, never the cookies. Claims still work from the vault if the relayer is down.
