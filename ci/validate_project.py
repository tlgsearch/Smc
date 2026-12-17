#!/usr/bin/env python3
"""Fast, dependency-free CI checks for the SMC MQL5 repository."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
EA = ROOT / "SMC_OrderBlock_EA.mq5"
REQUIRED = [
    EA,
    ROOT / "SMC_OB_SelfTest.mqh",
    ROOT / "SMC_OB_TradeHooks.mqh",
    ROOT / "SMC_CISD_SelfTest.mqh",
    ROOT / "SMC_Connect_SelfTest.mqh",
    ROOT / "SMC_OB_PanelTest.mqh",
    ROOT / "SMC_OrderBlock_EA.ex5",
]

def fail(message: str) -> None:
    print(f"FAIL: {message}")
    raise SystemExit(1)

def main() -> None:
    for path in REQUIRED:
        if not path.is_file():
            fail(f"required project file missing: {path.relative_to(ROOT)}")
    print("PASS: required EA, compiled artifact and self-test files exist")

    source = EA.read_text(encoding="utf-8", errors="replace")
    declared_inputs = set(re.findall(
        r"^\s*input\s+(?!group\b)[A-Za-z_][A-Za-z0-9_<>]*\s+([A-Za-z_][A-Za-z0-9_]*)\s*=",
        source,
        re.MULTILINE,
    ))
    if not declared_inputs:
        fail("no EA input declarations were detected")

    include_names = re.findall(r'^\s*#include\s+"([^"]+)"', source, re.MULTILINE)
    missing = [name for name in include_names if not (ROOT / name).is_file()]
    if missing:
        fail("missing local MQL5 include(s): " + ", ".join(missing))
    print(f"PASS: all {len(include_names)} local MQL5 includes resolve")

    for test_name in ("CSMCSelfTest", "CSMCCISDSelfTest", "CSMCConnSelfTest"):
        if test_name not in source:
            fail(f"EA does not wire expected self-test suite: {test_name}")
    if "InpRunSelfTest" not in source:
        fail("EA self-test switch InpRunSelfTest is missing")
    print("PASS: core deterministic self-test suites are wired into the EA")

    trade_source = (ROOT / "SMC_OB_TradeHooks.mqh").read_text(encoding="utf-8", errors="replace")
    retry_requirements = (
        "TRADE_RETCODE_MARKET_CLOSED",
        "m_deferredNextAttempt=now+30",
        "m_deferredAttempts>=5",
        "DeferredWindowOpen(m_deferredSignalTime",
        "RunDeferredRetrySelfTest",
        "IsDeferredOBTradable",
        "detector.FindById(m_deferredObId)",
    )
    missing_retry = [item for item in retry_requirements if item not in trade_source]
    if missing_retry:
        fail("market-closed retry safety is incomplete: " + ", ".join(missing_retry))
    if source.count("g_trade.RetryDeferredEntry(g_detector);") != 2:
        fail("bounded market-closed retries must be serviced by both OnTick and OnTimer with Order Block state validation")
    if "e.time, PeriodSeconds(g_cisdTF)" not in source:
        fail("deferred entries must expire against the original CISD confirmation window")
    print("PASS: market-closed entry retries are bounded, signal-expiring, and serviced on tick/timer")

    journal_fields = (
        "position_id", "direction", "entry_price", "initial_sl", "initial_tp", "exit_price",
        "exit_reason", "cisd_id", "confidence_trend", "confidence_quality",
        "confidence_impulse", "confidence_freshness", "confidence_retest", "confidence_height",
        "confidence_fvg", "confidence_cisd", "confidence_spread", "confidence_session",
        "confidence_sweep", "atr", "spread_points", "server_session_bucket",
        "mae_price", "mfe_price", "mae_r", "mfe_r", "gross_profit", "commission",
        "swap", "fee", "net_profit", "realised_r", "metadata_status",
    )
    missing_journal = [field for field in journal_fields if f'"{field}"' not in trade_source]
    if missing_journal:
        fail("detailed trade journal is missing fields: " + ", ".join(missing_journal))
    for required in (
        "RunResultJournalSelfTest", "UpdateOpenExcursions", "DealReasonText",
        "DEAL_FEE", "m_openRiskPrice", "equity_stop", "opposite_ob_target",
        "opposite_ob_retest", "SMC_Results_v2.csv",
    ):
        haystack = trade_source + source
        if required not in haystack:
            fail(f"trade journal diagnostic requirement missing: {required}")
    if "g_trade.RunResultJournalSelfTest()" not in source:
        fail("result journal self-test is not wired into the EA startup self-test")
    print("PASS: detailed trade journal covers entry/exit, score components, excursions and trading costs")

    presets = sorted((ROOT / "presets").rglob("*.set"))
    if not presets:
        fail("no MT5 .set presets found")
    checked = 0
    for preset in presets:
        seen = set()
        for line_number, raw in enumerate(preset.read_text(encoding="utf-8-sig", errors="replace").splitlines(), 1):
            line = raw.strip()
            if not line or line.startswith((";", "#")):
                continue
            if "=" not in line:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: expected key=value")
            key, value = (part.strip() for part in line.split("=", 1))
            if not key or not value:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: empty key or value")
            if key in seen:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: duplicate setting {key}")
            if key not in declared_inputs:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: unknown EA input {key}")
            seen.add(key)
        checked += 1
    print(f"PASS: {checked} MT5 presets contain valid, unique EA input names")

    print("NOTE: MetaEditor compilation and Strategy Tester execution require a Windows MT5 environment; this Linux CI job does not claim to perform either.")
    print("PASS: SMC repository validation completed")

if __name__ == "__main__":
    main()
