# Phase 2 — Entry Confirmation Filters

## Objective

Improve entry selection without changing the baseline signal-generation rules. Every new filter is independently switchable and defaults to **OFF**. With all six switches OFF, the existing strategy path remains unchanged.

The first controlled comparison follows the supplied Phase 2 matrix:

| Test | Configuration | Only changed setting |
|---|---|---|
| A | Existing strategy | All Phase 2 filters OFF |
| B | Existing + liquidity sweep | Require a recorded sweep |
| C | Existing + stronger CISD | Minimum confirmation extension and minimum series size |
| D | Existing + fresh OB | First retest only, within the configured OB age |
| E | Best combination from B–D | To be chosen only after A–D results are reviewed |

The comparison presets are in `presets/Phase2/`. They retain the same Gold H1 OB / M5 CISD strategy, lot size, target, capital guards and date window. The only intentional difference in B, C or D is its named new filter. E is deliberately not preconfigured: selecting a combination before seeing A–D results would defeat the experiment.

## Implemented filters

1. **Liquidity sweep:** require the confirmed CISD event to carry a real sweep timestamp.
2. **Stronger CISD:** require the associated CISD sequence record, matching direction and confirmation time, at least the configured number of series candles, and a close extension beyond the CISD level of at least the configured OB-ATR multiple.
3. **Fresh Order Block:** only the first retest; the OB must still be live, not mitigated/invalidated/expired, and no older than the configured number of OB-timeframe bars.
4. **Entry distance:** cap the executable ask (BUY) or bid (SELL) distance beyond the OB's proximal edge, measured in OB ATR. A quote through the far side is rejected. The quote is sampled once and reused for confidence scoring and the filter decision.
5. **ATR volatility:** compare the latest completed CISD-timeframe ATR with the mean of the preceding completed-bar ATR values. Entries outside the configured ratio range are rejected. Missing data fails closed while the filter is ON.
6. **Second timeframe:** compare the latest completed second-timeframe close with its EMA. The direction must agree with the CISD; the selected timeframe must be higher than the CISD timeframe. Missing/neutral data fails closed while the filter is ON.

All decisions use completed-bar information. The volatility and second-timeframe filters use closed bars only. Filtered signals remain in the confidence log and receive an explicit `[SMC-ENTRY-FILTER]` accepted/rejected journal message; rejected signals do not reach order execution.

## Initial parameter values

These are starting test parameters, not optimised or proven values:

- Strong CISD: 0.10 OB ATR extension; minimum 2 series candles.
- Fresh OB: maximum age 10 OB-timeframe bars; first retest only.
- Entry distance: 0.50 OB ATR beyond the proximal OB edge.
- Volatility: ATR ratio 0.50–2.00; 50 prior closed CISD-timeframe bars.
- Second timeframe: H4 EMA(50), disabled by default.

## Test method and interpretation

A–D must use the same XAUUSD symbol, H1/M5 timeframe pair, fixed 0.01 lot, 1:1 target, capital protection, tick model, spread/account assumptions and date range. Only the named filter changes between B, C and D. Compare net profit, trade count, win rate, profit factor, equity drawdown and expectancy; also review the Phase 1 detailed trade journal and filter rejection counts.

Do not select a filter on profit alone. Treat zero/very-low trade counts and small samples as inconclusive. If none of B–D improves the baseline robustly, keep A.

E must be constructed only after the A–D report identifies which individual filter(s) merit combination. Then rerun E on the exact same period and a separate high-quality real-tick window before promoting it. Do not turn on every filter by default.

## Safety and status

These are Strategy Tester simulations, not live or demo-forward execution. The presets retain capital protection and fixed 0.01 lots. No real order should be sent by the comparison runner. Live chart execution must remain disabled until historical validation and subsequent demo forward testing are complete.

Phase 2 implementation does not establish profitability. Filter usefulness remains unproven until the MT5 comparison workflow produces and the team reviews the results.
