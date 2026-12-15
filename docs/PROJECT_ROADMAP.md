# PrimeSecure SMC EA — Development Roadmap

**Repository:** [tlgsearch/Smc](https://github.com/tlgsearch/Smc)  
**Plan owner:** PrimeSecure SMC EA project  
**Current workstream:** Phase 1 — Baseline Preservation and Test Reproduction

## Purpose

Develop the existing MetaTrader 5 Smart Money Concepts (SMC) Expert Advisor in controlled stages. The goal is to improve the reliability, safety, testability and operational readiness of the EA while keeping every change measurable against a preserved baseline.

This is not a promise of profitability. Historical test results are evidence to evaluate, not a guarantee of future trading performance.

## Delivery phases

### Phase 1 — Baseline Preservation and Test Reproduction
Preserve the current source and compiled EA, archive the original tester report and inputs, identify the environment, reconstruct the trade ledger, and collect confidence/results CSV evidence. No strategy code changes belong in this phase.

**Deliverable:** Traceable baseline package and a repeatable MT5 test procedure.  
**Status:** Baseline code snapshot and report archived; independent MT5 rerun and missing CSVs remain outstanding. See [Phase 1 baseline record](docs/PHASE_1_BASELINE.md).

### Phase 2 — Trade Execution and Risk Protection
Review position-size calculations, use account-currency profit calculations for risk sizing, prevent silent fixed-lot fallback when risk calculation fails, round volume down to broker steps, validate order result retcodes/deals, and improve margin and capital guard handling.

**Deliverable:** Execution layer that fails safely and records why an order was or was not accepted.

### Phase 3 — SMC Entry Decision Engine
Use the existing confidence components as measurable evidence, then add configurable entry thresholds. Validate order-block quality, displacement, FVG, CISD confirmation, retest/freshness, sweep evidence and signal expiry. Log accepted and rejected signals with explicit reasons.

**Deliverable:** Configurable, explainable signal-quality decision system.

### Phase 4 — Trend and Directional Filtering
Evaluate the existing trend filter across suitable lookbacks and thresholds. Test higher-timeframe alignment and range/chop detection. Compare BUY and SELL results independently while avoiding conclusions from very small samples.

**Deliverable:** Validated directional and market-regime filters with comparison reports.

### Phase 5 — Trade Management and Exit Optimisation
Evaluate risk/reward targets, stop placement, break-even, trailing, opposite-block exits, ride-trend behaviour and optional partial take-profit rules.

**Deliverable:** Exit-management settings supported by comparative tests.

### Phase 6 — Backtesting and Strategy Validation
Test baseline and candidate versions over multiple historical regimes using recorded spread, commission, swap and slippage assumptions. Include in-sample/out-of-sample testing, walk-forward analysis and parameter sensitivity checks. Report trade count, expectancy, profit factor, drawdown and BUY/SELL performance.

**Deliverable:** Validation report showing where the candidate performs and where it does not.

### Phase 7 — Demo Forward Testing
Run the approved candidate on a demo account. Monitor signal generation, actual fills, spread, slippage, stop/target placement, rejected orders and guard behaviour. Compare forward-test behaviour with the historical validation.

**Deliverable:** Documented demo test and operational sign-off.

### Phase 8 — Monitoring, Recovery and Multi-Symbol Support
Add terminal and EA health monitoring, recovery/reconciliation, account-wide exposure limits, portfolio risk controls, multi-symbol scheduling and useful alerts.

**Deliverable:** Operational monitoring and controlled multi-instrument management.

### Phase 9 — Production Release
Perform source review, clean compilation, regression checks, configuration/default review, documentation, deployment instructions, release tagging and rollback preparation.

**Deliverable:** Versioned production package with verified source and compiled artifact.

## Governance rules

- The original baseline branch remains unchanged.
- Each phase uses its own branch and reviewable change set.
- Do not mix risk-engine changes with signal-quality changes in the same test comparison.
- Every performance claim must identify its code version, symbol, timeframe, test dates, broker/server, spread, model, deposit, costs and trade count.
- A result from seven trades must not be treated as statistically reliable proof that a direction or filter should be removed.
- No candidate advances from backtesting directly to a funded/live account; demo forward testing and release checks are required.

## Current immediate action

Complete the Phase 1 controlled MT5 rerun and collect the original confidence/results CSVs. Only after that baseline package is complete should Phase 2 execution and risk changes begin.
