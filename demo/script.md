# Backstop demo script

Track: Every Second Counts. Narration, one breath group per line. Paragraph breaks mark the longer pauses. Scenes in order: problem with its cited incident, solution, key features, live on-chain proof (origin transaction, Lasna reactive transaction, callback transaction, measured latency), close.

Anyone can liquidate a bad loan. No one has to.
That sentence comes from Morpho's own documentation.

On Morpho, a loan goes bad when its collateral falls too far.
Someone must close it, and nobody is on duty.
One production bot on Base watched two thousand seven hundred and one liquidations in a single day.
It won none of them.
Morpho's own data shows seven million seven hundred thousand dollars of bad debt, already written off.
Lenders pay for a race that nobody wins.

Backstop ends the race.
It is a vault that liquidates by itself. No bot, no server, no keeper.
A reactive contract on Reactive Network does the watching.
It reads every borrow, repayment and price update straight from Morpho's events.
On every new price, it re-runs Morpho's own health check on every borrower.
The moment one fails, it calls the vault on Base.
The vault repays the debt, and the depositors keep the reward.

Three details matter.
It rebuilds each position itself, interest included, and matches Morpho to the last digit.
It never asks twice while a liquidation is on its way.
And Morpho re-checks health on every call, so a healthy loan can never be seized.
Tiny loans and loans already underwater are covered too.

Now, the live run.
The oracle price drops. That is the origin transaction, on Base Sepolia.
On Lasna, the reactive contract reads that very event, finds the borrower unhealthy, and requests the callback.
Three blocks later, the vault liquidates.
It repays twenty-five thousand and twenty-six dollars of debt, and seizes nine point six seven five tokens of collateral.
From price drop to liquidation, one second.

We ran it ten times. Ten out of ten were liquidated.
The average was one point one seconds. The slowest was two.

Backstop.
Liquidation that never waits for a keeper.
