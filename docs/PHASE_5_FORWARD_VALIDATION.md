# Phase 5 — Demo forward validation and release readiness

## Scope and current implementation

Phase 5 preserves the existing strategy defaults (1:1 target, strong-CISD filter OFF, confidence minimum-score gate OFF, and optional Phase 3 management disabled). The work adds a demo-only execution guard, broker contract preflight output, more durable persisted state, deterministic guard self-tests, paired 1:1 / 1.25:1 demo presets, and a journal comparison/reporting tool.

The EA prints a `[SMC-PREFLIGHT]` record at startup containing the exact broker server and chart symbol, account mode/currency/leverage/equity, symbol digits and point, tick size/value, volume min/max/step, requested fixed lot, stop/freeze levels, trade and filling modes, and current spread. The preset requires a DEMO account. Strategy Tester runs are exempt because tester orders are simulated; on a normal terminal session, order execution is blocked unless MT5 reports a DEMO account. Execution is also blocked if the broker's fixed-lot constraints cannot represent the configured volume exactly.

## 5.1 Demo testing infrastructure

Use two dedicated MT5 DEMO accounts with the same broker/server, account currency, account type, starting balance and leverage. Use two separate MT5 terminal data directories/instances, one lane per account. Do not run both lanes on the same account; shared margin/equity and overlapping exposure invalidate a paired comparison.

Use the same broker's exact XAUUSD instrument in both terminals. It may be named `XAUUSD` or include a broker suffix. Attach the EA to the H1 chart for that exact instrument, so the configured H1 Order Blocks -> M5 CISD timeframe pair is used. Inspect the `[SMC-PREFLIGHT]` lines in each terminal's Experts log and record the values before enabling Algo Trading. Do not proceed if the two symbol names, digits, tick size/value, volume min/max/step, stop level or currency differ materially. The EA refuses an incompatible fixed-lot configuration rather than rounding the requested lot up.

Presets:

- `presets/Phase5/RR_Forward_Baseline_1R.set`: Magic Number `2026121705`, fixed 0.01 lots, 1:1 target.
- `presets/Phase5/RR_Forward_Comparison_125R.set`: Magic Number `2026121706`, fixed 0.01 lots, 1.25:1 target.

They use separate result and confidence CSV names. Automated configuration tests verify that the two presets are identical apart from target RR, Magic Number, profile name and their separate journal filenames. Both presets require DEMO mode. Do not use real-account credentials.

## 5.2 Execution reliability

The execution engine confirms filled orders from broker retcodes and deal/volume data, recognises active orders as exposure, and blocks another setup while a position or order for the same symbol/Magic Number exists. A broker `PLACED` response is reconciled against active orders and order/deal history before it is considered filled. Position state includes the position identifier, entry, initial SL/TP, risk, volume and partial-close state; this branch flushes those Global Variables after writes/deletes to improve crash/restart durability.

The only automatic entry retry is for a market-closed response. It is limited to five attempts, 30 seconds apart, and expires with the originating CISD signal. Requotes, price changes, broker rejections and connection/timeouts are not blindly resent: an uncertain order outcome must be reconciled first to avoid duplicate exposure. The terminal Journal/Experts logs record the broker retcode and description. On demo, verify a rejected request does not open a second position; for a connection interruption, reconnect and confirm open positions/orders are reconciled before enabling trading again.

Manual demo evidence is still required for order placement, stop modification, close/partial close, broker-specific requotes/rejections, disconnect/reconnect and terminal restart. CI compilation and Strategy Tester tests do not prove broker execution on the user's account.

## 5.3 Risk protection validation

The configured demo presets enable the existing protections:

| Control | Setting | Expected behaviour |
|---|---:|---|
| Daily equity loss | 2% | Block new entries for the broker server day; floating loss counts |
| Weekly equity loss | 4% | Block new entries for the broker server week; floating loss counts |
| Consecutive losses | 5 | Block new entries until the next broker server day; a win or breakeven resets the streak |
| Equity high-water stop | 12% | Latch a halt and request closure of this EA's position on this symbol/Magic Number |

