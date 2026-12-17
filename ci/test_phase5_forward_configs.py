from __future__ import annotations

import csv
import importlib.util
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PRESET_DIR = ROOT / "presets" / "Phase5"


def read_set(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith((";", "#")):
            continue
        key, value = (part.strip() for part in line.split("=", 1))
        if key in values:
            raise AssertionError(f"duplicate preset key {key} in {path}")
        values[key] = value
    return values


class Phase5ForwardPresetTests(unittest.TestCase):
    def setUp(self) -> None:
        self.baseline_path = PRESET_DIR / "RR_Forward_Baseline_1R.set"
        self.comparison_path = PRESET_DIR / "RR_Forward_Comparison_125R.set"
        self.assertTrue(self.baseline_path.is_file())
        self.assertTrue(self.comparison_path.is_file())
        self.baseline = read_set(self.baseline_path)
        self.comparison = read_set(self.comparison_path)

    def test_rr_pair_changes_only_expected_isolation_fields(self) -> None:
        self.assertEqual(set(self.baseline), set(self.comparison))
        differences = {
            key for key in self.baseline
            if self.baseline[key] != self.comparison[key]
        }
        self.assertEqual(differences, {
            "InpMagic", "InpTargetRR", "InpConfidenceFile",
            "InpResultFile", "InpConfigProfile",
        })

    def test_demo_and_risk_settings_are_identical_and_safe(self) -> None:
        for values in (self.baseline, self.comparison):
            self.assertEqual(values["InpRequireDemoAccount"], "true")
            self.assertEqual(values["InpEnableTrading"], "true")
            self.assertEqual(values["InpLots"], "0.01")
            self.assertEqual(values["InpRiskPercentMode"], "false")
            self.assertEqual(values["InpCapitalGuards"], "true")
            self.assertEqual(values["InpGuardDailyLoss"], "2.0")
            self.assertEqual(values["InpGuardWeeklyLoss"], "4.0")
            self.assertEqual(values["InpGuardMaxConsec"], "5")
            self.assertEqual(values["InpGuardEquityStop"], "12.0")
            self.assertEqual(values["InpRideTrend"], "false")
            self.assertEqual(values["InpEntryRequireLiquiditySweep"], "false")
            self.assertEqual(values["InpEntryRequireStrongCISD"], "false")
            self.assertEqual(values["InpEntryRequireFreshOB"], "false")
            self.assertEqual(values["InpEntryDistanceFilter"], "false")
            self.assertEqual(values["InpEntryVolatilityFilter"], "false")
            self.assertEqual(values["InpEntrySecondTF"], "false")

    def test_rr_magic_and_journals_are_unique(self) -> None:
        self.assertEqual(self.baseline["InpTargetRR"], "1.0")
        self.assertEqual(self.comparison["InpTargetRR"], "1.25")
        self.assertNotEqual(self.baseline["InpMagic"], self.comparison["InpMagic"])
        self.assertNotEqual(self.baseline["InpResultFile"], self.comparison["InpResultFile"])
        self.assertNotEqual(self.baseline["InpConfidenceFile"], self.comparison["InpConfidenceFile"])


class Phase5ForwardReportTests(unittest.TestCase):
    def test_daily_weekly_summary_and_metric_output(self) -> None:
        script = ROOT / "research" / "forward-validation" / "compare_rr_forward.py"
        spec = importlib.util.spec_from_file_location("compare_rr_forward", script)
        module = importlib.util.module_from_spec(spec)
        assert spec and spec.loader
        spec.loader.exec_module(module)

        def row(opened: str, closed: str, profit: str) -> dict[str, str]:
            return {
                "open_time": opened, "close_time": closed, "net_profit": profit,
                "spread_points": "28", "volume": "0.01", "realised_r": "1.0",
                "exit_reason": "take_profit", "direction": "buy",
                "entry_price": "2000", "exit_price": "2001",
            }

        rows = module.read_trades_from_rows if hasattr(module, "read_trades_from_rows") else None
        parsed = [
            {"close_time": module.parse_time("2026.12.14 12:00:00"), "net_profit": 10.0},
            {"close_time": module.parse_time("2026.12.15 12:00:00"), "net_profit": -2.0},
        ]
        daily = module.period_summaries(parsed, weekly=False)
        weekly = module.period_summaries(parsed, weekly=True)
        self.assertEqual(daily["2026-12-14"]["trades"], 1.0)
        self.assertEqual(daily["2026-12-15"]["net_profit"], -2.0)
        self.assertEqual(weekly["2026-12-14"]["trades"], 2.0)


if __name__ == "__main__":
    unittest.main()
