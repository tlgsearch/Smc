# Phase 4 — Trend and Directional Filtering

**Branch:** `feature/phase-4-trend-direction-filtering`  
**Base:** `feature/phase-3-entry-quality-engine`  
**Status:** Source and preset changes committed; MetaEditor compilation and MT5 Strategy Tester / demo validation remain outstanding.

## 1. Existing trend filter review

The existing trend filter is not hardcoded to H1. It uses the selected Order Block timeframe (for example H1, H4 or M15). At the CISD confirmation timestamp it selects the most recent OB-timeframe candle that had already closed. It then calculates:

\[
\mathrm{TrendScore}=
\frac{\mathrm{Close}_{t}-\mathrm{Close}_{t-L}}{\mathrm{ATR}_{P}}
\]

where (L) is `InpTrendBars` and (P) is the independently configurable `InpTrendATRPeriod`. ATR is the simple average of true range over the selected period. The candidate passes the original filter only when the absolute score meets `InpTrendATRMult` and the sign agrees with the candidate direction.

The existing baseline remains ON by default. The familiar preset lookback and threshold values are preserved; they are not replaced by one universal H1 setting.

## 2. Phase 4 controls

| Control | Default | Function |
|---|---:|---|
| Existing OB-timeframe trend filter | ON | Require the baseline OB-timeframe trend direction and ATR magnitude. |
| OB trend lookback | 20 bars | Number of selected OB-timeframe close-to-close intervals. Existing preset values are retained. |
| OB trend ATR threshold | 2.5 ATR | Existing baseline default; individual presets may retain their own threshold. |
| OB trend ATR period | 14 | Independent ATR period for the baseline trend score. |
| Directional efficiency / choppiness filter | OFF | Reject paths with low directional efficiency. |
| Minimum directional efficiency | 0.25 | Applied only when the efficiency filter is enabled. |
| Higher-timeframe confirmation | OFF | Require a second directional trend on a timeframe above the OB timeframe. |
| Higher-timeframe selection | Automatic | Defaults to the next higher timeframe (e.g. H1 OB → H4 confirmation; H4 OB → D1 confirmation). |
| Higher-timeframe lookback | 12 bars | Number of closed higher-timeframe close-to-close intervals. |
| Higher-timeframe ATR period | 14 | Simple-average true-range period for the higher-timeframe score. |
| Higher-timeframe minimum move | 1.0 ATR | Required magnitude and direction when higher-timeframe confirmation is enabled. |
| Market-structure alignment | OFF | Require the latest confirmed OB-timeframe BOS direction known at the CISD confirmation timestamp to agree. |
| Direction test mode | BOTH | Allows BUY and SELL. BUY-only and SELL-only are separate Strategy Tester modes. |
| Direction decision logging | ON | Appends accepted and rejected candidates to `SMC_Trend_Decisions.csv` in MT5 Common Files. |

## 3. Ranging / choppy market detection

The optional choppiness filter uses a directional-efficiency ratio over the configured OB-timeframe lookback:

\[
\mathrm{EfficiencyRatio}=
\frac{|\mathrm{Close}_{t}-\mathrm{Close}_{t-L}|}
{\sum_{i=t-L+1}^{t}|\mathrm{Close}_{i}-\mathrm{Close}_{i-1}|}
\]

The ratio is bounded between 0 and 1. Values near 0 indicate a lot of back-and-forth movement relative to net progress; values near 1 indicate a more directional path. With the filter enabled, the candidate must meet `InpTrendMinEfficiency`. This is a simple price-path filter, not a complete market-regime classifier. It does not use future candles.

## 4. Higher-timeframe confirmation

When enabled, the connector loads and stores a separate higher-timeframe candle series. It selects the latest higher-timeframe candle whose close was available by the CISD confirmation timestamp. The higher-timeframe score uses its own lookback, ATR period and minimum ATR threshold. A BUY requires a positive qualifying score; a SELL requires a negative qualifying score.

The live pipeline feeds newly closed higher-timeframe bars before processing later CISD confirmations. The historical scan preloads the higher-timeframe series before replaying CISD events. Missing higher-timeframe history blocks the decision rather than silently bypassing an enabled filter.

## 5. Market-structure alignment

