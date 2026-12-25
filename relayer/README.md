# Ghost Dividends relayer

Two Vercel functions. `GET /api/info` returns the relayer address and its flat fee; `POST /api/relay` takes a ring-signed claim, dry-runs it against the vault, and submits it. The claim signature already fixes the payout wallet and fee, so the relayer can only send or refuse a claim; it can't redirect money.

Environment: `RELAYER_KEY` (a testnet-only key holding a little tBNB for gas), optional `RELAYER_FEE_WEI` (default 0.0001 BNB), optional `BSC_TESTNET_RPC`.

## Bond helper page (`/bond/`)

The Sealed Dev Bond's helper page for devs: prove the X account with a Reclaim QR scan and make the bond proof in the dev's own browser. Source in `devbond/helper/` (built with `npx vite build` into `relayer/bond/`, committed). The X check runs in Reclaim's own page: `POST /api/reclaim-session {creator}` opens a session on our private X provider (context: the launch wallet only) and returns its link; `GET /api/reclaim-result?session=<id>` passes the signed result through from Reclaim's pull queue, and `POST /api/reclaim-result {session, ack: true}` deletes it there once the page has it. The server stores and logs nothing; the bond circuit checks the attestor's signature. Environment: `RECLAIM_ORG_SECRET` (the org's API key), `RECLAIM_X_PROVIDER_ID` and `RECLAIM_X_PROVIDER_VERSION`. `/bond/` is served cross-origin isolated (COOP and COEP in `vercel.json`) so the prover can use several threads.
