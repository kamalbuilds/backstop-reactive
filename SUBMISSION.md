# Backstop: DoraHacks submission text

## Project name
Backstop

## One-line vision
A keeperless Morpho Blue liquidator: a reactive contract re-runs Morpho's health check on every price tick and calls a pooled vault to liquidate in about a second.

## Track
Every Second Counts

## Description
### Problem

Morpho Blue liquidations are permissionless, so nobody owns them. Morpho's own curator docs say "Anyone can liquidate an unhealthy position, but no one has to", and recommend running your own bots to force the realization of bad debt, even on dust positions. The field shows the gap: a 24-hour production post-mortem of a Morpho liquidation bot on Base logged 2,701 liquidations and 0 wins, with 89.52% of them liquidated before the bot entered the race. Morpho's API shows $7.70M of bad debt already written off and 58 stuck markets of 275.

### What Backstop does

Backstop is a keeperless liquidator. There is no bot, no server and no keeper to fund. A reactive contract on Reactive Lasna subscribes to seven event streams on Base Sepolia: six from one Morpho Blue market (SupplyCollateral, WithdrawCollateral, Borrow, Repay, Liquidate, AccrueInterest) and the oracle's PriceSet. From those events it rebuilds every borrower's position, including accrued interest, and re-runs Morpho's own health check, with Morpho's rounding and virtual shares, on every oracle price tick. When a position fails the check, the reactive contract requests a callback to BackstopVault on Base Sepolia, which repays the debt and seizes the collateral. Lenders deposit the loan token into the vault; the seized collateral and the liquidation incentive stay in the pool and are shared pro rata.

It also covers what bots skip. Dust positions are cleared. Underwater positions, where no profitable liquidation exists, have all collateral seized so Morpho realizes the bad debt instead of letting paper interest compound.

### Why the reactive contract is the product

The reactive contract does the work: it is the position ledger, the health engine and the trigger. It deduplicates requests while one is in flight (20-block window), follows a liquidation that leaves debt behind through to the remainder, and scans up to 64 borrowers per price tick. The vault accepts calls only from the Reactive callback proxy relaying this reactive contract, and Morpho re-checks health on every liquidation, so a healthy position can never be seized.

### Evidence

Ten live loops on Base Sepolia and Lasna: the oracle price drops, react() runs on Lasna, the vault liquidates. Price tick to liquidation: mean 1.1 s, max 2 s, mean 5.4 blocks of 200 ms, 10 of 10 liquidated. Every origin, reactive and callback transaction hash is in the README and evidence/loops.csv. Six Foundry fork tests on the real Morpho Blue deployment prove the ledger matches Morpho exactly, a crash triggers exactly one liquidation, underwater loans realize bad debt, dust is cleared, healthy loans are never seized and foreign callers are rejected.

## GitHub
https://github.com/kamalbuilds/backstop-reactive

## Demo video
https://github.com/kamalbuilds/backstop-reactive/blob/master/demo/demo.mp4 (2 min 45 s)

