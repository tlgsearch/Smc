# Guards — capital protection

`Guards_Gold_Spread.set` now loads the standard Phase 2 protection stack: daily equity loss 2%,
weekly equity loss 4%, five consecutive losses, equity high-water stop 12%, spread 3% of R,
and volatility filtering off (0). Capital protection is enabled.

## Why only one

All six guards were measured on gold M15 blocks to M1 confirmation, at 0.50% equity risk per
trade, each guard alone before the stack, over three separate one-year windows.

| Guard | 2023-24 | 2024-25 | 2025-26 | 3-year | Worst DD |
| --- | --- | --- | --- | --- | --- |
| none | +752 | **−123** | +288 | 917 | 1089 |
| daily 2% | +752 | −123 | +288 | 917 | 1089 |
| weekly 4% | +752 | −123 | +288 | 917 | 1089 |
| equity 12% | +752 | −123 | +288 | 917 | 1089 |
| volatility 2.5× | +673 | −123 | +237 | 786 | 1089 |
| streak 5 | +568 | −150 | +306 | 724 | 998 |
| streak 3 | +410 | +18 | +487 | 915 | 944 |
| **spread 3% of R** | **+955** | **+21** | **+586** | **1562** | 984 |
| all five stacked | +737 | +246 | +604 | 1587 | 895 |

**The spread filter improved every year independently** — +203, +144, +298 — and it is the only
guard with support from a second, separate dataset: across 271 scored trades, spread as a share
of the stop had the strongest rank relation to outcome of any factor measured. Its refusals track
when it is needed: 40 trades in 2023-24 against 4 in 2025-26, matching how much wider the
broker's historical spread was in the earlier period.

**In the previous guard implementation, the daily, weekly and equity stops never fired once** in
27 runs across three years. That result was measured before Phase 2 changed daily and weekly
limits to use account equity against persisted day/week starting equity. It is historical evidence,
not a test of the new equity-based implementation.

**The streak filters cost more than they saved.** Streak 3 cut the best year from +752 to +410.
Both sit at or below no-guards over three years. The volatility filter was negative in every year
it fired.

## Verified

Loaded as shipped, nothing overridden but the date window:

| Window | Profit | Trades | PF | Refused |
| --- | --- | --- | --- | --- |
| 2023-24 | 955.18 | 115 | 1.254 | 40 |
| 2024-25 | 20.76 | 148 | 1.004 | 13 |
| 2025-26 | 586.26 | 141 | 1.122 | 4 |

## Phase 2 runtime behaviour

Daily and weekly loss protection now compare **current account equity** (including floating P/L)
with a saved baseline for the active broker server day/week. On first initialization during an
already-running period, the baseline is current equity at that time; it resets at the first tick
after the next period boundary. Once breached, new entries remain blocked until the next period
even if equity later recovers. The
five-loss streak pauses entries until the next server day. The 12% high-water stop latches a halt
and requests that this EA's chart-symbol/magic position be closed; failed close attempts remain
pending and are retried until the position is confirmed closed. State is stored separately by
account, magic number and chart symbol. The prior unscoped Global Variable keys are not imported
because they did not identify the account and could carry a halt across accounts. Each chart
instance therefore starts a new baseline on first upgrade initialization. To manually re-arm
after a high-water halt, press F3 in MT5, delete this EA instance's Global Variable entries ending
in `_halted` and `_peak`, then reinitialize the EA; the peak resets to current equity. Leave
period baselines and streak variables intact unless you intend to reset those controls too. The
spread guard reads the live ask/bid tick and refuses the entry when the spread exceeds 3% of the
entry-to-stop distance.

The 2023–2026 historical table above is from the previous implementation and does not validate
these changed behaviours. Re-run the guard breach, restart and failed-close cases in MT5 before
relying on them. These limits are safeguards, not guarantees against gaps, slippage, disconnection
or broker failure.

## Every other preset

All 39 shipped `.set` presets now carry the guard keys with `InpCapitalGuards=true` and the Phase 2
standard thresholds (the volatility filter remains off). The keys are written out explicitly so
a preset cannot silently inherit an old value from a previous Strategy Tester run. These preset
changes alter protection behaviour and must be included in Phase 2 regression testing.
