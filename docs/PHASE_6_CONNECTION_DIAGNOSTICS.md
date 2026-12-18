# Phase 6 — HTF Order Block to LTF CISD connection diagnostics

## Objective

Measure whether the H1-to-M5 connection rejects opportunities because of the H1 trend gate, mitigation-stop rule, or single-retest rule. This is a diagnostic experiment, not approval to weaken the production strategy.

## Controlled variants

Four separate Strategy Tester runs are generated from the Phase 5 baseline preset:

| Run | Trend filter | Trend threshold | Mitigation stops CISD | Retest mode |
|---|---|---:|---|---|
| Baseline | ON | 2.5 ATR | ON | Single |
| A — Trend filter OFF | OFF | retained but inactive | ON | Single |
| B — Mitigation stop OFF | ON | 2.5 ATR | OFF | Single |
| C — Multi retest | ON | 2.5 ATR | ON | Multi |

Only the named strategy variable changes in each comparison. Each run receives separate confidence/result CSV names and a separate tester report. The tester uses XAUUSD, H1 as its chart timeframe for the H1 OB detector, internal M5 CISD, the same historical dates, the same tick model, USD 100,000 simulated deposit, fixed 0.01 lots and 1:1 target.

All unrelated strategy gates, capital guards and risk settings remain as defined by the Phase 5 baseline preset. No production preset or EA default is modified.

## Metrics

- Raw confirmed CISDs: unique connected CISD confirmations observed before the H1 trend gate.
- Trend-accepted CISDs: confirmed events allowed through the trend gate.
- Trend-rejected CISDs: confirmed events rejected by the trend gate.
- Eligible entries: connected confirmations that pass the trend gate and optional entry filters.
- Completed trades: MT5 Strategy Tester STAT_TRADES.
- Win rate and profit factor: MT5 Strategy Tester statistics.
- Equity drawdown and drawdown percentage: MT5 Strategy Tester equity statistics.
- Retests, ignored retests, invalidated sequences and expiries: connection-engine counters.

The additional rawCISD counter is incremented immediately after a unique confirmed CISD is found and before TrendOK() is evaluated. Existing trendAccepted and trendRejected counters then partition that flow.

## Running the comparison

On GitHub, open Actions → SMC Windows MT5 CI → Run workflow, select the branch containing this change, and enable “Run Phase 6 connection-gate diagnostic comparison”. The workflow uses the existing dedicated MetaQuotes DEMO credentials only for MT5 history access; Strategy Tester orders are simulated, and the EA demo-account guard remains mandatory outside the tester.

The equivalent main-branch commit trigger is the commit message tag [phase6-connection-diagnostics].

Artifacts are written under build/mt5/phase6-connection-diagnostics/, including generated presets, tester journals, reports, CSV/JSON summaries and copied confidence/result journals.

## Interpretation

Compare each one-variable run against the baseline. More CISDs or trades show increased opportunity flow, not necessarily improved strategy quality. Do not disable a protection merely because it increases trade count. Compare profit factor, win rate and equity drawdown together, review the individual trend/sequence rejection logs, and require separate out-of-sample and demo forward validation before considering a strategy change.

The 1:1 baseline, 0.01 fixed lot, daily 2%, weekly 4%, five-loss and 12% equity-stop protections remain unchanged. This experiment does not authorize live-account use.
