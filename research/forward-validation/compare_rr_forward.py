#!/usr/bin/env python3
"""Compare paired Phase 5 MT5 demo journals: 1:1 baseline vs 1.25:1 target."""
from __future__ import annotations

import argparse
import sys
from collections import defaultdict
from datetime import date, timedelta
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare_forward import fmt, metrics, parse_time, read_log, read_trades


def period_summaries(rows: list[dict[str, Any]], weekly: bool = False) -> dict[str, dict[str, float]]:
    grouped: dict[str, dict[str, float]] = defaultdict(lambda: {"trades": 0.0, "net_profit": 0.0})
    for row in rows:
        closed = row.get("close_time")
        if closed is None:
            continue
        period = closed.date()
        if weekly:
            period = period - timedelta(days=period.weekday())
        key = period.isoformat()
        grouped[key]["trades"] += 1
        grouped[key]["net_profit"] += float(row["net_profit"])
    return dict(grouped)


def render_period_table(title: str, baseline_rows: list[dict[str, Any]],
                        comparison_rows: list[dict[str, Any]], weekly: bool) -> list[str]:
    b = period_summaries(baseline_rows, weekly)
    c = period_summaries(comparison_rows, weekly)
    keys = sorted(set(b) | set(c))
    label = "Week starting" if weekly else "Close date"
    lines = [f"## {title}", "", f"| {label} | 1:1 trades | 1:1 net | 1.25:1 trades | 1.25:1 net |",
             "|---|---:|---:|---:|---:|"]
    if not keys:
        lines.append("| No closed trades | 0 | 0.00 | 0 | 0.00 |")
    for key in keys:
        bv, cv = b.get(key, {}), c.get(key, {})
        lines.append(
            f"| {key} | {int(bv.get('trades', 0))} | {bv.get('net_profit', 0.0):.2f} "
            f"| {int(cv.get('trades', 0))} | {cv.get('net_profit', 0.0):.2f} |"
        )
    lines.append("")
    return lines


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True,
                        help="SMC_Forward_RR_Baseline_Results.csv")
    parser.add_argument("--comparison", type=Path, required=True,
                        help="SMC_Forward_RR_125_Results.csv")
    parser.add_argument("--baseline-log", type=Path)
    parser.add_argument("--comparison-log", type=Path)
    parser.add_argument("--output", type=Path, default=Path("phase5-rr-forward-report.md"))
    args = parser.parse_args()

    baseline_rows = read_trades(args.baseline)
    comparison_rows = read_trades(args.comparison)
    baseline = metrics(baseline_rows)
    comparison = metrics(comparison_rows)
    baseline_log = read_log(args.baseline_log)
    comparison_log = read_log(args.comparison_log)

    fields = [
        ("Closed trades", "trades", 0),
        ("Net profit", "net_profit", 2),
        ("Win rate (%)", "win_rate_pct", 2),
        ("Profit factor", "profit_factor", 3),
        ("Expectancy / trade", "expectancy", 2),
        ("Closed-trade drawdown", "closed_trade_drawdown", 2),
        ("Trades per 30 days", "trades_per_30_days", 2),
        ("Average entry spread (points)", "avg_entry_spread_points", 2),
        ("Average filled volume", "avg_filled_volume", 3),
        ("Average realised R", "avg_realised_r", 3),
        ("Wins / losses / breakeven", "outcomes", 0),
    ]
    output = [
        "# Phase 5 Demo Forward Validation — 1:1 vs 1.25:1 target", "",
        "The two lanes must use separate, matched DEMO accounts and identical EA builds. "
        "The only strategy input difference is InpTargetRR.", "",
        "| Metric | Baseline 1:1 | Comparison 1.25:1 |",
        "|---|---:|---:|",
    ]
    for label, key, digits in fields:
        vals = []
        for summary in (baseline, comparison):
            value = (f"{summary['wins']} / {summary['losses']} / {summary['breakeven']}"
                     if key == "outcomes" else summary[key])
            vals.append(fmt(value, digits))
        output.append(f"| {label} | {vals[0]} | {vals[1]} |")

    output.extend(["", "## Execution and signal journal events", ""])
    if baseline_log is not None or comparison_log is not None:
        output.extend(["| Event | Baseline 1:1 | Comparison 1.25:1 |", "|---|---:|---:|"])
        keys = [
            ("Confirmed fills", "confirmed_fill_events"),
            ("Broker order rejections", "broker_order_rejections"),
            ("Skipped entries", "skipped_entry_events"),
            ("Accepted setups", "accepted_setups"),
            ("Rejected setups", "rejected_setups"),
            ("Capital guard blocks", "capital_guard_blocks"),
        ]
        for label, key in keys:
            left = str(baseline_log[key]) if baseline_log is not None else "not supplied"
            right = str(comparison_log[key]) if comparison_log is not None else "not supplied"
            output.append(f"| {label} | {left} | {right} |")
    else:
        output.append("No Experts logs were supplied; order rejection and signal-event counts are omitted.")

    output.extend(["", *render_period_table("Daily performance", baseline_rows, comparison_rows, False),
                   *render_period_table("Weekly performance", baseline_rows, comparison_rows, True),
                   "## Interpretation and evidence limits", "",
                   "- Use matched periods where both demo terminals were online, connected, and correctly configured.",
                   "- Closed-trade drawdown is calculated from realised trade results. It is not floating or intraday account-equity drawdown.",
                   "- The journal records entry spread and fill price, but not a pre-request quote; it cannot calculate request-to-fill slippage.",
                   "- Record account-history equity drawdown, margin and connection downtime separately from the MT5 terminals.",
                   "- Do not change settings during the comparison or treat a small trade sample as proof of superiority.",
                   "- This report analyses supplied journals only. It does not connect to MT5 or execute trades.", ""])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(output), encoding="utf-8")
    print(f"Report written: {args.output}")
    for name, summary in (("Baseline 1:1", baseline), ("Comparison 1.25:1", comparison)):
        print(f"{name}: trades={summary['trades']} net={fmt(summary['net_profit'])} "
              f"winrate={fmt(summary['win_rate_pct'])}% PF={fmt(summary['profit_factor'], 3)} "
              f"closed_DD={fmt(summary['closed_trade_drawdown'])}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
