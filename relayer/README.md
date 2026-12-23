# Ghost Dividends relayer

Two Vercel functions. `GET /api/info` returns the relayer address and its flat fee; `POST /api/relay` takes a ring-signed claim, dry-runs it against the vault, and submits it. The claim signature already fixes the payout wallet and fee, so the relayer can only send or refuse a claim; it can't redirect money.

Environment: `RELAYER_KEY` (a testnet-only key holding a little tBNB for gas), optional `RELAYER_FEE_WEI` (default 0.0001 BNB), optional `BSC_TESTNET_RPC`.
