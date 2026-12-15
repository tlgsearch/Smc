# Phase 6 — Backtesting and Strategy Validation

## Purpose and release rule

Phase 6 is the mandatory evidence gate before live trading. It asks whether the complete Phase 2–5 EA has a repeatable advantage over the frozen original EA, after execution costs and on data that was not used to choose parameters.

**No Phase 6 performance result is asserted by this commit.** No MT5 terminal, broker history download, Strategy Tester run or tester report was available to execute the experiments here. The code in this phase records actual closed-position results and analyses imported tester output; it does not synthesize trade outcomes or run MT5 in the background.

The Phase 6 result must be one of:
- **NOT PASSED:** one or more core evidence gates failed.
- **CONDITIONAL:** core gates pass but the OHLC regime study or second-broker comparison is not available.
- **PASS — REVIEW REQUIRED:** all configured gates pass. This still requires manual review of original MT5 reports and an explicit operational risk approval; it is not an automatic live-trading authorization.

## Frozen comparison versions

Use exact source revisions; do not move these references after results are seen.

| Version | Frozen revision | Meaning |
|---|---|---|
| Original baseline | main at 0dc513d8b706751169245331f226aef2c0c67e0c | EA before the Phase 2–5 improvements |
| Improved | Phase 5 strategy at 5dbcb3b1a628156f96b6e2cfdde267bb941f6677 | Phase 2 execution/risk, Phase 3 entry quality, Phase 4 directional filtering and Phase 5 trade management |

The Phase 6 code adds richer result-ledger fields only. Keep the strategy logic and all other inputs frozen during the baseline comparison. Save the MetaEditor build number, source commit, EA file hash and preset file for every run. Compile both source revisions with the same MetaEditor build. Do not compare an old EX5 binary against a newly compiled MQ5.

## Test design

### Matched baseline versus improved EA

Run both versions on the same broker, account currency, symbol, timeframe pair, exact date range, starting deposit, leverage, execution model, spread model, commission schedule and execution-delay settings. A pair_id in the manifest identifies one matched baseline/improved comparison. If any test condition differs, create a different pair and explain why.

Use the original baseline defaults as shipped on main; use the frozen Phase 5 preset/settings for the improved EA. Do not retune one version while keeping the other fixed. A separate parameter-sensitivity set is required after the primary comparison.

### Symbols and gold isolation

XAUUSD is a dedicated analysis stream. Report its results independently before presenting pooled results from other assets. Do not let high trade counts in FX or indices hide a weak Gold result. Include both directions for every symbol and report BUY and SELL separately.

The initial cross-market list follows the existing research universe: XAUUSD, XAGUSD, AUDUSD, BRENT, CADJPY, EURCAD, EURUSD, GBPUSD, GER30, NZDUSD, UK100, US100, US2000, US30, US500, USDCAD, USDCHF, USDJPY and WTI. Map each broker's exact symbol suffix and contract specification in the manifest. If a symbol is unavailable, mark it unavailable rather than silently substituting a different instrument.

Use the same timeframe pair for the baseline and improved version of each symbol. H1→M5 is the primary cross-market comparison. XAUUSD should also be checked on H4→M15 and M15→M1 where the broker has sufficient history, as separate experiments rather than pooled with H1→M5.

### Historical periods and market conditions

Use the earliest common period for which both revisions have complete and comparable data. Freeze the boundaries before inspecting the results. Split chronologically:
1. In-sample: first 60% of the common history. Parameter selection is allowed only here.
2. Validation: next 20%. Use this to reject unstable choices; do not repeatedly retune against it.
3. Out-of-sample: final 20%. Keep this untouched until the configuration is frozen.

A full study should cover at least three calendar years. If broker history does not provide that depth, mark the test incomplete. Report each calendar year separately. For volatility/trend regimes, export OHLC bars and pass them to the analysis script with the --bars argument; it classifies trade-entry conditions from rolling 20-bar ATR-percentile and directional-efficiency-percentile bands. The regime labels are descriptive and must not be used to select a strategy on the final OOS segment.

### Costs and execution realism

Use **Every tick based on real ticks** where the broker provides sufficient history. Record whether spread is real-tick variable or fixed, the exact commission schedule, swap treatment, account currency and tester execution-delay setting. Run at least one adverse-cost sensitivity (for example a wider fixed spread and a non-zero execution delay) in addition to the broker's normal cost model.

The EA result ledger records gross deal profit, commission, swap, fees and net profit. The tester's entry and exit prices already reflect its spread/execution assumptions; do not subtract spread twice. The InpSlippage deviation parameter is not proof that the tester simulated slippage. Record the Strategy Tester execution-delay mode and setting separately. Verify commission and swap in the detailed deal export and tester report. A manifest row can only be marked costs_verified=yes after these checks.

### Walk-forward validation

Use rolling **12-month training / next 3-month test** windows, advancing by 3 months. Select settings on each training window only; apply the chosen values unchanged to the immediately following test window. Do not overlap OOS test windows. Require at least four completed folds; report the count, the fraction of positive improved expectancy windows and the fraction where improved beats baseline.

### Parameter sensitivity

Vary one parameter family at a time with all other settings fixed. Include at least:
- Entry quality: InpMinConfidenceScore 65 / 70 / 75 / 80 / 85.
- Trend: lookback 10 / 20 / 30 / 40 and ATR threshold 1.0 / 1.5 / 2.0 / 2.5, evaluated as a grid and reported by BUY/SELL.
- Fixed target: InpTargetRR 0.75 / 1.00 / 1.25 / 1.50 / 2.00 / 3.00.
- Break-even: OFF, 0.5R, 0.75R, 1.0R and 1.25R.
- Initial stop buffer: 0 / 0.05 / 0.10 / 0.15 ATR.
- Trailing: OFF, ATR 1.5 / 2.0 / 2.5, and swing 5 / 10 / 20 closed bars.
- Structure target versus fixed R:R and ride mode.
- Partial profit: OFF versus 25% / 50% / 75% at 1R and 1.5R, on a hedging account only.

