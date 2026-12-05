# Backstop demo script

Target length: under 2 minutes 50 seconds. Narration is generated with macOS say, voice Samantha. Each section is one slide and holds for its narration.

## 1 title
Backstop is a liquidator for Morpho Blue that needs no keeper. A reactive contract fires the liquidation the moment a loan goes bad.

## 2 problem
Morpho is a lending protocol. When collateral falls too far, someone must liquidate the loan. Morpho's docs say it plainly: anyone can liquidate, but no one has to. Small loans, loans where gas costs more than the reward, and loans already underwater stay open and keep growing. One production bot on Base watched two thousand seven hundred and one liquidations in a day and won none. Lenders have written off seven point seven million dollars of bad debt.

## 3 architecture
Morpho and its price oracle live on Base Sepolia. Every borrow, repayment and price update is an event. The reactive contract on Reactive Network subscribes to them. No server, no bot. On each new price it re-checks every borrower. If one is unhealthy, it sends a callback to the Backstop vault on Base. The vault liquidates, and its depositors keep the reward.

## 4 compute
The reactive contract does real work. It rebuilds every borrower's position from Morpho's own events, including interest, and runs Morpho's health check with Morpho's own rounding. It listens to seven event streams. It never asks twice while a liquidation is pending, and Morpho re-checks health on every call, so a healthy position can never be seized.

## 5 origin
Now the live run on Base Sepolia. Step one. The oracle price drops, in block sixty-seven million, eight hundred twenty-four thousand, and fifty. This is the origin transaction.

## 6 reactive
Step two. On Lasna, the reactive contract's react function runs on that very log, finds the borrower unhealthy, and requests a callback to the vault. Reactscan shows the request go from requested to relayed to confirmed, with the destination transaction.

## 7 callback
Step three. Three blocks later the callback lands on Base. The vault repays twenty-five thousand and twenty-six tUSD of debt and seizes nine point six seven five tWETH. The loan is liquidated.

## 8 latency
We ran ten loops. From price tick to liquidation took one point one seconds on average and two seconds at worst, five point four blocks on average. Ten out of ten loops liquidated.

## 9 tests
Six fork tests run against the real Morpho Blue. They prove the ledger matches Morpho exactly, a price crash triggers exactly one liquidation, underwater loans realize their bad debt, tiny loans are cleared, healthy loans are never seized, and a foreign caller is rejected.

## 10 close
Backstop. Keeperless liquidation in a few blocks, and the coverage Morpho's docs ask curators to run for themselves. The code, addresses and transaction hashes are in the repo.
