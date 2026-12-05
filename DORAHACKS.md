**Live demo: [backstop-reactive.vercel.app](https://backstop-reactive.vercel.app)** | **GitHub: [kamalbuilds/backstop-reactive](https://github.com/kamalbuilds/backstop-reactive)** | **Demo video (2 min 26 s): [demo.mp4](https://github.com/kamalbuilds/backstop-reactive/blob/master/demo/demo.mp4)**

Track: Every Second Counts. Measured over 10 live loops: 10 of 10 liquidated, mean 1.1 s and max 2 s from price tick to liquidation, mean 5.4 Base blocks of 200 ms.

![Backstop live site: liquidation desk ledger reading Base Sepolia and Reactive Lasna](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/hero.png)

## The problem

On Morpho Blue, anyone can liquidate an unhealthy loan and nobody has to. That sentence is Morpho's own, from its curator documentation: "Anyone can liquidate an unhealthy position, but no one has to." The same page lists when positions stay unliquidated: the position is dust, gas costs more than the incentive, no swap route is deep enough, or the oracle prices the collateral above its market price. It tells curators to run their own liquidation bots and to force the realization of bad debt, even on dust ([docs.morpho.org, bad debt tutorial](https://docs.morpho.org/curate/tutorials-v2/bad-debt/)).

The people who pay are lenders. On Morpho a loss stays inside the one market where it happened, and the lenders in that market split it. Three incidents show how it plays out.

- **A Base liquidation bot that never won.** Masato ran a Morpho Blue liquidation bot on Base mainnet through a 24-hour volatility stress test: 2,701 liquidations, 0 wins. 2,418 of them (89.52%) were taken before the bot entered an active race. A single remote batch check (position, market, oracle) took 431 to 954 ms against Base sub-blocks that arrive about every 200 ms, so the state was stale before the bot finished reading it. Source: [Masato, "2,701 Liquidations, 0 Wins", 2026-11-13](https://blog.masato25.com/en/posts/base-morpho-liquidation-bot-postmortem/).
- **Two Base markets stuck since 2026-11-05.** GUARD / USDC and REMIT / USDC each had about $25 million lent out when they got stuck ($25.26M and $25.25M). Across Morpho, $7.69M of bad debt is already written off and shared by lenders, 57 markets of 275 are stuck, and 12 listed vaults lend into them, led by RockawayX Midas USDC Prime on Base with $193K in cbETH / USDC. Source: [morphowatch.com/bad-debt, Morpho API data updated 2026-12-03 15:31 UTC](https://morphowatch.com/bad-debt/).
- **A price feed that lied, then stopped.** Two Ethereum markets carry about $7.5 million of loans that were never repaid. In the larger one the feed priced sdeUSD at $1.07 while it traded for pennies, then stopped updating on 2025-12-19, so the loan can never be liquidated. Three Resolv markets were drained the same way in March 2026. Source: [Bitquery investigation, figures verified 2026-09-23](https://bitquery.io/investigations/morpho-zombie-markets).

A bot on a server loses the race on latency. When no bot is running at all, lenders absorb the loss.

## The solution

Backstop is a pooled liquidation vault that triggers itself. Lenders deposit the loan token into a vault on Base Sepolia. A contract on Reactive Lasna watches one Morpho Blue market, tracks every borrower, and the instant a price tick pushes a position past Morpho's own health limit it orders the vault to liquidate. The vault repays the debt, keeps the seized collateral and the liquidation incentive, and every depositor shares the gain pro rata.

No keeper, no server, no bot key. Dust positions get cleared. Underwater positions get all their collateral seized so Morpho books the bad debt at once instead of letting paper interest compound.

## How it works

1. **Origin event, Base Sepolia.** The market's oracle emits `PriceSet` on every tick, and Morpho Blue emits `SupplyCollateral`, `WithdrawCollateral`, `Borrow`, `Repay`, `Liquidate` and `AccrueInterest` for every position change.
2. **`react()`, Reactive Lasna.** `BackstopReactive` receives each log, updates its position table, and on a price tick re-runs Morpho's health check for every tracked borrower.
3. **Callback, Base Sepolia.** For each failing borrower the reactive contract requests `liquidate(borrower, originBlock)` on `BackstopVault` through the Reactive callback proxy, with a 1,000,000 gas limit.
4. **Liquidation.** The vault repays the whole debt from the pool and seizes collateral at Morpho's incentive. Morpho re-checks health inside `liquidate`, so a healthy loan cannot be touched.

![The loop on the live site: origin event, react(), callback, with the cross-chain parity check below](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/loop.png)

## Why Reactive is the core, not an add-on

The reactive contract is the liquidation engine. Take it away and nothing is left that could decide anything.

**What `react()` computes on-chain.** `BackstopReactive` holds a shadow ledger of the market: per-borrower collateral and borrow shares, plus market-wide total borrow assets and total borrow shares, rebuilt purely from Morpho's events. On each log it applies the change. On each oracle tick it loops over up to 64 tracked borrowers and evaluates Morpho's formulas with Morpho's rounding and virtual shares:

```
debt    = ceil(borrowShares * (totalBorrowAssets + 1) / (totalBorrowShares + 1e6))
maxDebt = collateral * price / 1e36 * lltv / 1e18
unhealthy when maxDebt < debt
```

A borrow, a collateral withdrawal, or a liquidation that leaves debt behind re-checks that one borrower. A request in flight blocks repeats for 20 reactive blocks, so each failing borrower gets one callback, and a `Liquidate` event clears the flag and checks the remainder.

**Which subscriptions it holds.** Seven, all registered in the constructor. Six are Morpho Blue events (`SupplyCollateral`, `WithdrawCollateral`, `Borrow`, `Repay`, `Liquidate`, `AccrueInterest`) filtered by topic 1 to this market's id, with the other topics left as wildcards, because the Morpho singleton emits for every market on the chain. The seventh is `PriceSet` on the market oracle. The same checks run again inside `react()`: chain id, emitter address and market id.

**Why a bot or a cron is worse here.** An off-chain liquidator needs a server to run on, a funded hot key on the destination chain, an RPC endpoint to poll, and a person to keep all three alive. Each is a single point of failure. Polling adds its interval to detection time, and the Masato post-mortem puts a number on the RPC leg: one round trip of 431 to 954 ms spans several 200 ms blocks, so the position is stale before the check returns. Backstop has none of these parts. The trigger is the price-tick log itself, delivered to `react()` as it happens. The callback is authenticated by the Reactive callback proxy, so the vault accepts one caller relaying one reactive contract and there is no bot key to hold or leak. The vault pays the callback fee from its own balance; the first live callback cost 0.0000013232274 ETH.

**Why Omni's 1 s blocks change what is possible.** Reactive's own docs describe the network as CometBFT with instant finality and no reorgs, with block times around 1 s, down from roughly 7 s ([dev.reactive.network](https://dev.reactive.network/)). Seven seconds is 35 Base blocks of 200 ms, so one 7 s reactive block spans 35 Base blocks. At about 1 s the reaction lands inside the same second: the 10 live loops close in 3 to 8 Base blocks, mean 5.4, which is about 1.1 s. With no reorgs on the Reactive chain, a ledger update that has been written stays written, which makes a contract a safe place to keep the position table instead of a server's database.

## Features

- Keeperless: no bot, no server, no keeper key. The Reactive contract triggers the vault.
- Shadow ledger of every borrower in the market, rebuilt from Morpho events and equal to Morpho's own storage to the wei after a day of accrued interest.
- Morpho's exact health math on every oracle tick: ceil rounding on debt, virtual shares, LLTV applied the way Morpho applies it.
- Pooled vault: lenders deposit the loan token and withdraw a pro-rata share of loan token and seized collateral. After the 10 recorded loops the pool value per share reads 1.1023 tUSD on the live site.
- Dust positions are cleared: a test liquidates a position holding 30 cents of collateral.
- Underwater positions are closed out: all collateral is seized and Morpho realizes the residual as bad debt.
- One request per unhealthy borrower, with follow-through when a partial liquidation leaves debt behind.
- Safe by construction: the vault accepts only the Reactive callback proxy relaying this reactive contract, and Morpho refuses to liquidate a healthy position.
- Live site with no backend: it reads both chains from your browser, compares the Reactive ledger with Morpho's storage, and re-reads the receipts of all 30 loop transactions on page load.

![Recorded loops on the live site: price tick block to liquidation block for all 10 loops](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/evidence.png)

## Live proof

Each row is one live loop from [scripts/race.sh](https://github.com/kamalbuilds/backstop-reactive/blob/master/scripts/race.sh). A borrower opens a position near max LTV, the oracle price drops from 3,000 to 2,700 (origin transaction on Base Sepolia), `react()` runs on Lasna and requests the callback (reactive transaction), and the vault liquidates (callback transaction on Base Sepolia). Blocks and seconds run from the price-tick block to the liquidation block. Raw data: [evidence/loops.csv](https://github.com/kamalbuilds/backstop-reactive/blob/master/evidence/loops.csv).

| Loop | Origin tx (Base Sepolia) | Reactive tx (Lasna) | Callback tx (Base Sepolia) | Base block range | Blocks | Time |
|---|---|---|---|---|---|---|
| 1 | [0x8ce4ba0f…46ec4f](https://sepolia.basescan.org/tx/0x8ce4ba0f7fc393a7e3408b7fd5dc725afd02fd0d91a09c16ddb2b1988a46ec4f) | [0xa362e855…85b8e4](https://lasna.reactscan.net/tx/0xa362e8554e04e3fa60863271ef801d75626ab858bd67f4578dab73f32485b8e4) | [0x721bbc55…86f0cd](https://sepolia.basescan.org/tx/0x721bbc554501d00fe0a39f60cffb8e7de607ce4b1818c8258cdc75c60686f0cd) | 67824050 to 67824053 | 3 | 1 s |
| 2 | [0xccdb1942…ab940e](https://sepolia.basescan.org/tx/0xccdb19424d292aa88132c3ab08e9a18ea3be43e4197f7189f198a7f8f6ab940e) | [0x68158f27…33dfbf](https://lasna.reactscan.net/tx/0x68158f27191029072aa1dab7694ccb54c2d09641d9b7cbf8db2226440833dfbf) | [0xe316a7fb…241e48](https://sepolia.basescan.org/tx/0xe316a7fb2102e6ad1436ad581e7075f5139a73a34643897d4e045aa860241e48) | 67824136 to 67824144 | 8 | 1 s |
| 3 | [0xda598a0f…64682b](https://sepolia.basescan.org/tx/0xda598a0f03500dfce58562d3beac5dcdd0280580bc46a661c8e55702b164682b) | [0x178b68c7…d5196f](https://lasna.reactscan.net/tx/0x178b68c7b40da12a4ea9391457594cdafab2fe085c06b31dfb8ea5f114d5196f) | [0xb3325aa1…854905](https://sepolia.basescan.org/tx/0xb3325aa1f0f051f22769ff1cc622e7c9d1d2e9211bb3a5d8bfec16f56d854905) | 67824225 to 67824231 | 6 | 2 s |
| 4 | [0x6446055c…101d58](https://sepolia.basescan.org/tx/0x6446055c63a30ce3b5cec7dc1959b9e75d7d99aef33fd6e76381b4d22e101d58) | [0xf702afb9…d7604b](https://lasna.reactscan.net/tx/0xf702afb962dc89a8dec932906d08351d33c8462cc3d35d79786a65fc2ad7604b) | [0x324e1ef1…a48768](https://sepolia.basescan.org/tx/0x324e1ef1f02eb7fd6bf71b15d0c7d3e1e4b22ffac669b275b11805a9f2a48768) | 67824318 to 67824325 | 7 | 1 s |
| 5 | [0x5a883206…e39b58](https://sepolia.basescan.org/tx/0x5a88320619b3d52b8eb2f7cb58e3c86daff5d797c3bc33d96b6b722eafe39b58) | [0xc2ced4f0…40672c](https://lasna.reactscan.net/tx/0xc2ced4f0e7dcf09cf05982b8648ef7e7cfe337c3040a2b023ef521bfe140672c) | [0x31d6b3e8…3f0e9f](https://sepolia.basescan.org/tx/0x31d6b3e848a22dcfb723d8232be0540bde672de1db6018dea5bb28640f3f0e9f) | 67824419 to 67824423 | 4 | 1 s |
| 6 | [0x1a14eb23…a5a3a6](https://sepolia.basescan.org/tx/0x1a14eb23438ae9cd84a8a58a98c932c1b3a5c4e7ae97a932fb6fdd3e68a5a3a6) | [0x15f8b8e9…56b7b8](https://lasna.reactscan.net/tx/0x15f8b8e9a2fdd3a4a555150931f85f228ccdc1275fbaffd4681cbf392d56b7b8) | [0x6cfc5501…80af6f](https://sepolia.basescan.org/tx/0x6cfc5501515ca2a99bc665e922894b40392744c47f0b9484697a28e45580af6f) | 67824505 to 67824509 | 4 | 1 s |
| 7 | [0x9ef276e3…c00541](https://sepolia.basescan.org/tx/0x9ef276e3550bc206b5f5c4caf5d5edc7255a4b334ac4f5d8eba294ab04c00541) | [0x70845767…b6e2cf](https://lasna.reactscan.net/tx/0x7084576765f1da9b480ae4d34d7a43d6dfbc16079d48e12fee89c8b2d7b6e2cf) | [0x40178838…c3b295](https://sepolia.basescan.org/tx/0x401788387e452dc10857d7aee10c10ecdd25c928ac46d0db88a51ca9c2c3b295) | 67824595 to 67824599 | 4 | 1 s |
| 8 | [0x74d746ba…77ec33](https://sepolia.basescan.org/tx/0x74d746ba7317b3c914f4fa5dbcd9854b786f68e47a849b84fdadc3329d77ec33) | [0xd722e10e…b9b545](https://lasna.reactscan.net/tx/0xd722e10e681dc4912e4275b74e25000de7c7b8afb158b0f3946e068766b9b545) | [0x31f9901e…dd0e4d](https://sepolia.basescan.org/tx/0x31f9901ea440dffbdf1723def79154c2c662514a45b874074c63a5c32ddd0e4d) | 67824688 to 67824695 | 7 | 1 s |
| 9 | [0x73ff4459…8dbee7](https://sepolia.basescan.org/tx/0x73ff445904a38f751b471d27c4922db94091ce423ab6611d08952e5bd58dbee7) | [0x945cc1ee…10a18f](https://lasna.reactscan.net/tx/0x945cc1ee36dad63b2605ae21b8ce1837a2aa0955be3c884ccd9794da7110a18f) | [0x5905ac1b…0c8682](https://sepolia.basescan.org/tx/0x5905ac1b2bfbfa75f4f270638e1aeadeda72a7b5d2f95fb81613c566f60c8682) | 67824782 to 67824788 | 6 | 1 s |
| 10 | [0x090720e2…a2fc12](https://sepolia.basescan.org/tx/0x090720e22faf26c04fe39a542a4f969bcfb7a42e5e441ed4bc4d03c4caa2fc12) | [0xd75a6d96…387de2](https://lasna.reactscan.net/tx/0xd75a6d967d172fb83a018c7ffe26c701a7fae59d51ccba031682c35a29387de2) | [0x5847dd14…f3214d](https://sepolia.basescan.org/tx/0x5847dd14f740be82db83bf719e4018c360b27d8c1d0c22e1d86e434cdbf3214d) | 67824871 to 67824876 | 5 | 1 s |

10 of 10 loops liquidated. Mean 1.1 s, max 2 s, mean 5.4 blocks (min 3, max 8). Across the 10 loops the vault repaid about 257,791.8 tUSD of debt and seized 99.6643 tWETH.

**Loop 1 end to end.** The oracle tick lands in Base block 67,824,050. `react()` runs on Lasna block 10,024,773 (125,974 gas used) and the explorer shows the callback moving through requested, relayed, sent, included and confirmed. The vault liquidates in Base block 67,824,053, three blocks and one second after the tick. It repays 25,026.00 tUSD and seizes 9.6752 tWETH, worth 26,123 tUSD at the 2,700 post-tick price. The gap of about 1,097 tUSD is the liquidation incentive, and it stays with the depositors.

**1. Origin transaction, Base Sepolia.** The oracle's `setPrice` call, block 67,824,050.

![Origin transaction on BaseScan](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/origin-base-sepolia.png)

**2. Reactive transaction, Lasna.** The system contract delivers the log to `react()`, and the callback walks from requested to confirmed.

![Reactive transaction on Reactscan](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/reactive-lasna.png)

**3. Callback transaction, Base Sepolia.** The callback proxy calls the vault; 25,026.00 tUSD goes to Morpho and 9.6752 tWETH comes back.

![Callback transaction on BaseScan](https://raw.githubusercontent.com/kamalbuilds/backstop-reactive/master/docs/screens/callback-base-sepolia.png)

## Tests

Six Foundry fork tests in [test/Backstop.t.sol](https://github.com/kamalbuilds/backstop-reactive/blob/master/test/Backstop.t.sol) run against the real Morpho Blue deployment on Base Sepolia. A system-contract recorder delivers each Morpho log to `react()` and runs the recorded callback the way the callback proxy would, so the whole path from origin event to liquidation executes inside the test. Each guard was broken once to confirm its test turns red, then restored.

| Test | What it proves |
|---|---|
| `test_shadowLedgerMatchesMorphoAndLiquidatesOnCrash` | The ledger's shares, collateral and totals equal Morpho's after a day of interest. A healthy position triggers nothing. A price crash triggers exactly one liquidation, the vault clears the debt and its assets rise above the deposit, and the ledger then sees the liquidation. |
| `test_noDuplicateRequestWhilePending` | Two consecutive price drops still produce one callback request. |
| `test_rejectsForeignCallbackSender` | The vault rejects a callback relaying a different reactive contract, and any caller that is not the callback proxy. |
| `test_underwaterPositionRealizesBadDebt` | Where no profitable liquidation exists, all collateral is seized, the residual debt is realized as bad debt, and the ledger still matches Morpho. |
| `test_dustPositionIsStillLiquidated` | A position with 30 cents of collateral is cleared. |
| `test_healthyPositionIsNeverSeized` | A direct callback against a healthy position is refused by Morpho and the debt stays open. |

```bash
git clone --recurse-submodules https://github.com/kamalbuilds/backstop-reactive
cd backstop-reactive
forge test
```

Result: 6 passed, 0 failed.

## Deployed contracts

| Chain | Contract | Address |
|---|---|---|
| Reactive Lasna | BackstopReactive | [`0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd`](https://lasna.reactscan.net/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia (84532) | BackstopVault | [`0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532`](https://sepolia.basescan.org/address/0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532) |
| Base Sepolia (84532) | PushOracle (market oracle, emits `PriceSet`) | [`0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e`](https://sepolia.basescan.org/address/0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e) |
| Base Sepolia (84532) | tUSD (loan token) | [`0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd`](https://sepolia.basescan.org/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia (84532) | tWETH (collateral token) | [`0x57822F33E2a807cF89223454E5761614262Eb18c`](https://sepolia.basescan.org/address/0x57822F33E2a807cF89223454E5761614262Eb18c) |
| Base Sepolia (84532) | Morpho Blue | [`0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`](https://sepolia.basescan.org/address/0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb) |
| Base Sepolia (84532) | Reactive callback proxy | [`0x476F44b11F5C942c58f4c8E3d0300E5710743585`](https://sepolia.basescan.org/address/0x476F44b11F5C942c58f4c8E3d0300E5710743585) |

tUSD on Base Sepolia and BackstopReactive on Lasna share an address because one deployer sent each at the same nonce on its own chain; they are two contracts on two chains. The Morpho market (tUSD / tWETH, 86% LLTV) is a real market on the live Morpho Blue deployment, id `0x9eed0785a5155b85f9fe766747c21edc6594d81dd4d247d12422ff57b45e289b`. BackstopReactive deployment tx on Lasna: [`0xcff487ed…b07da`](https://lasna.reactscan.net/tx/0xcff487edb27330eedd739d36fdf5c62f4cab2591d359c0d13bcc446b7b2b07da).

## What we learned building on Reactive Omni

1. **The callback proxy rewrites the first argument.** Reactive overwrites the first parameter of a callback with the address of the reactive contract that requested it, so the payload carries `address(0)` there and the vault's `liquidate(address sender, address borrower, uint256 originBlock)` guards itself twice: `onlyServiceProvider` for the proxy and `onlyCallbackSender(sender)` for the reactive contract. Checking only the proxy would let any reactive contract on the network trigger the vault. `test_rejectsForeignCallbackSender` covers both paths.
2. **Precompute the reactive address and whitelist it before it exists.** The vault on Base must trust the reactive contract, and the reactive contract must know the vault. `scripts/deploy.sh` reads the deployer's Lasna nonce, computes the address the reactive contract will take, passes it into the Base deployment, deploys on Lasna, and asserts the deployed address equals the one the vault already trusts.
3. **One Morpho singleton, one market: filter at subscription time.** Morpho Blue emits events for every market it hosts. Subscribing with the market id in topic 1 and wildcards on the rest keeps the Lasna contract's inbox to one market. `react()` still re-checks chain id, emitter and market id.
4. **A shadow ledger needs the quiet events too.** Borrower events alone drift. `AccrueInterest` feeds total borrow assets, and `Liquidate` carries bad-debt shares that must come off the borrower and the market totals. With both wired in, the fork test asserts equality with Morpho's storage after a day of interest and again after a bad-debt liquidation.
5. **At 200 ms blocks, report blocks, not seconds.** Base timestamps have 1 s resolution, so a 6-block loop reads 2 s (loop 3) while an 8-block loop reads 1 s (loop 2). The evidence table keeps both, and the site's replay runs at block count times 200 ms.
6. **Base Sepolia's public RPC caps `eth_getLogs` at 200 blocks.** A wider range returns `eth_getLogs is limited to a 200 range`. The live site's event feed pages the last 4,000 Base blocks in 20 windows of 200, while Lasna's RPC takes 29,000-block windows.

## Track

Every Second Counts.
