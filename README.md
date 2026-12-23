# Ghost Bond

Flap track entry for the BNB Chain Privacy Hackathon: one Flap **Pool Launch** token with two privacy pieces.

- **Ghost Dividends** (vault): the token's trading tax is paid to holders as BNB dividends, and each holder collects their share to any wallet with a ring signature, so a payout can't be traced back to the wallet that holds the tokens. Works for every holder, including people who bought on the market.
- **Sealed Dev Bond** (launcher): see `contracts/src/devbond/`.

## Layout

| Path | What |
|---|---|
| `contracts/` | One Foundry project. `src/flap/` is Flap's Pool Launch spec (unchanged); `src/bonding-curve/flap/` is Flap's bonding-curve spec (unchanged). |
| `contracts/src/GhostRing.sol` | Ring-signature verifier over BN254 using the ecAdd/ecMul precompiles |
| `contracts/src/GhostDividendsCore.sol` | All vault logic: notes, epochs, Trigger integration, ghost claims |
| `contracts/src/GhostDividendsPoolLaunch.sol` | pl-v1 vault + factory (the one this entry ships with) |
| `contracts/src/bonding-curve/` | The same vault for bonding-curve tokens (`newTokenV6WithVault`) |
| `contracts/src/devbond/` | Sealed Dev Bond launcher |
| `sdk/` | TypeScript ring signer (plain BigInt + viem), used by the tests through `ffi` |
| `ui/ghost-dividends/` | Vault UI package for Flap's UI template |
| `relayer/` | Two Vercel functions that pay claim gas for a flat fee |

## Run the tests

```bash
cd sdk && npm ci && cd ../contracts
git submodule update --init --recursive
forge test -vv
```

## Deploy (BNB testnet)

Actions → **Deploy to BNB testnet** → Run workflow. Needs the `DEPLOYER_KEY` repo secret (a testnet-only key with tBNB).
