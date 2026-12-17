# Phase 5 — Implementation and automated test report

**Report date:** 17 December 2026  
**Repository:** `tlgsearch/Smc`  
**Pull request:** [#15 — Add Phase 5 demo-only forward validation infrastructure](https://github.com/tlgsearch/Smc/pull/15)  
**Source commit used for the verified build:** `d49db0b4f7e68376dfcc4d3e0afdd474daa2c074`

## Executive result

The Phase 5 implementation branch compiles successfully and its deterministic MT5 self-test suite passes. The paired DEMO presets, broker preflight, demo-only execution gate, capital-guard checks, state persistence changes, manual risk-reset controls, and forward-report tooling are in place.

**Phase 5 is not yet accepted for production release.** The actual broker contract fields and all broker-facing execution/recovery checks still require supervised testing on the user's two separate XAUUSD DEMO terminal instances. Continuous forward results have not yet been collected.

## Automated verification

| Check | Result | Evidence |
|---|---|---|
| Project source and preset validator | PASS | [Run 50028566436](https://github.com/tlgsearch/Smc/actions/runs/50028566436) |
| Python research scripts compile | PASS | Same Project CI run |
| Python unit tests | PASS — 12 tests | Same Project CI run |
| MetaTrader 5 toolchain verification | PASS | [Windows run 50028566568](https://github.com/tlgsearch/Smc/actions/runs/50028566568) |
| MetaEditor compile | PASS — 0 errors, 0 warnings | Same Windows run |
| Deterministic MT5 self-tests | PASS | Same Windows run |
| Compiled EA and test logs upload | PASS | Artifact `smc-mt5-build-84` |

### Deterministic MT5 test evidence

- Order Block suite: 99 checks passed, 0 failed.
- CISD suite: 42 checks passed, 0 failed.
- HTF H1 Order Block to M5 CISD connection suite: 35 checks passed, 0 failed.
- Control panel suite: 48 checks passed, 0 failed; visual layout checks are skipped in headless testing.
- Panel wiring suites: 3 and 10 checks passed.
- Configuration profile suite: 6 checks passed.
- Entry-filter suite: 16 checks passed.
- Phase 3 management calculations: passed.
- Result-journal calculations: passed.
- Market-closed retry policy: passed, including explicit non-retry checks for requote, price-changed, connection and timeout retcodes.
- Phase 4 confidence classification and optional gate: passed.
- Phase 5 daily 2%, weekly 4%, equity-based breach and consecutive-loss calculations: passed.

The deterministic runner used `InpEnableTrading=false`. It did not open market orders. The Strategy Tester executed its self-test fixture on XAUUSD H1; this is not a broker demo forward-trading session.

## Build artifact

**Artifact:** `smc-mt5-build-84`  
**Artifact size:** 548,812 bytes  
**Files uploaded:** 4  
**Artifact ID:** `17102948360`  
**Expires:** 31 December 2026  
**Download:** https://github.com/tlgsearch/Smc/actions/runs/50028566568/artifacts/17102948360

## Scope status

| Phase item | Implementation status | Remaining evidence |
|---|---|---|
| 5.1 Demo infrastructure | Paired presets and demo-only guard are implemented. Broker preflight logs exact symbol and contract values. | Load each preset on its own matching DEMO account and save both `[SMC-PREFLIGHT]` records. Confirm the broker's actual XAUUSD symbol, digits, point/tick size/value, volume min/max/step, stop/freeze levels and spread. |
| 5.2 Execution reliability | Existing fill/modify/close result checks, duplicate exposure checks and pending-order reconciliation retained. Retry policy is bounded to market-closed responses. Open-position state flushes to disk. | Manually test market placement, modification, close, requote, rejection, connectivity loss/recovery and terminal restart against the actual broker. |
| 5.3 Risk protection | Deterministic daily/weekly/equity/streak tests pass. Separate confirmed daily, weekly and equity high-water reset controls are exposed in the demo panel. | Verify each protective trigger and reset on a dedicated DEMO account without reducing configured limits. Confirm the other locks remain in force after any single reset. |
| 5.4 Baseline vs comparison | Matched 1:1 and 1.25:1 presets are created and statically verified. | Collect matched demo trades before comparing trade frequency, net profit, drawdown, spread and execution. |
| 5.5 Monitoring/logging | Confidence and trade journals, Experts diagnostics, broker retcodes and daily/weekly report generator are available. | Collect both lanes' result CSVs and Experts logs; capture account-equity drawdown and disconnected time separately. |
| 5.6 Extended demo | Procedure documented for two persistent terminal instances. | Not started. Run across multiple market sessions and gather a sufficiently large sample. |
| 5.7 Acceptance/release | Compiled build and automated test report produced. PR remains draft. | Review manual demo evidence, fix any broker-specific defects, then approve/tag the release. |

## Comparison preset identity

Both presets use fixed 0.01 lots, matching entry/filter settings, H1 Order Blocks to M5 CISD, the same daily 2%, weekly 4%, five-loss and 12% equity-stop settings, and the visible risk-control panel.

- Baseline: 1:1 target, Magic Number `2026121705`, separate baseline confidence/results files.
- Candidate: 1.25:1 target, Magic Number `2026121706`, separate comparison confidence/results files.

The automated configuration test verifies that the only value differences are target RR, Magic Number, configuration profile and the two lane-specific journal filenames. The EA's normal target default remains 1:1.

## Runs intentionally not counted as Phase 5 forward evidence

In the Windows workflow for this PR, the full XAUUSD historical trading test, Phase 2 A–D historical comparison and stronger-CISD holdout were skipped. No historical-performance conclusion is drawn from this Phase 5 build run.

No actual broker demo session has been started by these GitHub workflows. GitHub Actions is used for compilation and finite test runs, not as a persistent 24/7 MT5 terminal. Production release remains blocked until the manual DEMO acceptance evidence above is reviewed.
