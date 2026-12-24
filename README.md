# Ghost Bond

Flap track entry for the BNB Chain Privacy Hackathon: one Flap **Pool Launch** token with two privacy pieces.

- **Ghost Dividends** (vault): the token's trading tax is paid to holders as BNB dividends, and each holder collects their share to any wallet with a ring signature, so a payout can't be traced back to the wallet that holds the tokens. Works for every holder, including people who bought on the market.
- **Sealed Dev Bond** (launcher): the dev bonds a real, Flap-verified X account with a zero-knowledge proof before the raise opens. It stays sealed unless the dev takes their tokens out before the unlock date, which reveals the account on-chain and pays a penalty to backers and holders. See [docs/sealed-dev-bond.md](docs/sealed-dev-bond.md).

## Layout

| Path | What |
|---|---|
| `contracts/` | One Foundry project. `src/flap/` is Flap's Pool Launch spec (unchanged); `src/bonding-curve/flap/` is Flap's bonding-curve spec (unchanged). |
| `contracts/src/GhostRing.sol` | Ring-signature verifier over BN254 using the ecAdd/ecMul precompiles |
| `contracts/src/GhostDividendsCore.sol` | All vault logic: notes, epochs, Trigger integration, ghost claims |
| `contracts/src/GhostDividendsPoolLaunch.sol` | pl-v1 vault + factory (the one this entry ships with) |
| `contracts/src/bonding-curve/` | The same vault for bonding-curve tokens (`newTokenV6WithVault`) |
| `contracts/src/devbond/` | Sealed Dev Bond launcher + factory |
| `devbond/` | Sealed Dev Bond circuit (Noir), generated verifier, dev CLI, testnet addresses |
| `ui/sealed-bond-launcher/` | Launcher UI package for Flap's UI template |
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

## Deployed on BNB testnet (chain 97)

| Contract | Address |
|---|---|
| GhostDividendsPoolFactory (pl-v1) | `0xF56aA4fe4EabC09136D9539253F6171D48538Aac` |
| Vault beacon | `0x2aDe7D4d46ea311C5Ecd50F51FC157cAfC56dc44` |
| Vault implementation | `0x62a4f9e3Cf4Ef0a2f1c39650d17E19F17ec3bEa5` |
| Demo vault (stand-in ERC20 until the joint Pool Launch) | `0x0f9a86C4Da1f22216F466B39ee0728Fa0a33CD36` |
| Demo token | `0x16286923B7761ac249A654f4E16dcCc391D820F1` |

### Testnet demo run (Dec 24, 2026)

4 demo holders shielded 2 notes each (8 notes). 0.04 tBNB was paid in as tax. Epoch 1 closed with no earners, so the 0.04 carried over. Epoch 2 then split it across the 8 notes, 0.005 tBNB each. A ghost claim with a ring of all 8 notes paid one share to a fresh wallet, minus a 0.0001 tBNB relayer fee. The holder's wallet never touched the claim transaction. Vault state after the claim: `claims=1`, `totalClaimed=0.005 tBNB`, balance 0.035 tBNB left for the other 7 notes.

A second ghost claim went through the HTTP relayer (`https://ghostbond.vercel.app/api/relay`), the same path the Flap panel uses. Transaction `0x700f04939bc6f8e45a11ac5264eae1c2d70866744901e53fa5f11e90385c07f3`: ring of 8 notes, 0.0049 tBNB to a fresh wallet that had never been used. The relayer paid the gas and kept the 0.0001 tBNB fee.
