# Phase 6 data files

- run_manifest_template.csv: one row per Strategy Tester run; pair baseline/improved runs with the same pair_id.
- test_matrix.csv: required symbol, period, walk-forward, sensitivity and broker replication runs.
- trade_results_template.csv: normalized closed-position schema. The Phase 6 EA ledger writes this schema to SMC_Results.csv; baseline reports must be normalized from their detailed deal exports.
- ohlc_bars_template.csv: optional OHLC export for volatility/trend regime labels.

Copy the manifest template to run_manifest.csv, create one trade result file per run, and fill all broker/cost/source fields. Never mark costs_verified=yes until the actual MT5 report and deal export have been checked.