# Ghost Dividends — demo video script (about 2 minutes)

1. **Problem (15 s).** Show a normal tax-dividend token on a block explorer: every payout goes from the vault to a holder's wallet, so anyone can see who holds and earns what.
2. **Shield (25 s).** In the Flap vault panel: make a ghost key, save it, and shield 2 notes. Point out that the shield transaction is public, but the ghost keys are only curve points.
3. **Earn (20 s).** Tax arrives in the vault. The epoch countdown runs out and someone presses Close epoch (or the Flap Trigger does it). The panel shows the share per note.
4. **Ghost claim (40 s).** Paste a brand-new wallet address, choose Relayer, and press Ghost claim. In the explorer, show the claim transaction: it names a ring of notes and the fresh wallet, but nothing ties it to the holder's wallet. Show that a second claim for the same note is refused (key image already used).
5. **How (20 s).** Explain the ring signature: a zero-knowledge proof of "one of these notes is mine". It runs in plain TypeScript inside Flap's UI template and is checked by BNB Chain's curve precompiles. No trusted setup.
6. **Close (10 s).** Private Vault claims, for every holder, including people who bought on the market.
