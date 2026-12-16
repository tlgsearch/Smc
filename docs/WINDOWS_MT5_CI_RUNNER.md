# Windows MT5 CI runner setup

This repository now has a Windows-only workflow at
`.github/workflows/smc-windows-mt5-ci.yml`. It targets a dedicated runner
with these labels:

`self-hosted, windows, x64, primesecure-ci, smc, mt5`

The existing Linux runner remains responsible for the fast, cross-platform
repository checks. The Windows runner is separate and is required for genuine
MetaEditor compilation and MT5 Strategy Tester execution.

## 1. Prepare a Windows host

Use a dedicated Windows 10/11 or Windows Server machine/VM that can remain
online while CI jobs run. Install:

- Git for Windows.
- PowerShell 7 (recommended).
- MetaTrader 5 desktop terminal from the broker/demo provider you intend to use.
- MetaEditor 64-bit (normally installed with the MT5 terminal).
- EURUSD H1 history for the controlled self-test run.

Sign in to the MT5 terminal once, connect to a demo account, allow history to
download, then close the terminal before registering/running the CI service.
Do not configure a funded account for CI. The self-test configuration disables
EA trading.

## 2. Register the GitHub Actions runner

In GitHub open:

**tlgsearch/Smc → Settings → Actions → Runners → New self-hosted runner → Windows → x64**

Follow GitHub's current on-screen download and configuration commands. GitHub
registration tokens are short-lived; generate the token immediately before
configuration. Do not put the token in this repository, a workflow, or a
committed script.

During runner configuration:
- Runner name: `primesecure-smc-windows-mt5`
- Add labels: `primesecure-ci,smc,mt5`
- Choose the repository runner group/visibility appropriate for this private
  machine.
- Install and start the runner as a Windows service if the host is dedicated.

Use a dedicated, least-privilege Windows account. Restrict who can trigger
workflow_dispatch or push to main because self-hosted runners execute repository
code on the host.

## 3. Configure machine environment variables

Set these machine-level environment variables to the actual paths on the host:

- `METAEDITOR_PATH`: full path to `MetaEditor64.exe`
- `MT5_TERMINAL_PATH`: full path to `terminal64.exe`
- `MT5_DATA_PATH`: MT5 data directory for the dedicated runner account (the folder containing `MQL5`); required for manual deterministic self-test runs

Typical paths are under
`C:\Program Files\MetaTrader 5\`, but broker-branded installations may use
a different directory. Do not assume the example path; locate the installed
executables. Restart the GitHub Actions runner service after changing machine
environment variables.

## 4. What the Windows workflow does

On pushes that change MQL5 source/include files or the Windows CI scripts, it:

1. Checks out the repository on the Windows runner.
2. Verifies the MetaEditor and terminal paths.
3. Compiles `SMC_OrderBlock_EA.mq5` with MetaEditor and fails if the log does
   not confirm zero errors.
4. On manual dispatch, can launch the MT5 Strategy Tester with the EA's
   deterministic self-test switch enabled and trading disabled.
5. Uploads the EX5 build and logs as a workflow artifact.

Run manually from **Actions → SMC Windows MT5 CI → Run workflow** and keep
`run_self_tests` enabled when you want the deterministic suite.

## 5. Important current limitations

- The repository workflow and scripts are committed, but the Windows runner
  itself must be registered on your Windows host using the one-time GitHub
  runner token. ChatGPT cannot install software or register a runner on a
  computer it has not been given access to.
- MT5 Strategy Tester needs a configured terminal profile, broker/demo server
  connection, and downloaded symbol history. First self-test execution may
  need a manual MT5 login/history download.
- The test script checks for the EA's Order Block `ALL PASSED` marker and
  fails on explicit SMC test failure markers. CISD/connection self-test
  activation and log markers must be confirmed against the installed EA build
  before treating all suites as a required CI gate.
- A controlled historical strategy regression is a separate stage. It must use
  an agreed broker/server, symbol, timeframe, date range, tick model, spread,
  commission, swap, deposit, leverage, and saved input preset. CI must not
  silently substitute defaults or report an unverified result as a baseline.
- Never run live trading on the CI runner. Tester presets must keep
  `InpEnableTrading=false`.

## 6. Next validation

After the runner appears online in GitHub Settings → Actions → Runners:
1. Push or manually dispatch the Windows workflow.
2. Confirm MetaEditor compilation succeeds and download the build/log artifact.
3. Run the deterministic test option and inspect the complete MT5 Journal/Tester
   logs for OB, CISD, connection, and panel test summaries.
4. Only after those checks pass, add a pinned Strategy Tester regression
   configuration based on the Phase 1 baseline evidence.
