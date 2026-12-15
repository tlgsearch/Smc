# Phase 5 — Trade Management and Exit Optimisation

## Design and safety defaults

This phase extends the existing CSMCTradeEngine. It leaves Phase 2 risk controls, Phase 3 entry-quality checks and Phase 4 directional filters unchanged. New management behaviours are configurable. Fixed R:R remains the default; the new stop buffer, structure target, trailing stop and partial close are disabled by default. BUY and SELL remain enabled.

## Implemented controls

- Fixed risk-to-reward: InpTargetRR remains the fixed-target input and Strategy Tester optimisation parameter. Compare 0.75, 1.00, 1.25, 1.50, 2.00 and 3.00 on identical data and trading costs.
- Break-even: the existing InpBreakEven toggle remains the master switch. By default activation uses initial risk R at 1.0R. Set InpBreakEvenUseR=false to use the legacy fixed-points trigger. An optional point offset may lock profit beyond entry. Stop modifications only tighten and require broker confirmation.
- Stop placement: the structural stop remains at the far side of the Order Block. InpSLBufferATR adds an optional ATR buffer outside that edge. ATR is calculated from closed OB-timeframe bars only. Because the buffer is applied before risk sizing, the final stop distance is included in OrderCalcProfit sizing and the Phase 2 risk checks. A missing ATR series fails closed.
- Trailing: OFF by default. ATR mode trails at a multiple of closed-bar ATR. Swing mode trails behind the lowest/highest price over the requested number of closed OB-timeframe bars. Trailing starts after the configured initial R, only tightens, requires a minimum improvement step and respects broker stop/freeze distances.
- Structure exits: OFF by default. When enabled, the entry uses the nearest live opposing OB edge ahead of price, minus/plus an optional buffer. If no valid opposing OB is available, fixed R:R is retained. Existing ride mode continues to remove the fixed target and manage toward the nearest opposing block; optional trailing can also protect the ride.
- Opposite-block exit: the existing retested-opposite-OB exit still requires a newly confirmed opposite OB. Optional minimum holding bars and minimum open profit R can suppress exits that would otherwise occur too early. Both protections are OFF by default.
- Partial profit: OFF by default. At the configured R threshold the requested percentage is closed, rounded down to the broker's volume step, and the remaining volume must still meet the broker minimum. The engine sends a partial close only for hedging accounts; on netting accounts it records a skip.
- Position management continues for an existing position even if the EA entry switch is turned OFF. That switch controls new entries, not protection of an already-open trade.

## Risk accounting and audit

The original stop distance is retained for R calculations during an uninterrupted position lifecycle, so moving the stop or partially closing does not redefine the original 1R denominator. After an EA/terminal restart, the original risk can be reconstructed only if the current stop remains on the loss side of entry. If the stop had already moved to breakeven or profit, the original initial R is not recoverable from the live position alone; restart-spanning R statistics should therefore be treated separately.

The management audit is written to MQL5 Common Files as SMC_Management_Decisions.csv. It records successful or skipped partial exits, failed or confirmed stop modifications, and opposite-OB exit suppressions.

## Strategy Tester comparison plan

Keep symbol, timeframe pair, dates, deposit, spread/commission model and Phase 2–4 settings identical.

1. Baseline: fixed R:R 1.0, BE off, trailing off, structure TP off, partial close off, no added stop buffer.
2. R:R sweep: 0.75 / 1.00 / 1.25 / 1.50 / 2.00 / 3.00.
3. BE: off; 0.5R; 0.75R; 1.0R; 1.25R; legacy-points mode separately.
4. Stop buffer: 0 / 0.05 / 0.10 / 0.15 ATR.
5. Trailing: off; ATR 1.5 / 2.0 / 2.5; swing 5 / 10 / 20 closed bars, start at 1R and 1.5R separately.
6. Exits: fixed R:R vs opposite-OB structure target vs ride mode.
7. Opposite-OB retest: off/on; then test minimum hold bars and minimum profit R individually.
8. Partial close: off vs 25% / 50% / 75% at 1R and 1.5R, using a hedging test account.

For every run record BUY and SELL independently, trade count, win rate, profit factor, expectancy R, average winner/loser, max equity drawdown, average holding bars, BE/trailing modifications, partial closes and opposite-OB exits. Use chronological in-sample and out-of-sample segments and at least one walk-forward check. Do not select a setting based only on net profit or a single historical window.

## Validation status and release gate

This branch contains implementation and test instructions, not performance proof. MetaEditor compilation, built-in MQL self-tests, MT5 Strategy Tester matrix runs and demo-account validation have not been executed here. Before merge, compile on the target MetaEditor build; test BUY and SELL; inspect the management audit and order journal; exercise both hedging and netting account modes; and compare the fixed-target baseline against each new option independently. Do not enable new exit features in production until those checks are complete.
