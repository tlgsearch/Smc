$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$terminal = $env:MT5_TERMINAL_PATH
if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }

$sourceEx5 = Join-Path $repo "SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compile the EA before running self-tests." }

# Use a dedicated portable terminal data directory so CI does not disturb a
# developer's interactive MT5 profile. A broker/demo server and downloaded
# EURUSD history must be available in this terminal profile.
$data = Join-Path $repo "build/mt5/portable-terminal"
New-Item -ItemType Directory -Force -Path $data | Out-Null
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$reports = Join-Path $repo "build/mt5/reports"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$report = Join-Path $reports "smc-selftest"
$ini = Join-Path $reports "smc-selftest.ini"
@"
[Tester]
Expert=SMC_OrderBlock_EA.ex5
Symbol=EURUSD
Period=H1
Model=1
ExecutionMode=0
Optimization=0
FromDate=2026.01.01
ToDate=2026.01.07
ForwardMode=0
Deposit=10000
Currency=USD
Leverage=100
Visual=0
Report=$report
ReplaceReport=1
ShutdownTerminal=1
[TesterInputs]
InpEnableTrading=false
InpRunSelfTest=true
InpRunCISDSelfTest=true
InpRunConnectionSelfTest=true
InpSelfTestBars=2000
"@ | Set-Content -Path $ini -Encoding ASCII

$log = Join-Path $reports "terminal-selftest.log"
if (Test-Path $log) { Remove-Item $log -Force }
$args = @("/portable", "/config:$ini")
$p = Start-Process -FilePath $terminal -ArgumentList $args -Wait -PassThru -RedirectStandardOutput $log -RedirectStandardError (Join-Path $reports "terminal-selftest-error.log")
Start-Sleep -Seconds 2

$testerLogs = Get-ChildItem -Path $data -Recurse -File -Include "*.log" -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match "Tester|Agent" } |
  Sort-Object LastWriteTime -Descending
$allLogs = @($log) + @($testerLogs.FullName)
$combined = ($allLogs | Where-Object { Test-Path $_ } | ForEach-Object { Get-Content $_ -Raw }) -join "`n"
$combined | Set-Content (Join-Path $reports "combined-selftest.log")

if ($combined -notmatch "\[SMC-OB\]\[TEST\].*ALL PASSED") {
  throw "Could not find the SMC Order Block self-test ALL PASSED marker. Inspect build/mt5/reports and the terminal tester logs."
}
if ($combined -match "\[SMC-(OB|CISD|CONN)\]\[TEST\] FAIL") {
  throw "One or more SMC deterministic self-tests reported failures."
}
Write-Host "PASS: SMC Order Block deterministic self-test marker found."
Write-Host "Review combined-selftest.log to confirm CISD and connection suite results too."
if ($p.ExitCode -ne 0) { throw "MT5 terminal exited with code $($p.ExitCode)." }
