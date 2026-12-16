# Windows MT5 CI on GitHub-hosted runners

The Windows workflow at `.github/workflows/smc-windows-mt5-ci.yml` now uses
GitHub's temporary `windows-latest` hosted runner. No always-on Windows PC,
self-hosted runner service, machine-level environment variables, or runner
registration token is required.

The workflow downloads the official MetaTrader 5 installer, installs MT5
unattended into the temporary runner workspace, locates MetaEditor and the
terminal, compiles the EA, and uploads the EX5 file and logs as an artifact.
The hosted machine is discarded after the job.

## Workflow behavior

- Pushes to `main` that change MQL5 source/include files, Windows CI scripts,
  or this workflow automatically run installation and compilation.
- Manual runs are available from **Actions → SMC Windows MT5 CI → Run workflow**.
- The Strategy Tester requires a dedicated broker DEMO account. Configure GitHub Actions secrets `SMC_MT5_DEMO_LOGIN`, `SMC_MT5_DEMO_PASSWORD`, and `SMC_MT5_DEMO_SERVER`. Never use live-account credentials.
- Credentials are written only to the temporary runner MT5 `config/common.ini`; that file is not uploaded. The EA runs with `InpEnableTrading=false`.
- Build output and logs are uploaded as
  `smc-mt5-build-<run number>` for 14 days.

## Important limitations

1. GitHub-hosted Windows runners are temporary. MT5 is downloaded and installed
   on each run; no broker login, terminal profile, or historical market data is
   persisted between jobs.
2. MetaEditor compilation does not require a broker login. It is the first
   automated gate and is the normal push-triggered behavior.
3. Strategy Tester runs require suitable symbol history and a valid tester
   environment. The current self-test configuration uses EURUSD H1 and a fixed
   historical date range. A clean hosted runner may not have that history, so
   do not enable the optional self-test until the history/data requirement is
   addressed and the first run's logs confirm it is working.
4. The current tester script is an initial integration and its log markers and
   tester configuration must be validated against an actual hosted Windows run
   before treating all deterministic suites as a reliable required CI gate.
5. This workflow does not log into a broker or use trading credentials. Never
   add funded-account credentials or enable live trading in CI.

## Cost and availability

This repository is public. GitHub documents standard hosted runners as free for
public repositories. If repository visibility or GitHub's runner policies
change, review the current Actions usage and billing page before relying on
that allowance.

## Troubleshooting

- If the install step fails, inspect the installer download/install output in
  the workflow log.
- If MetaEditor is not found, inspect the discovered installation directory
  and adjust the search only after confirming the actual installer layout.
- If compilation fails, download the workflow artifact and inspect
  `metaeditor-compile.log`.
- If the optional tester run cannot find history or the expected self-test
  markers, leave it disabled and fix the tester data/configuration before
  promoting it to a required gate.
