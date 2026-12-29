# Ghost Bond: the real testnet launch, step by step

Rehearsed end to end on a fork of the live BNB Testnet Portal by `test_dryRun_realLaunchInOneGo`, with this same script and `contracts/script/launch.json`.

## Before

1. **Flap switches the Launcher factory on** (`setLauncherFactoryMultiplier`). Until then `Portal.newLauncher` refuses it.
2. **The launch wallet holds about 2.56 tBNB.** That covers a 2.52 tBNB raise (the Portal's floor is 2.5 at a 50% pool share), a 0.01 stake, about 0.005 in fees and about 0.02 in gas. The launch wallet is the testnet wallet `0xAd61041024cd2Cc9eaDBFc4f06B571B7d3A2af6d`. Its balance shows at https://ghostbond.vercel.app/api/info.
3. **The dev makes the bond proof for that wallet.** Enter `0xAd61041024cd2Cc9eaDBFc4f06B571B7d3A2af6d` as the launch wallet in the bond helper (or `bond.mjs prove --creator`), then save the result as `contracts/script/bond-proof.json` and commit it. It holds only what goes on-chain anyway: the commitment, the age bound and the proof. Keep `bond-secret.json` private and out of the repo.

## Launch

Actions → **BNB testnet** → Run workflow, with:

- script: `script/LaunchGhostBond.s.sol:LaunchGhostBond`
- env: `LAUNCHER_FACTORY=0xbcA6AA777D0F1D124E8Dd74765480f6e0A0B7501 BOND_FILE=script/bond-proof.json`

The run prints the Launcher, the token and the Ghost Dividends vault. If the bond factory is redeployed first, swap in its address.

## Right after

1. Open the token's vault in the Flap preview, make a ghost key and shield a few notes.
2. Sign claims for the next rounds ("Claim automatically").
3. Make a few buys and sells so tax flows in; Flap Trigger Service closes the round after 10 minutes.
4. Record the demo (`docs/demo-script.md`), post on X (`docs/x-post.md`), and fill the HackQuest form (`docs/submission.md`).