The OB detector now retains a time-indexed record of confirmed BOS directions. At a CISD confirmation, the structure filter selects the most recent BOS whose timestamp is not later than the confirmation. A BUY needs the latest known structure direction to be bullish; a SELL needs it bearish. No BOS yet, or a conflicting BOS, rejects the candidate when this optional filter is enabled. Later BOS events cannot rewrite earlier decisions.

## 6. Independent BUY / SELL test modes

`InpTestDirectionMode` has three values:

| Value | Mode | Behaviour |
|---:|---|---|
| 0 | BOTH | Allow BUY and SELL candidates. Default. |
| 1 | BUY only | Reject SELL candidates for an isolated test run. |
| 2 | SELL only | Reject BUY candidates for an isolated test run. |

These modes make directional comparisons repeatable in Strategy Tester. The EA only applies a non-BOTH value while `MQL_TESTER` is active; outside Strategy Tester the live connection forces BOTH directions. The modes do not infer that one side is inherently better and do not automatically disable BUY or SELL in normal operation.

## 7. Comparison and parameter-testing plan

Use the same symbol, timeframe pair, date range, deposit, leverage, spread/commission assumptions, execution model and Phase 3 quality settings for every comparison. Record the exact input preset and date window with each result.

**Baseline comparisons:** run the existing OB trend filter OFF and ON while all Phase 4 optional filters are OFF. Keep BOTH directions enabled. This estimates the effect of the existing directional filter without bundling the new gates.

**Lookback / ATR screening:** the built-in self-test evaluates a grid using lookbacks of 10, 20, 30 and 40 OB-timeframe bars and thresholds of 1.0, 1.5, 2.0 and 2.5 ATR. It prints accepted BUY and SELL candidate counts from the same unfiltered confirmed-CISD sample. Use this to see how much each setting reduces signals; it is not a profitability ranking.

**BUY versus SELL:** run BOTH, BUY-only and SELL-only with all other settings held constant. Compare trade count, net result, profit factor, expectancy in R, maximum drawdown and longest losing streak. Use a minimum sample size appropriate to the instrument and include separate out-of-sample date periods.

**Add one filter at a time:** after baseline comparisons, enable efficiency/choppiness alone, higher-timeframe confirmation alone, and structure alignment alone. Only after each standalone effect is measured should combinations be tested. Do not attribute a combined result to one particular filter.

The seven-trade report (four losing BUY trades) is far too small to justify disabling BUY. Keep `InpTestDirectionMode=BOTH` by default. Any production direction restriction must be supported by substantially more trades and independent out-of-sample evidence.

## 8. Decision audit

When logging is enabled, `SMC_Trend_Decisions.csv` records the CISD confirmation time, symbol, OB ID, CISD ID, direction, `TREND_ACCEPT` / `TREND_REJECT`, rejection reason, OB-timeframe trend score, efficiency, higher-timeframe score, structure direction, selected direction mode and which filters were enabled. A trend acceptance only means the directional stage passed; Phase 3 quality checks and Phase 2 risk/execution protections still apply.

## 9. Validation checklist

| Test | Expected result |
|---|---|
| Baseline trend filter OFF | No OB-trend direction / ATR rejection. |
| Baseline trend filter ON | Every accepted candidate has a qualifying OB-timeframe score with matching sign. |
| Lookback / ATR grid | Self-test prints counts by BUY and SELL for all 16 combinations. |
| BUY-only mode | No SELL confirmation passes the direction gate. |
| SELL-only mode | No BUY confirmation passes the direction gate. |
| BOTH mode | Both directions remain eligible. |
| Efficiency filter ON | No accepted candidate is below the configured efficiency threshold. |
| Higher-timeframe filter ON | No accepted candidate has missing, weak or opposite higher-timeframe confirmation. |
| Higher-TF history unavailable | The scan waits / decision is blocked; it does not silently bypass the enabled filter. |
| Structure filter ON | Every accepted candidate has a known BOS direction matching its trade direction. |
| Decision logging | Accepted and rejected candidates are recorded with the filter state and rejection reason. |
| Historical replay vs live processing | Connection self-test still reports identical event/sequence results with the same data. |

**Release gate:** Phase 4 source and preset changes are committed, but the MQL self-tests have not been run in MetaEditor, and no MetaEditor compile, MT5 Strategy Tester regression or demo execution run has been completed in this environment. Compile first, execute the built-in self-tests, then run the baseline / variant / directional comparisons. Do not use this branch for live trading until those checks pass.
