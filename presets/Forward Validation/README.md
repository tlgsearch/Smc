# CISD Forward Validation — Baseline vs C_025

## Purpose

This package compares the unchanged baseline with the predefined C_025 candidate on live market ticks through two isolated MT5 DEMO accounts. It does not change the EA's built-in defaults: InpEntryRequireStrongCISD remains false by default.

The two presets use the same Gold Swing 4 strategy, XAUUSD, H1 chart (H1 Order Blocks -> M5 CISD), 0.01 fixed lots, 1:1 target, $10,000 starting demo equity, and identical capital guards. The only strategy difference is the CISD filter:

- Baseline: strong CISD OFF.
- C_025: strong CISD ON, minimum one candle, 0.025 ATR extension.

The presets use separate magic numbers and separate result/confidence CSV files.

## Important isolation requirement

Use TWO separate demo accounts from the same broker/server, with the same account currency, starting balance, leverage, and account type. Run one variant per account in its own MT5 terminal instance.

Do not run both variants on the same netting account. Do not run both on one hedging account for this paired comparison either: shared equity, margin and overlapping exposure can make the results interact. Never use a live account or live credentials.

The GitHub Actions MT5 credentials currently used by historical tests are not a persistent forward-trading terminal. A GitHub-hosted CI runner is temporary and must not be treated as a 24/7 MT5 VPS.

## Setup

1. Create two dedicated demo accounts with the same broker and server. Set both to the same virtual starting balance (recommended $10,000 USD) and leverage.
2. Install the same EA build from the same repository commit in two separate MT5 terminal instances. Keep each terminal logged into only its assigned demo account.
3. Copy the two .set files from this folder into each terminal's MQL5/Presets folder.
4. Open XAUUSD H1 in both terminals. Confirm the broker's exact Gold symbol name; if it has a suffix, use that same symbol in both terminals.
5. Attach the EA to the chart in each terminal and load the correct preset:
   - Baseline account: CISD_Forward_Baseline.set
   - Candidate account: CISD_Forward_C025.set
6. Verify each EA Inputs page shows 0.01 fixed lots, execution enabled, 1:1 RR, the same protection values, and its own result/confidence filenames. Confirm the candidate alone has strong CISD enabled at 0.025 ATR and one candle.
7. Confirm both terminals show the correct DEMO account and server before enabling Algo Trading. Do not proceed if either terminal is live, the account size/leverage differ, or either preset has been overridden by a saved chart profile.
8. Keep both terminals running continuously on a Windows PC/VPS. Back up both Common Files CSV journals and the terminal Experts/Journal logs at least weekly.

Do not add these presets to the EA's built-in defaults. Do not change thresholds during the validation window.

## Validation window and decision rule

Run for at least 90 calendar days. Continue until each lane has at least 20 closed trades before making an adoption decision; if either lane has fewer than 20 trades after 12 months, treat the evidence as inconclusive rather than selecting a winner from a small sample. The 20-trade requirement is a minimum screening threshold, not statistical proof.

Review weekly for operational problems, but do not tune or change either strategy during the comparison. If a terminal disconnects, a preset is altered, or a risk guard halts a lane, record the interruption and do not silently discard the period.

## What to compare

The EA result CSV records actual filled volume, open and close prices, exit reason, spread at entry, risk estimate, net profit after recorded costs, realised R, and MAE/MFE. The terminal logs record confirmed orders and broker rejections. The confidence CSV records setup-level observations.

Compare, per lane:

- Signal count and accepted/rejected setup count.
- Completed trades per 30 calendar days.
- Confirmed fills, broker rejections, skipped entries and guard blocks.
- Net profit, win rate, profit factor, expectancy and realised R.
- Closed-trade equity drawdown, plus the account-history floating/intraday drawdown.
- Average entry spread, filled volume, exit reason, and MAE/MFE.

The current EA trade CSV does not store the quote immediately before sending an order, so it cannot calculate true request-to-fill slippage. Use the Experts log and actual fill prices for operational review; do not label average spread as slippage. Adding an explicit requested-price/slippage field would require a separate EA source change.

## Report generation

Export each account's files from MT5's Common Files folder:

- SMC_Forward_Baseline_Results.csv
- SMC_Forward_C025_Results.csv

Optionally export the corresponding Experts/Journal text logs. Run the standard-library report tool from the repository root:

    python research/forward-validation/compare_forward.py --baseline path/to/SMC_Forward_Baseline_Results.csv --c025 path/to/SMC_Forward_C025_Results.csv --output forward-validation-report.md

Add --baseline-log and --c025-log when the Experts logs are available. The report calculates completed-trade metrics, trade frequency, closed-trade drawdown and the execution events visible in the logs.

The EA's default filter must remain OFF until a later review explicitly approves a change. Forward/demo results are still not a guarantee of live performance.
