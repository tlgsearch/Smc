# Stronger CISD investigation and out-of-sample protocol

## Why the previous Test C underperformed

The first Phase 2 comparison used XAUUSD H1 OB -> M5 CISD over 2023-10-01 through 2026-12-15, fixed 0.01 lots, $10,000 starting balance, 1:1 target and the same capital guards.

The baseline (A) produced $430.55 net profit, 30 trades, 63.33% wins and PF 2.417. The original strong-CISD version (C; minimum 2 series candles and 0.10 OB-ATR extension) produced $2.65 net profit, 6 trades, 50% wins and PF 1.045. Its filter journal showed 33 confirmed setups: 6 accepted and 27 rejected.

The old rejection log had 20 entries under one combined reason:
- invalid CISD timeframe;
- no matching CISD record;
- CISD direction/time mismatch;
- series length below the configured minimum; or
- unavailable OB ATR.

The remaining 7 rejections were explicit failures of the 0.10 ATR extension. Because the old code combined those different cases, the historical log cannot truthfully tell us how many of those 20 were one-candle CISDs versus missing/mismatched metadata. This is why the new logging splits every condition and includes the observed series count and extension.

The old filter's minimum series length was 2. The detector treats a one-candle opposite-colour run as a valid CISD series, so the old minimum could reject valid one-candle confirmations rather than only weak confirmations. The new code retrieves the exact immutable `SConnCISDHit` snapshot by sequence/CISD identity and reports missing ID, identity, direction, timestamp, series length and ATR failures separately.

## Development and holdout split

The baseline confidence journal contains 33 confirmed setups:
- Development sample, 2023-10-01 through 2025-05-26: 23 setups.
- Holdout, 2025-05-27 through 2026-12-14: 10 setups.

For the 23 development setups, the confirmation-extension distribution was:
- 25th percentile: 0.060 ATR
- median: 0.163 ATR
- 75th percentile: 0.341 ATR

The new holdout begins on the broker's synchronized XAUUSD real-tick-history start date used in the preceding strict test. The prior strict test reported 99.896% minute-level tick coverage, with 559 missing minutes filled by MT5 generated ticks. This is high but not complete real-tick coverage.

## Predefined holdout variants

The holdout script does not optimise thresholds on the holdout dates. It compares:
- A: baseline, strong-CISD disabled.
- Original C: two series candles minimum, 0.10 ATR extension.
- C-025: one series candle minimum, 0.025 ATR extension.
- C-050: one series candle minimum, 0.050 ATR extension.
- C-075: one series candle minimum, 0.075 ATR extension.

Every pass uses the same XAUUSD H1/M5 pair, 0.01 lots, $10,000 deposit, 1:1 target, date range, model, spread data and capital guards. Each pass gets its own Phase 1 confidence and detailed-result journal. The report counts metadata, series-length and extension rejection reasons separately.

## Decision rule

The purpose of this holdout is to see whether the less restrictive settings retain a useful improvement without sacrificing too many entries. Do not adopt a candidate just because it has the highest return in a 10-trade holdout. Trade counts, profit factor, expectancy, drawdown, rejected-reason counts and the per-trade journal must be read together.

If no threshold demonstrates a convincing improvement with adequate trades and stable risk, keep the Phase 2 strong-CISD filter disabled. Any setting selected after looking at this holdout still requires a later, untouched forward period and demo validation. Historical Strategy Tester results are not a guarantee of future profitability.
