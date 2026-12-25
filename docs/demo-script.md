# Ghost Bond: demo video script (about 2 minutes)

Record on BNB testnet inside the Flap preview, after the joint Pool Launch token is live. Screen only, with a voice-over. Keep wallets on testnet.

| # | Time | On screen | Voice-over |
|---|---|---|---|
| 1 | 0:00–0:15 | A normal tax-dividend token on BscScan: payouts going vault → named wallets. | "On most tax tokens, every dividend lands in a wallet anyone can look up. Who holds, who earns and how much is all public." |
| 2 | 0:15–0:35 | Sealed Dev Bond Launcher page: the bond shows **Sealed**, account at least 30 days old, X handle hidden. | "Ghost Bond launches with a Sealed Dev Bond. The dev bonds a real X account with a zero-knowledge proof. Buyers see that a real account is behind the launch, but not which one." |
| 3 | 0:35–0:50 | The raise fills and the Pool Launch token goes live, with Ghost Dividends in its vault slot. | "When the raise fills, Flap's Pool Launch creates the token. Its tax goes straight into the Ghost Dividends vault." |
| 4 | 0:50–1:10 | Vault panel: make a ghost key, save it, shield 2 notes. Then a few buys and sells; the vault balance rises. | "Holders shield their tokens as notes, each tied to a ghost key that's just a point on a curve. Trading tax flows in." |
| 5 | 1:10–1:20 | The round countdown ends and the round closes by itself: BscScan shows the close sent by Flap Trigger Service, not by us. The panel shows the share per note. | "Flap Trigger Service closes every round on its own, with no bot to run. Each round, the vault splits what came in across every note that waited a full round." |
| 6 | 1:20–1:45 | Paste a brand-new wallet, choose Relayer, press Ghost claim. BscScan shows the claim tx: a ring of notes and the fresh wallet, paid by the relayer. A second claim for the same note is refused. | "The claim goes to a wallet that has never been used, and the relayer pays the gas. The transaction proves one of these notes is mine without saying which. Claiming twice is refused." |
| 6b | (10 s, optional) | "Claim automatically": sign the next 6 rounds once; later, a round closes and the payout lands without anyone touching the panel. | "Or sign the next rounds once, and each payout arrives by itself after its round closes." |
| 7 | 1:45–1:55 | The bond page: an early exit flips the status to **Broken** and reveals the handle; part of the penalty lands in the vault. | "If the dev breaks the bond by pulling out early, the X account is revealed, and part of the penalty goes to holders like tax." |
| 8 | 1:55–2:00 | Repo and preview link. | "Private Vault claims for every holder, and a dev who can stay anonymous but not unaccountable. Built on Flap." |

Notes for recording:
- The close in shot 5 should be a real Flap Trigger Service transaction (testnet service `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2`). If its callback ever fails, the panel shows Retry round close, which anyone can press.
- The ring signature runs in plain TypeScript in Flap's UI template, and BNB Chain's curve precompiles check it on-chain. No trusted setup.
- If the joint token isn't live yet, steps 4–6 can use the demo vault (`0x0f9a86C4Da1f22216F466B39ee0728Fa0a33CD36`).