The deterministic EA self-tests cover the 2% and 4% thresholds, equity-based breach calculation, consecutive-loss threshold and daily reset timing. They do not create risky broker orders or simulate an actual terminal restart. On demo, confirm the guard log and panel state when a controlled test account reaches each threshold. Confirm daily and weekly reset separately using the panel's manual reset actions; these actions rebase only the selected period and do not clear the independent high-water halt. Never weaken guard settings to manufacture a test with meaningful account funds. Use a dedicated low-balance demo account or a controlled Strategy Tester scenario for destructive trigger checks.

Persisted guard baselines and latches are keyed by account, Magic Number and symbol. The two forward lanes therefore have separate guard ledgers. Each guard state change is now followed by `GlobalVariablesFlush()`.

## 5.4 Baseline versus comparison

The comparison isolates target RR: 1:1 baseline versus 1.25:1 candidate. Fixed 0.01 lots, H1/M5 structure, filters, risk guards, build, broker, server, account currency, balance and leverage must be matched. Each lane has its own Magic Number, terminal and CSV files. Do not change the baseline defaults or the candidate inputs during the run.

## 5.5 Market monitoring and logging

The confidence journal captures setup-level confidence and market context. The trade journal captures filled trades, entry spread, volume, risk estimate, result after costs, exit reason and MAE/MFE. The Experts/Journal logs capture accepted/rejected setup reasons, broker retcodes, confirmed fills, guard blocks and execution diagnostics. Keep both terminals' journals and CSV files, and record disconnects, Algo Trading pauses and guard lockouts.

Generate a paired report after exporting the two result CSVs and optional Experts logs:

```bash
python3 research/forward-validation/compare_rr_forward.py \
  --baseline path/to/SMC_Forward_RR_Baseline_Results.csv \
  --comparison path/to/SMC_Forward_RR_125_Results.csv \
  --baseline-log path/to/baseline-Experts.log \
  --comparison-log path/to/comparison-Experts.log \
  --output phase5-rr-forward-report.md
```

The report provides combined metrics plus daily and Monday-start weekly trade counts/net P&L. It also includes signal and execution event totals when Experts logs are supplied. Floating/intraday equity drawdown and broker uptime must be captured separately from each MT5 account history/terminal because closed-trade CSVs cannot reconstruct them. The current journal also lacks the quote immediately before request submission, so do not label entry spread as slippage.

## 5.6 Extended demo forward testing

Run both terminal instances continuously on a Windows PC/VPS with sleep/hibernation disabled, terminal auto-update/restart procedures understood, and periodic journal backups. Review daily for crashes, stale ticks, disconnected sessions, rejected orders, guard lockouts and unexpected preset changes. Review performance weekly without tuning the strategy. Include different market sessions and record time offline. A GitHub-hosted runner is temporary and is not a 24/7 trading VPS; CI must not be used for continuous forward trading.

No live demo process has been started by this repository change. The user must start the two terminal sessions on a persistent Windows PC/VPS after checking account mode and preflight output. Accumulate a meaningful sample before assessing a difference; do not select a winner based on a handful of trades.

## 5.7 Acceptance and release

Acceptance requires:

1. MetaEditor reports zero compilation errors and the Windows self-tests pass.
2. Both demo preflight records are captured and their contract/account fields match the test plan.
3. Order place/modify/close, broker rejection handling, disconnect recovery, restart recovery and duplicate prevention are evidenced from demo terminal logs/history.
4. Daily/weekly/consecutive-loss/equity protection and manual resets are evidenced without weakening production guard values.
5. Paired demo logs and results have been reviewed over multiple market sessions, with enough trades to justify any conclusion.
6. The release artifact is traced to the reviewed commit; EA defaults remain unchanged unless a separate review explicitly approves a strategy change.

Until all manual demo evidence exists, Phase 5 is implementation-ready for supervised demo validation, not accepted for production release. No live-account use is authorized by this plan.
