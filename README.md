# Backstop

**Live demo: [backstop-reactive.vercel.app](https://backstop-reactive.vercel.app)**, a liquidation desk ledger reading Base Sepolia and Reactive Lasna live.

**A keeperless liquidator for Morpho Blue. A reactive contract on Reactive Lasna rebuilds every borrower position from Morpho's own events, re-runs Morpho's health check on every oracle price tick, and calls back a pooled vault on Base Sepolia that liquidates within about a second. Depositors earn the liquidation incentive.**

Track: Every Second Counts. Live measured over 10 loops: mean 1.1 s, max 2 s, mean 5.4 blocks (200 ms blocks) from the price-tick block to the liquidation block, 10 of 10 loops liquidated.

Demo video: [demo/demo.mp4](demo/demo.mp4) (2 min 26 s, narrated walkthrough of the live run).

## The problem

Morpho Blue liquidations are permissionless, which means nobody is responsible for them. Morpho's own curator documentation says it directly:

> "Anyone can liquidate an unhealthy position, but no one has to."
> It recommends running your own liquidation bots and "forcing the realization of all bad debt ... even on dust positions".
> Source: [docs.morpho.org, bad debt tutorial](https://docs.morpho.org/curate/tutorials-v2/bad-debt/)

The field shows what that costs:

- **Off-chain keepers lose the race.** A 24-hour production post-mortem of a Morpho liquidation bot on Base recorded 2,701 liquidations and 0 wins; 2,418 of them (89.52%) were liquidated before the bot entered an active race. Source: [Masato, "2,701 Liquidations, 0 Wins", 2026-11-13](https://blog.masato25.com/en/posts/base-morpho-liquidation-bot-postmortem/).
- **Bad debt is written off, not prevented.** Morpho's API shows $7.70M of bad debt already shared by lenders and 58 stuck markets out of 275. Two Base markets (GUARD/USDC and REMIT/USDC) have been stuck since 2026-11-05. Source: [morphowatch.com/bad-debt, data updated 2026-11-30 09:01 UTC](https://morphowatch.com/bad-debt/).
- **A price feed that lies, or stops, strands the loan.** Two Ethereum markets carry about $7.5 million of loans that were never repaid. In the larger one the feed priced sdeUSD at $1.07 while it traded for pennies, then stopped on 2025-12-19, so the loan can never be liquidated; three Resolv markets were drained the same way in March 2026. Source: [Bitquery investigation, figures verified 2026-09-23](https://bitquery.io/investigations/morpho-zombie-markets).

Backstop turns liquidation from a race someone has to enter into a standing service that reacts on-chain the moment a position fails Morpho's own check, including dust positions and positions already underwater.

## How it works

```mermaid
flowchart LR
  subgraph Base["Base Sepolia (84532)"]
    M["Morpho Blue market"]
    O["PushOracle"]
    P["Reactive callback proxy"]
    V["BackstopVault"]
  end
  subgraph Lasna["Reactive Lasna"]
    R["BackstopReactive"]
  end
  M -->|"SupplyCollateral, WithdrawCollateral, Borrow, Repay, Liquidate, AccrueInterest"| R
  O -->|"PriceSet(price)"| R
  R -->|"callback request"| P
  P -->|"liquidate(borrower, originBlock)"| V
  V -->|"Morpho.liquidate()"| M
```

1. **Origin events.** Morpho Blue emits an event for every position change in the market, and the oracle emits `PriceSet` on every tick. `BackstopReactive` subscribes to seven streams: six Morpho market events plus the oracle.
2. **`react()` on Lasna.** Each delivered log updates the contract's position table. A price tick re-checks every tracked borrower; a borrow, collateral withdrawal or liquidation that leaves debt behind re-checks that borrower.
3. **Callback.** For each borrower that fails the health check the reactive contract requests a callback `liquidate(borrower, originBlock)` to `BackstopVault` on Base Sepolia with a 1,000,000 gas limit. The callback proxy stamps the reactive contract's address into the call, and the vault accepts only that sender.
4. **Liquidation.** The vault repays the borrower's whole debt from the pool and seizes collateral at Morpho's incentive. If the incentive would need more collateral than exists (an underwater position), it seizes all collateral and Morpho realizes the remaining bad debt. Seized collateral stays in the pool and is shared pro rata by depositors.

## What the reactive contract computes

`BackstopReactive` is the liquidation engine, not a relay:

- **Position ledger.** Per-borrower collateral and borrow shares, plus market-wide total borrow assets and shares, rebuilt from `SupplyCollateral`, `WithdrawCollateral`, `Borrow`, `Repay`, `Liquidate` (including realized bad debt) and `AccrueInterest`. A fork test asserts the ledger equals Morpho's own storage to the wei after a day of accrued interest.
- **Morpho's health check, re-run on every tick.** `debt = ceil(borrowShares * (totalBorrowAssets + 1) / (totalBorrowShares + 1e6))` and `maxDebt = collateral * price / 1e36 * lltv / 1e18`, with Morpho's rounding and virtual shares. A position is unhealthy when `maxDebt < debt`.
- **Callback discipline.** One request per unhealthy borrower; no repeat for 20 reactive blocks while a request is in flight; a liquidation event clears it and re-checks the remainder, so a liquidation that leaves debt behind is followed through. Up to 64 borrowers are scanned per price tick.
- **Trigger safety.** Morpho re-checks health inside `liquidate`, so the trigger path can only liquidate positions Morpho itself considers liquidatable.

## Live deployment

tUSD on Base Sepolia and BackstopReactive on Lasna share the address `0x5299…77bd`: one deployer sent each at the same nonce on its own chain, so the two contracts are distinct and live on different chains. Addresses below are labelled by chain.

| Chain | Contract | Address |
|---|---|---|
| Reactive Lasna | BackstopReactive | [`0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd`](https://lasna.reactscan.net/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia (84532) | BackstopVault | [`0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532`](https://sepolia.basescan.org/address/0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532) |
| Base Sepolia (84532) | PushOracle (market oracle, emits `PriceSet`) | [`0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e`](https://sepolia.basescan.org/address/0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e) |
| Base Sepolia (84532) | tUSD (loan token) | [`0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd`](https://sepolia.basescan.org/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia (84532) | tWETH (collateral token) | [`0x57822F33E2a807cF89223454E5761614262Eb18c`](https://sepolia.basescan.org/address/0x57822F33E2a807cF89223454E5761614262Eb18c) |
| Base Sepolia (84532) | Morpho Blue | [`0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`](https://sepolia.basescan.org/address/0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb) |
| Base Sepolia (84532) | Reactive callback proxy | [`0x476F44b11F5C942c58f4c8E3d0300E5710743585`](https://sepolia.basescan.org/address/0x476F44b11F5C942c58f4c8E3d0300E5710743585) |

- Morpho market id: `0x9eed0785a5155b85f9fe766747c21edc6594d81dd4d247d12422ff57b45e289b` (tUSD / tWETH, 86% LLTV, real Morpho Blue market).
- BackstopReactive deployment tx on Lasna: [`0xcff487ed…b07da`](https://lasna.reactscan.net/tx/0xcff487edb27330eedd739d36fdf5c62f4cab2591d359c0d13bcc446b7b2b07da).
- Machine-readable: [deployments/all.json](deployments/all.json).
- Borrower used by the live loops: [`0x1E327652428cF2B1790ed859114f54407b0d0A3B`](https://sepolia.basescan.org/address/0x1E327652428cF2B1790ed859114f54407b0d0A3B).

## Evidence: the full loop, origin event to callback

Each row is one live loop recorded by [scripts/race.sh](scripts/race.sh): a borrower opens a position near max LTV, the oracle price drops (origin transaction on Base Sepolia), `react()` runs on Lasna and requests the callback (reactive transaction), and the vault liquidates (callback transaction on Base Sepolia). Blocks and seconds are measured from the price-tick block to the liquidation block. Raw data: [evidence/loops.csv](evidence/loops.csv).

| Loop | Origin block | Origin tx (Base Sepolia) | Reactive tx (Lasna) | Callback block | Callback tx (Base Sepolia) | Blocks | Time | Repaid (tUSD) | Seized (tWETH) |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 67824050 | [`0x8ce4ba0f…46ec4f`](https://sepolia.basescan.org/tx/0x8ce4ba0f7fc393a7e3408b7fd5dc725afd02fd0d91a09c16ddb2b1988a46ec4f) | [`0xa362e855…85b8e4`](https://lasna.reactscan.net/tx/0xa362e8554e04e3fa60863271ef801d75626ab858bd67f4578dab73f32485b8e4) | 67824053 | [`0x721bbc55…86f0cd`](https://sepolia.basescan.org/tx/0x721bbc554501d00fe0a39f60cffb8e7de607ce4b1818c8258cdc75c60686f0cd) | 3 | 1 s | 25,026.00 | 9.6752 |
| 2 | 67824136 | [`0xccdb1942…ab940e`](https://sepolia.basescan.org/tx/0xccdb19424d292aa88132c3ab08e9a18ea3be43e4197f7189f198a7f8f6ab940e) | [`0x68158f27…33dfbf`](https://lasna.reactscan.net/tx/0x68158f27191029072aa1dab7694ccb54c2d09641d9b7cbf8db2226440833dfbf) | 67824144 | [`0xe316a7fb…241e48`](https://sepolia.basescan.org/tx/0xe316a7fb2102e6ad1436ad581e7075f5139a73a34643897d4e045aa860241e48) | 8 | 1 s | 25,838.72 | 9.9895 |
| 3 | 67824225 | [`0xda598a0f…64682b`](https://sepolia.basescan.org/tx/0xda598a0f03500dfce58562d3beac5dcdd0280580bc46a661c8e55702b164682b) | [`0x178b68c7…d5196f`](https://lasna.reactscan.net/tx/0x178b68c7b40da12a4ea9391457594cdafab2fe085c06b31dfb8ea5f114d5196f) | 67824231 | [`0xb3325aa1…854905`](https://sepolia.basescan.org/tx/0xb3325aa1f0f051f22769ff1cc622e7c9d1d2e9211bb3a5d8bfec16f56d854905) | 6 | 2 s | 25,865.11 | 9.9997 |
| 4 | 67824318 | [`0x6446055c…101d58`](https://sepolia.basescan.org/tx/0x6446055c63a30ce3b5cec7dc1959b9e75d7d99aef33fd6e76381b4d22e101d58) | [`0xf702afb9…d7604b`](https://lasna.reactscan.net/tx/0xf702afb962dc89a8dec932906d08351d33c8462cc3d35d79786a65fc2ad7604b) | 67824325 | [`0x324e1ef1…a48768`](https://sepolia.basescan.org/tx/0x324e1ef1f02eb7fd6bf71b15d0c7d3e1e4b22ffac669b275b11805a9f2a48768) | 7 | 1 s | 25,865.97 | 10.0000 |
| 5 | 67824419 | [`0x5a883206…e39b58`](https://sepolia.basescan.org/tx/0x5a88320619b3d52b8eb2f7cb58e3c86daff5d797c3bc33d96b6b722eafe39b58) | [`0xc2ced4f0…40672c`](https://lasna.reactscan.net/tx/0xc2ced4f0e7dcf09cf05982b8648ef7e7cfe337c3040a2b023ef521bfe140672c) | 67824423 | [`0x31d6b3e8…3f0e9f`](https://sepolia.basescan.org/tx/0x31d6b3e848a22dcfb723d8232be0540bde672de1db6018dea5bb28640f3f0e9f) | 4 | 1 s | 25,866.00 | 10.0000 |
| 6 | 67824505 | [`0x1a14eb23…a5a3a6`](https://sepolia.basescan.org/tx/0x1a14eb23438ae9cd84a8a58a98c932c1b3a5c4e7ae97a932fb6fdd3e68a5a3a6) | [`0x15f8b8e9…56b7b8`](https://lasna.reactscan.net/tx/0x15f8b8e9a2fdd3a4a555150931f85f228ccdc1275fbaffd4681cbf392d56b7b8) | 67824509 | [`0x6cfc5501…80af6f`](https://sepolia.basescan.org/tx/0x6cfc5501515ca2a99bc665e922894b40392744c47f0b9484697a28e45580af6f) | 4 | 1 s | 25,866.00 | 10.0000 |
| 7 | 67824595 | [`0x9ef276e3…c00541`](https://sepolia.basescan.org/tx/0x9ef276e3550bc206b5f5c4caf5d5edc7255a4b334ac4f5d8eba294ab04c00541) | [`0x70845767…b6e2cf`](https://lasna.reactscan.net/tx/0x7084576765f1da9b480ae4d34d7a43d6dfbc16079d48e12fee89c8b2d7b6e2cf) | 67824599 | [`0x40178838…c3b295`](https://sepolia.basescan.org/tx/0x401788387e452dc10857d7aee10c10ecdd25c928ac46d0db88a51ca9c2c3b295) | 4 | 1 s | 25,866.00 | 10.0000 |
| 8 | 67824688 | [`0x74d746ba…77ec33`](https://sepolia.basescan.org/tx/0x74d746ba7317b3c914f4fa5dbcd9854b786f68e47a849b84fdadc3329d77ec33) | [`0xd722e10e…b9b545`](https://lasna.reactscan.net/tx/0xd722e10e681dc4912e4275b74e25000de7c7b8afb158b0f3946e068766b9b545) | 67824695 | [`0x31f9901e…dd0e4d`](https://sepolia.basescan.org/tx/0x31f9901ea440dffbdf1723def79154c2c662514a45b874074c63a5c32ddd0e4d) | 7 | 1 s | 25,866.00 | 10.0000 |
| 9 | 67824782 | [`0x73ff4459…8dbee7`](https://sepolia.basescan.org/tx/0x73ff445904a38f751b471d27c4922db94091ce423ab6611d08952e5bd58dbee7) | [`0x945cc1ee…10a18f`](https://lasna.reactscan.net/tx/0x945cc1ee36dad63b2605ae21b8ce1837a2aa0955be3c884ccd9794da7110a18f) | 67824788 | [`0x5905ac1b…0c8682`](https://sepolia.basescan.org/tx/0x5905ac1b2bfbfa75f4f270638e1aeadeda72a7b5d2f95fb81613c566f60c8682) | 6 | 1 s | 25,866.00 | 10.0000 |
| 10 | 67824871 | [`0x090720e2…a2fc12`](https://sepolia.basescan.org/tx/0x090720e22faf26c04fe39a542a4f969bcfb7a42e5e441ed4bc4d03c4caa2fc12) | [`0xd75a6d96…387de2`](https://lasna.reactscan.net/tx/0xd75a6d967d172fb83a018c7ffe26c701a7fae59d51ccba031682c35a29387de2) | 67824876 | [`0x5847dd14…f3214d`](https://sepolia.basescan.org/tx/0x5847dd14f740be82db83bf719e4018c360b27d8c1d0c22e1d86e434cdbf3214d) | 5 | 1 s | 25,866.00 | 10.0000 |

| Metric | Value |
|---|---|
| Loops liquidated | 10 of 10 |
| Mean time, price tick to liquidation | 1.1 s |
| Max time | 2 s |
| Mean blocks | 5.4 (min 3, max 8) |

Loop 1 end to end: the oracle tick lands in Base block 67,824,050, `react()` runs on Lasna block 10,024,773 and the explorer shows the callback moving through requested, relayed, sent, included and confirmed with destination tx `0x721bbc55…686f0cd`, and the vault liquidates in Base block 67,824,053. The vault repaid 25,026.00 tUSD and seized 9.6752 tWETH, which is worth 26,123 tUSD at the 2,700 post-tick price: the difference is the liquidation incentive that stays with depositors.

## Tests

Six Foundry fork tests in [test/Backstop.t.sol](test/Backstop.t.sol) run against the real Morpho Blue deployment on Base Sepolia. A system-contract recorder delivers each Morpho log to `react()` and executes the recorded callback exactly as the callback proxy would, so the whole path from origin event to liquidation runs inside the test.

| Test | What it proves |
|---|---|
| `test_shadowLedgerMatchesMorphoAndLiquidatesOnCrash` | The ledger's shares, collateral and totals equal Morpho's after a day of interest; a healthy position triggers nothing; a price crash triggers exactly one liquidation; the vault clears the debt, seizes collateral and its assets rise above the deposit; the ledger then sees the liquidation. |
| `test_noDuplicateRequestWhilePending` | Two consecutive price drops still produce one callback request. |
| `test_rejectsForeignCallbackSender` | The vault rejects a callback relaying a different reactive contract and any caller that is not the callback proxy. |
| `test_underwaterPositionRealizesBadDebt` | At a price where no profitable liquidation exists, all collateral is seized, the residual debt is realized as bad debt, and the ledger still matches Morpho. |
| `test_dustPositionIsStillLiquidated` | A position with 30 cents of collateral is cleared. |
| `test_healthyPositionIsNeverSeized` | A direct callback against a healthy position is refused by Morpho; the debt stays open. |

```bash
git clone --recurse-submodules https://github.com/kamalbuilds/backstop-reactive
cd backstop-reactive
forge test
```

Result: 6 passed, 0 failed. The fork uses the `base_sepolia` RPC endpoint from [foundry.toml](foundry.toml).

## Deploy and rerun the live scripts

Prerequisites: [Foundry](https://book.getfoundry.sh/), `jq`, `bc`, and one funded key on Base Sepolia (about 0.05 ETH).

```bash
cp .env.example .env      # set PRIVATE_KEY, optionally BASE_SEPOLIA_RPC and LASNA_RPC
scripts/deploy.sh         # full deployment
scripts/race.sh 10        # 10 live loops, appends to evidence/loops.csv
```

`scripts/deploy.sh` requests lREACT from the Base Sepolia faucet contract when the Lasna balance is low, precomputes the address the reactive contract will take from the deployer's Lasna nonce, runs [script/DeployBase.s.sol](script/DeployBase.s.sol) (tokens, oracle, a real Morpho market, `BackstopVault`, seed liquidity), deploys `BackstopReactive` on Lasna with the vault, oracle and market id as constructor arguments, asserts the deployed address matches the one the vault trusts, and writes [deployments/all.json](deployments/all.json).

`scripts/race.sh N` runs N loops against the live deployment. Each loop funds the vault, opens a borrower position near max LTV, drops the oracle price, waits for the `Backstopped` event from the vault, finds the matching `LiquidationRequested` event on Lasna, and records the transaction hashes, blocks and timestamps.

Rebuild the demo video with `python3 demo/build_video.py` (needs macOS `say`, `ffmpeg`, Pillow). Narration is in [demo/script.md](demo/script.md).

## Repository map

| Path | Role |
|---|---|
| [src/BackstopReactive.sol](src/BackstopReactive.sol) | Reactive contract: subscriptions, position ledger, health check, callback requests |
| [src/BackstopVault.sol](src/BackstopVault.sol) | Pooled liquidator: deposit, pro-rata withdraw, callback-only `liquidate` |
| [src/PushOracle.sol](src/PushOracle.sol) | Morpho-compatible oracle that announces every tick with `PriceSet` |
| [src/IMorpho.sol](src/IMorpho.sol) | Morpho Blue interface and event topics |
| [src/TestToken.sol](src/TestToken.sol) | Loan and collateral tokens of the demo market |
| [test/Backstop.t.sol](test/Backstop.t.sol) | Fork tests on real Morpho Blue |
| [scripts/](scripts) | Deploy and live loop runner |
| [evidence/loops.csv](evidence/loops.csv) | Raw measurements of the 10 live loops |
