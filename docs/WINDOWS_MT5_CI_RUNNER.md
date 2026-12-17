# Windows MT5 CI on GitHub-hosted runners

The Windows workflows use GitHub's temporary windows-latest hosted runner.
No always-on Windows PC, self-hosted runner service, machine-level environment
variables, or runner registration token is required.

The workflow downloads the official MetaTrader 5 installer, installs MT5
unattended into the temporary runner workspace, locates MetaEditor and the
terminal, compiles the EA, and uploads the EX5 file and logs as an artifact.
The hosted machine is discarded after the job.

## Workflow behavior

- Pushes to main that change MQL5 source/include files, Windows CI scripts,
  or the Windows workflow automatically run compilation and deterministic
  engine/panel self-tests.
- The deterministic self-test pass keeps InpEnableTrading=false. It validates
  Order Block, CISD, connection logic, panel wiring, and configuration
  profiles without creating simulated or broker orders.
- The optional Gold historical trading test is enabled by setting
  run_gold_backtest=true under Actions → SMC Windows MT5 CI → Run workflow.
  A commit whose message contains [gold-backtest] also runs it.
- The Gold test first runs the full preset period (2023.10.01–2026.12.15),
  then reads the broker's actual synchronized XAUUSD tick-history dates from
  the MT5 tester journal and runs a second test limited to that exact window.
  Both runs use H1 tester period, the checked-in Gold Swing 4 preset, real-tick
  modelling, a $10,000 USD simulated deposit, 1:100 leverage, fixed 0.01 lots,
  1:1 target, and the preset's capital guards (daily 2%, weekly 4%, five
  consecutive losses, 12% equity stop, and spread guard 3% of initial risk).
  The full-period pass may use generated ticks before the broker's real-tick
  history begins. The second, date-bounded pass measures the minute bars that
  still require generated-tick fallback and requires at least 99% real-tick
  coverage; it is not described as 100% real ticks.
- For the Gold test, InpEnableTrading=true applies only inside MT5 Strategy
  Tester. MT5 simulates fills against historical prices. It does not send
  orders to the broker's live or demo account. Demo credentials are held in
  GitHub Actions secrets and written only to the temporary runner's
  config/common.ini for broker-server access to history; that file is never
  uploaded.
- Each pass fails rather than claiming success when the tester summary,
  nonzero confirmed entries, fixed-volume sizing evidence, or SL/TP evidence
  is missing. A completed test with zero trades is reported as inconclusive.
- The uploaded artifact contains the compiled EA, tester journal logs and
  tester configuration files as smc-mt5-build-<run number> for 14 days. An
  HTML tester report is not currently guaranteed to be generated.

Required GitHub Actions secrets for the MT5 tester environment:

- SMC_MT5_DEMO_LOGIN
- SMC_MT5_DEMO_PASSWORD
- SMC_MT5_DEMO_SERVER

Use a dedicated DEMO account only. Never use live-account credentials.

## What the tests establish—and what they do not

1. MetaEditor compilation checks that the EA builds against the installed
   MetaQuotes MQL5 standard library.
2. Deterministic self-tests check engine and panel behaviour under controlled
   fixtures. They do not establish that a broker order can be filled.
3. The XAUUSD Strategy Tester checks that historical XAUUSD data is available,
   the trading engine can submit and confirm simulated entries, the Gold preset
   applies its 0.01-lot sizing, and each confirmed entry logs its stop-loss and
   take-profit. The second run also measures the broker tick-history coverage
   and records the number of minute bars that needed generated-tick fallback.
   Both tests record profit, trade count, win rate, profit factor and drawdown.
4. The Gold preset's earlier reported backtest metrics were selected from a set
   of configurations and are not a guarantee. The new run is a technical
   execution check, not proof of future profitability or a fully independent
   out-of-sample validation.
5. Strategy Tester cannot replace broker demo forward testing. A real demo
   forward test requires a persistent MT5 terminal on a Windows computer or
   VPS. GitHub-hosted runners are temporary and are not a 24/7 trading host.

## Troubleshooting

- If installation fails, inspect the installer download/install output.
- If MetaEditor is not found, inspect the discovered installation directory.
- If compilation fails, download the workflow artifact and inspect
  metaeditor-compile.log.
- If the Gold run reports no history, no TESTER_STATS summary, or less than
  99% real-tick coverage in the date-bounded pass, check that the broker account
  has access to the exact XAUUSD instrument and that MT5 can download its
  H1/M5/M1 and tick history. The workflow deliberately does not guess
  alternative suffixes such as XAUUSDm.
- If the Gold run completes with zero trades, treat it as inconclusive. Do not
  change strategy rules merely to force a trade count; inspect signal,
  spread, margin, volume-step and guard-refusal logs first.