## Deployed addresses
| Chain | Contract | Address |
|---|---|---|
| Reactive Lasna | BackstopReactive | [0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd](https://lasna.reactscan.net/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia | BackstopVault | [0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532](https://sepolia.basescan.org/address/0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532) |
| Base Sepolia | PushOracle | [0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e](https://sepolia.basescan.org/address/0xFE86477c5dD6E8d1C5eA86D61f693A48eA3c6E8e) |
| Base Sepolia | tUSD | [0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd](https://sepolia.basescan.org/address/0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd) |
| Base Sepolia | tWETH | [0x57822F33E2a807cF89223454E5761614262Eb18c](https://sepolia.basescan.org/address/0x57822F33E2a807cF89223454E5761614262Eb18c) |
| Base Sepolia | Morpho Blue | [0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb](https://sepolia.basescan.org/address/0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb) |

tUSD on Base Sepolia and BackstopReactive on Lasna share an address because one deployer sent each at the same nonce on its own chain.

## Full-loop transactions (origin event, reactive transaction, callback)
- Loop 1: price tick [Base 67824050](https://sepolia.basescan.org/tx/0x8ce4ba0f7fc393a7e3408b7fd5dc725afd02fd0d91a09c16ddb2b1988a46ec4f), then reactive tx on Lasna [0xa362e8554e04e3fa60863271ef801d75626ab858bd67f4578dab73f32485b8e4](https://lasna.reactscan.net/tx/0xa362e8554e04e3fa60863271ef801d75626ab858bd67f4578dab73f32485b8e4), then liquidation [Base 67824053](https://sepolia.basescan.org/tx/0x721bbc554501d00fe0a39f60cffb8e7de607ce4b1818c8258cdc75c60686f0cd) (3 blocks, 1 s)
  - origin: `0x8ce4ba0f7fc393a7e3408b7fd5dc725afd02fd0d91a09c16ddb2b1988a46ec4f`
  - reactive: `0xa362e8554e04e3fa60863271ef801d75626ab858bd67f4578dab73f32485b8e4`
  - callback: `0x721bbc554501d00fe0a39f60cffb8e7de607ce4b1818c8258cdc75c60686f0cd`
- Loop 5: price tick [Base 67824419](https://sepolia.basescan.org/tx/0x5a88320619b3d52b8eb2f7cb58e3c86daff5d797c3bc33d96b6b722eafe39b58), then reactive tx on Lasna [0xc2ced4f0e7dcf09cf05982b8648ef7e7cfe337c3040a2b023ef521bfe140672c](https://lasna.reactscan.net/tx/0xc2ced4f0e7dcf09cf05982b8648ef7e7cfe337c3040a2b023ef521bfe140672c), then liquidation [Base 67824423](https://sepolia.basescan.org/tx/0x31d6b3e848a22dcfb723d8232be0540bde672de1db6018dea5bb28640f3f0e9f) (4 blocks, 1 s)
  - origin: `0x5a88320619b3d52b8eb2f7cb58e3c86daff5d797c3bc33d96b6b722eafe39b58`
  - reactive: `0xc2ced4f0e7dcf09cf05982b8648ef7e7cfe337c3040a2b023ef521bfe140672c`
  - callback: `0x31d6b3e848a22dcfb723d8232be0540bde672de1db6018dea5bb28640f3f0e9f`
- Loop 10: price tick [Base 67824871](https://sepolia.basescan.org/tx/0x090720e22faf26c04fe39a542a4f969bcfb7a42e5e441ed4bc4d03c4caa2fc12), then reactive tx on Lasna [0xd75a6d967d172fb83a018c7ffe26c701a7fae59d51ccba031682c35a29387de2](https://lasna.reactscan.net/tx/0xd75a6d967d172fb83a018c7ffe26c701a7fae59d51ccba031682c35a29387de2), then liquidation [Base 67824876](https://sepolia.basescan.org/tx/0x5847dd14f740be82db83bf719e4018c360b27d8c1d0c22e1d86e434cdbf3214d) (5 blocks, 1 s)
  - origin: `0x090720e22faf26c04fe39a542a4f969bcfb7a42e5e441ed4bc4d03c4caa2fc12`
  - reactive: `0xd75a6d967d172fb83a018c7ffe26c701a7fae59d51ccba031682c35a29387de2`
  - callback: `0x5847dd14f740be82db83bf719e4018c360b27d8c1d0c22e1d86e434cdbf3214d`
- Also: Lasna deployment tx [`0xcff487edb27330eedd739d36fdf5c62f4cab2591d359c0d13bcc446b7b2b07da`](https://lasna.reactscan.net/tx/0xcff487edb27330eedd739d36fdf5c62f4cab2591d359c0d13bcc446b7b2b07da)
- All 10 loops: https://github.com/kamalbuilds/backstop-reactive#evidence-the-full-loop-origin-event-to-callback

## Tags
Reactive Network, Morpho Blue, DeFi, Liquidations, Lending, Base, Automation, Event-driven, Keeperless
