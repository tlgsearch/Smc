# Phase 1 — Baseline Preservation and Test Reproduction

**Project:** PrimeSecure SMC MT5 Expert Advisor  
**Baseline capture date:** 15 December 2026  
**Phase status:** Baseline snapshot preserved; historical report documented; independent rerun and missing CSV evidence remain open.

## Objective

Establish a stable, traceable reference version of the Expert Advisor (EA) and its current Strategy Tester result before changing trading logic, risk controls, filters, entries or exits. Every later phase must be measured against this baseline.

## 1. Repository preservation

The original `main` branch was preserved without modifying its files.

| Item | Recorded value |
|---|---|
| Repository | [tlgsearch/Smc](https://github.com/tlgsearch/Smc) |
| Default branch at capture | `main` |
| Baseline commit | `af253a86bf40e6dab8a775e77ca46dafd0462fec` |
| Baseline snapshot branch | `baseline/pre-phase-1-2026-12-15` |
| Documentation work branch | `docs/phase-1-baseline` |
| Main EA source | `SMC_OrderBlock_EA.mq5` |
| Main EA source Git blob SHA | `9bcd1ecd7a76c13e92ebde6b2e53c2490ff388d6` |
| Main EA source size | 92,212 bytes |
| Source property version | `2.00` |
| Compiled binary | `SMC_OrderBlock_EA.ex5` |
| EX5 Git blob SHA | `53122126e1b7ee3fe966c1daa56c7572c01d1ed6` |
| EX5 file size | 476,956 bytes |
| Compile log Git blob SHA | `e593b1c29332828764d9860ea72dc99151db5fc1` |
| Compile log result | 0 errors, 0 warnings; code generated |

**Binary version limitation:** The source declares `#property version "2.00"`. The repository contains the EX5 binary and its Git blob identity, but the binary's embedded version/build metadata has not been independently inspected. The tester HTML does not record source or EX5 hashes. Therefore, the report-to-binary pairing is not yet proven. The controlled rerun in this phase must capture the exact source and EX5 identities used.

## 2. Existing Strategy Tester run — recorded facts

Original report: [ReportTester-117181979.html](baseline/ReportTester-117181979.html)

| Setting | Reported value |
|---|---|
| Expert | SMC_OrderBlock_EA |
| Terminal/server label | MetaQuotes-Demo (Build 6411) |
| Company | MetaQuotes Ltd. |
| Symbol | EURUSD |
| Period | H1 |
| Test dates | 1 January 2026 – 14 December 2026 |
| Initial deposit | USD 10,000.00 |
| Account currency | USD |
| Leverage | 1:100 |
| Bars | 5,897 |
| Ticks | 35,578,312 |
| History quality | 100% |
| Final balance | USD 9,986.31 |

The report does **not** state the tester's spread setting or tick/model mode. Those two settings must be captured from the Strategy Tester configuration when the run is repeated. No broker name beyond the MetaQuotes-Demo server/company information is asserted.

### Recorded performance

| Metric | Result |
|---|---:|
| Net profit | -USD 13.69 |
| Gross profit | USD 2.40 |
| Gross loss | -USD 16.09 |
| Profit factor | 0.15 |
| Expected payoff | -USD 1.96 |
| Total trades | 7 |
| Winning trades | 1 (14.29%) |
| Losing trades | 6 (85.71%) |
| BUY trades | 4 (0 wins; 0.00% win rate) |
| SELL trades | 3 (1 win; 33.33% win rate) |
| Maximum equity drawdown | USD 14.89 (0.15%) |

This is a seven-trade sample. It is not sufficient evidence to permanently disable BUYs, prefer SELLs, or claim a stable win rate.

## 3. BUY/SELL signal and execution evidence

The report records seven filled entry orders and their corresponding exit deals, for fourteen deals in total. Entry comments include the EA's OB and CISD identifiers:

- BUY entries: four filled orders — OB#83, OB#107, OB#117 and OB#124. All four closed at stop loss.
- SELL entries: three filled orders — OB#77, OB#149 and OB#150. OB#149 reached take profit; OB#77 and OB#150 closed at stop loss.

This confirms that both BUY and SELL orders were generated and filled in this historical test. It does not provide a count of rejected or filtered signals, and it does not replace a source-level log review.

The trade-by-trade reconstruction is in [TRADE_LEDGER_FROM_REPORT.csv](baseline/TRADE_LEDGER_FROM_REPORT.csv). It was extracted from the attached HTML report; it is not represented as a separate native MT5 export.

## 4. Exact input snapshot

All 118 EA input values displayed by the original report are archived in [MT5_TESTER_INPUTS.txt](baseline/MT5_TESTER_INPUTS.txt). Important execution and logging settings include:

- `InpEnableTrading=true`
- `InpLots=0.01`
- `InpRiskPercentMode=false`
- `InpTargetRR=1.0`
- `InpTrendFilter=true`
- `InpConfidenceLog=true`
- `InpConfidenceFile=SMC_Confidence.csv`
- `InpResultFile=SMC_Results.csv`
- `InpCapitalGuards=false`

The configuration shown in the historical report has trading enabled and capital guards disabled. It is a record of a historical tester run, **not a live-account safety preset**. Do not use it to start live trading.

The text snapshot preserves displayed values but is not a native MT5 `.set` file because the original preset file was not provided.

## 5. CSV and report evidence

| Artifact | Status |
|---|---|
| Original HTML tester report | Archived in this documentation branch |
| Complete displayed EA input list | Archived in `MT5_TESTER_INPUTS.txt` |
| Trade-by-trade ledger | Reconstructed into `TRADE_LEDGER_FROM_REPORT.csv` |
| `SMC_Confidence.csv` | Configured in the report, but the actual CSV file was not provided or located |
| `SMC_Results.csv` | Configured in the report, but the actual CSV file was not provided or located |
| Native MT5 `.set` file | Not provided |
| Tester spread and model/mode | Not stated in the report |
| Balance-graph PNG referenced by the HTML | Not supplied with the HTML attachment |

The confidence CSV must be exported from the same controlled MT5 rerun. The original report only establishes that `InpConfidenceLog=true` and the output filename is `SMC_Confidence.csv`; it does not contain the confidence-score rows.

## 6. Controlled reproduction procedure

Run this procedure in the same MT5 terminal where the original test was performed, or document every environment difference.

1. Open the EA from the preserved baseline commit/branch. Do not use a later modified source file.
2. Record the `.mq5` file identity and the `.ex5` file identity actually loaded by MT5. Compile the source in MetaEditor if needed; save the complete compile log and confirm 0 errors.
3. Open Strategy Tester and select `SMC_OrderBlock_EA`.
4. Set symbol `EURUSD`, period `H1`, interval `2026.01.01` to `2026.12.14`, initial deposit `USD 10,000`, and leverage `1:100`.
5. Restore the 118 values in `MT5_TESTER_INPUTS.txt`. Confirm the tester's spread and tick/model mode from the Strategy Tester UI and record them; do not guess.
6. Run the test and save the fresh HTML report, any graph image, the complete tester configuration or native `.set` file, and the Journal/Experts logs.
7. Confirm the run's trade count, BUY/SELL counts, entry comments, fills, exit reasons, profit/loss, swaps and final balance against this record. If the result differs, record the difference and investigate the data/model/spread/configuration before changing EA code.
8. Export `SMC_Confidence.csv` and `SMC_Results.csv` from the relevant tester files area. Record the exact file paths and attach both outputs to this repository's baseline evidence folder.

**Reproduction acceptance:** The rerun is considered reproduced only after the run has been performed in MT5 and the resulting report/settings/logs have been checked. The uploaded report is the historical reference; this documentation action does not itself execute MetaTrader Strategy Tester.

## 7. Phase 1 completion checklist

| Task | Status | Evidence / remaining action |
|---|---|---|
| Preserve current GitHub version | **Done** | Baseline branch pinned to original main commit |
| Record source and EX5 identities | **Partial** | Source property, Git blob SHAs and sizes captured; exact binary-to-test linkage still needs controlled rerun |
| Save tester report and configuration | **Partial** | HTML report and all displayed inputs archived; native `.set` file was not supplied |
| Record symbol, timeframe, broker/server, spread, dates and deposit | **Partial** | Symbol, period, server label, dates and deposit captured; spread and modelling mode missing |
| Reproduce seven-trade result | **Pending MT5 rerun** | Original seven-trade report is preserved; independent rerun not executed here |
| Confirm BUY and SELL generation/execution | **Report evidence captured** | Seven filled entries, four BUY and three SELL; Journal/source logs still needed for full signal-path diagnostics |
| Export trade history and confidence CSV | **Partial** | Trade ledger reconstructed; actual confidence and results CSV files still required |

## 8. Change control for later phases

No EA source, entry rules, exit rules, lot sizing, confidence scoring, trend filter or guard behaviour is changed in Phase 1. All such changes must be made after this baseline and on a separate implementation branch. Future test reports must state their code identity, tester configuration, environment and result metrics so improvements can be compared fairly.

## 9. Overall development roadmap

The project will proceed in this order:

1. **Phase 1 — Baseline Preservation and Test Reproduction:** preserve source/binary, capture tester configuration, trade history and confidence evidence.
2. **Phase 2 — Trade Execution and Risk Protection:** make position sizing fail safely, calculate risk accurately, round volumes down, validate broker retcodes and strengthen loss/exposure guards.
3. **Phase 3 — SMC Entry Decision Engine:** turn measured signal-quality evidence into configurable entry gates and explain each accepted/rejected signal.
4. **Phase 4 — Trend and Directional Filtering:** validate higher-timeframe alignment and ranging-market filters; compare BUY and SELL without prematurely excluding either.
5. **Phase 5 — Trade Management and Exit Optimisation:** test stop placement, target multiples, break-even, trailing, opposing-block exits and partial exits.
6. **Phase 6 — Backtesting and Strategy Validation:** use realistic costs, multiple market conditions, out-of-sample and walk-forward checks, plus parameter sensitivity analysis.
7. **Phase 7 — Demo Forward Testing:** run the approved candidate on a demo account and compare real-time execution with backtest expectations.
8. **Phase 8 — Monitoring, Recovery and Multi-Symbol Support:** add terminal/EA health, position reconciliation, account-wide risk controls and multi-symbol orchestration.
9. **Phase 9 — Production Release:** regression test, verify compiled artifacts and safe defaults, document deployment, tag a release and retain rollback material.

**Next gate:** Close the outstanding Phase 1 evidence items before starting Phase 2. Do not change the trading strategy to force a better result from the seven-trade sample.