Choose no setting from OOS. A narrow one-value spike surrounded by negative neighbours is a warning for overfitting. Require a neighbourhood/plateau, not merely the single highest result. Report the full grid, not only the winner.

### Broker robustness

Where possible, repeat the primary matched tests with a second broker using that broker's own symbol specifications and cost schedule. Never force the same number of points to represent the same economic spread across symbols/brokers; compare actual costs and R-normalized outcomes. Document unmatched contract size, tick value, minimum volume, leverage and commission differences.

## Metrics and reporting

The generated report includes per-run, matched-pair, symbol, calendar-year, BUY/SELL, walk-forward, parameter-sensitivity and broker summaries. The EA's original entry risk-money is the R denominator; net realized account-currency profit includes commission, swap and fees. Core metrics are:
- Trade count and win rate.
- Profit factor on original-risk R; money profit factor is retained as a separate diagnostic.
- Expectancy and total return in R.
- Net account-currency profit.
- Maximum drawdown in R, money and percent of starting equity.
- Maximum consecutive losses and average winner/loser R.
- Monthly block-bootstrap 95% expectancy interval and probability of positive expectancy, where sufficient monthly blocks exist.

Do not compare raw currency profit across different instruments with different contract sizes. Use R and percent drawdown for cross-market comparisons, and retain currency profit for broker/account reconciliation.

## Pre-registered screening gates

The script defaults are screening thresholds, not universal laws: at least 100 improved OOS trades in total, 50 XAUUSD OOS trades, 30 trades per direction, four walk-forward test folds, positive net-of-costs OOS expectancy, profit factor above 1.0, and improved expectancy above baseline in at least 60% of matched OOS pairs. A maximum acceptable OOS drawdown percentage must be supplied on the command line before the run is judged. If a threshold is unsuitable for the study, change it before running and preserve the changed threshold in the report metadata.

The script reports a second-broker comparison and OHLC regime analysis as additional evidence. If not available, the overall result is CONDITIONAL, not a full pass. No direction should be disabled solely because a small subgroup underperforms; first inspect sample size, uncertainty, different market regimes and out-of-sample consistency.

## Running the analysis

1. Compile and run the frozen original baseline and improved EA tests in MT5. Save each test's detailed report and exact tester settings.
2. The frozen original baseline does not have the Phase 2–5 per-position result ledger. For baseline runs only, use the Phase 6 diagnostic exporter without changing strategy rules:
   - Copy `research/phase6/SMC_Phase6_Ledger.mqh` beside the original `SMC_OrderBlock_EA.mq5`.
   - Add `#include "SMC_Phase6_Ledger.mqh"` with the other includes.
   - Add `input string InpPhase6LedgerFile = "SMC_Phase6_Baseline.csv";` in the inputs.
   - At the beginning of `OnDeinit`, before the other cleanup calls, add:
     `if(MQLInfoInteger(MQL_TESTER)) SMC_Phase6ExportTradeLedger(InpPhase6LedgerFile,InpMagic,g_obTF);`
   - This exporter only reads completed history deals; it does not change entry, stop, target, sizing or exit decisions. Record the instrumented baseline source hash in the manifest. Keep the underlying baseline strategy revision fixed.
   - Give every run a unique output filename. The exporter overwrites an existing file with the same name.
3. For improved Phase 2–5 runs, use a unique `InpResultFile` for each run and remove any prior file before starting. The enhanced ledger already includes direction, original stop risk and cost components.
4. Normalize each run to the column schema in `trade_results_template.csv`. The improved EA's result output already uses this schema; baseline exporter output uses the same header. If a broker posts commission/fees as separate non-position balance deals, reconcile those charges from the detailed MT5 report and deal export before setting `costs_verified=yes`. Do not invent unknown cost or risk values.
5. Add one row per tester run to `run_manifest_template.csv`. Each baseline/improved pair must share one `pair_id`; include the exact source commit, instrumented source hash, MetaEditor build and full tester/cost settings.
6. Run from the repository root:

   `python research/phase6_validation.py --manifest research/phase6/run_manifest.csv --out research/phase6/output --bars research/phase6/ohlc_bars.csv --max-oos-drawdown-pct 20`

   Replace 20 with the drawdown budget approved before testing. Omit `--bars` only when OHLC export is unavailable; the report will mark regime analysis unavailable.
7. Inspect `REPORT.md`, all generated CSVs, `validation_status.json` and the original MT5 reports. Resolve data warnings and rerun after correcting them.

## Existing research that must not be misrepresented

research/REPORT.md is retained as historical signal research. It uses resolved signal outcomes normalized to +1R/-1R at a fixed 1:1 target and notes that the R study did not model spread, slippage or commission. Its tester currency confirmation used a single broker and older settings; it is not a matched full Phase 2–5, cost-inclusive baseline/OOS validation. The existing research/meta.json records 7,874 signals while the report text says 7,878, so that dataset also needs reconciliation before reuse. Do not cite its historic expectancy or Gold win rate as Phase 6 proof.

## Release decision

Until the full matched tests, OOS holdout, walk-forward folds, sensitivity plateau, cost verification, directional samples and risk-budget review are complete, the SMC EA remains **NOT VALIDATED FOR LIVE TRADING**. A profitable single test or a high win rate is not sufficient.
