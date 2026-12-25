# Ghost Dividends relayer

Two Vercel functions. `GET /api/info` returns the relayer address and its flat fee; `POST /api/relay` takes a ring-signed claim, dry-runs it against the vault, and submits it. The claim signature already fixes the payout wallet and fee, so the relayer can only send or refuse a claim; it can't redirect money.

Environment: `RELAYER_KEY` (a testnet-only key holding a little tBNB for gas), optional `RELAYER_FEE_WEI` (default 0.0001 BNB), optional `BSC_TESTNET_RPC`.

## Bond helper page (`/bond/`)

The Sealed Dev Bond's helper page for devs: prove the X account with a Reclaim QR scan and make the bond proof in the dev's own browser. Source in `devbond/helper/` (built with `npx vite build` into `relayer/bond/`, committed). `GET /api/reclaim-config?creator=0x...` signs a Reclaim request config for our X provider only; it never sees the proof, the handle or a secret. Environment: `RECLAIM_APP_ID` and `RECLAIM_APP_SECRET` (the X provider ID is fixed in the code). `/bond/` is served cross-origin isolated (COOP and COEP in `vercel.json`) so the prover can use several threads.
