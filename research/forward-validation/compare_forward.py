#!/usr/bin/env python3
"""Compare paired SMC forward-validation result journals (standard library only)."""
from __future__ import annotations

import argparse
import csv
import math
import re
from datetime import datetime
from pathlib import Path
from statistics import mean
from typing import Any


def parse_time(value: str) -> datetime | None:
    value = (value or "").strip()
    if not value:
        return None
    for fmt in ("%Y.%m.%d %H:%M:%S", "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            return datetime.strptime(value, fmt)
        except ValueError:
            pass
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def number(row: dict[str, str], key: str) -> float | None:
    raw = (row.get(key) or "").strip()
    if not raw:
        return None
    try:
        value = float(raw)
    except ValueError:
        return None
    return value if math.isfinite(value) else None


def read_trades(path: Path) -> list[dict[str, Any]]:
    if not path.is_file():
        raise FileNotFoundError(f"Trade journal not found: {path}")
    with path.open("r", newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        required = {"open_time", "close_time", "net_profit", "spread_points", "volume", "realised_r"}
        missing = required.difference(reader.fieldnames or [])
        if missing:
            raise ValueError(f"{path} is missing expected columns: {', '.join(sorted(missing))}")
        rows: list[dict[str, Any]] = []
        for raw in reader:
            profit = number(raw, "net_profit")
            if profit is None:
                continue
            rows.append({
                "open_time": parse_time(raw.get("open_time", "")),
                "close_time": parse_time(raw.get("close_time", "")),
                "net_profit": profit,
                "spread_points": number(raw, "spread_points"),
                "volume": number(raw, "volume"),
                "realised_r": number(raw, "realised_r"),
                "exit_reason": (raw.get("exit_reason") or "").strip(),
                "direction": (raw.get("direction") or "").strip(),
                "entry_price": number(raw, "entry_price"),
                "exit_price": number(raw, "exit_price"),
            })
    return sorted(rows, key=lambda row: row["close_time"] or datetime.min)


def read_log(path: Path | None) -> dict[str, int] | None:
    if path is None:
        return None
    if not path.is_file():
        raise FileNotFoundError(f"Log file not found: {path}")
    content = path.read_text(encoding="utf-8-sig", errors="replace")
    return {
        "confirmed_fill_events": len(re.findall(r"\[SMC-TRADE\] confirmed:", content, re.I)),
        "broker_order_rejections": len(re.findall(r"\[SMC-TRADE\] order not confirmed:", content, re.I)),
        "skipped_entry_events": len(re.findall(r"\[SMC-TRADE\] skip OB #", content, re.I)),
        "accepted_setups": len(re.findall(r"\[SMC-ENTRY-FILTER\] ACCEPTED", content, re.I)),
        "rejected_setups": len(re.findall(r"\[SMC-ENTRY-FILTER\] REJECTED", content, re.I)),
        "capital_guard_blocks": len(re.findall(r"\[SMC-GUARD\].*(?:blocked|halt|limit)", content, re.I)),
    }


def metrics(rows: list[dict[str, Any]]) -> dict[str, Any]:
    profits = [row["net_profit"] for row in rows]
    wins = [profit for profit in profits if profit > 0]
    losses = [profit for profit in profits if profit < 0]
    gross_win = sum(wins)
    gross_loss = abs(sum(losses))
    equity = 0.0
    peak = 0.0
    max_dd = 0.0
    for profit in profits:
        equity += profit
        peak = max(peak, equity)
        max_dd = max(max_dd, peak - equity)

    timestamps = [row["open_time"] for row in rows if row["open_time"]]
    timestamps += [row["close_time"] for row in rows if row["close_time"]]
    days = 0.0
    if len(timestamps) >= 2:
        days = max(0.0, (max(timestamps) - min(timestamps)).total_seconds() / 86400.0)

    spreads = [row["spread_points"] for row in rows if row["spread_points"] is not None]
    volumes = [row["volume"] for row in rows if row["volume"] is not None]
    realised_r = [row["realised_r"] for row in rows if row["realised_r"] is not None]
    return {
        "trades": len(rows),
        "net_profit": sum(profits),
        "win_rate_pct": (100.0 * len(wins) / len(rows)) if rows else None,
        "profit_factor": (gross_win / gross_loss) if gross_loss > 0 else (math.inf if gross_win > 0 else None),
        "expectancy": mean(profits) if profits else None,
        "closed_trade_drawdown": max_dd if rows else None,
        "trades_per_30_days": (len(rows) * 30.0 / days) if days > 0 else None,
        "avg_entry_spread_points": mean(spreads) if spreads else None,
        "avg_filled_volume": mean(volumes) if volumes else None,
        "avg_realised_r": mean(realised_r) if realised_r else None,
        "wins": len(wins),
        "losses": len(losses),
        "breakeven": len(rows) - len(wins) - len(losses),
        "first_open": min((t for t in timestamps), default=None),
        "last_close": max((row["close_time"] for row in rows if row["close_time"]), default=None),
    }


def fmt(value: Any, digits: int = 2) -> str:
    if value is None:
        return "n/a"
    if isinstance(value, float) and math.isinf(value):
        return "∞ (no losing trades)"
    if isinstance(value, datetime):
        return value.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(value, float):
        return f"{value:.{digits}f}"
    return str(value)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--c025", type=Path, required=True)
    parser.add_argument("--baseline-log", type=Path)
    parser.add_argument("--c025-log", type=Path)
    parser.add_argument("--output", type=Path, default=Path("forward-validation-report.md"))
    args = parser.parse_args()

    lanes = {
        "Baseline": (metrics(read_trades(args.baseline)), read_log(args.baseline_log)),
        "C_025": (metrics(read_trades(args.c025)), read_log(args.c025_log)),
    }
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
        "# SMC Forward Validation — Baseline vs C_025",
        "",
        "Metrics use closed trades in the supplied EA result journals. Closed-trade drawdown is calculated from the cumulative sequence of realised net P/L; it is not the account's intraday or floating-equity drawdown.",
        "",
        "| Metric | Baseline | C_025 |",
        "|---|---:|---:|",
    ]
    for label, key, digits in fields:
        cells = []
        for lane in ("Baseline", "C_025"):
            m = lanes[lane][0]
            value = (f"{m['wins']} / {m['losses']} / {m['breakeven']}" if key == "outcomes" else m[key])
            cells.append(fmt(value, digits))
        output.append(f"| {label} | {cells[0]} | {cells[1]} |")
    output.extend(["", "## Execution and signal journal events", ""])
    if args.baseline_log or args.c025_log:
        output.extend(["| Event | Baseline | C_025 |", "|---|---:|---:|"])
        event_keys = [
            ("Confirmed fill events", "confirmed_fill_events"),
            ("Broker order rejections", "broker_order_rejections"),
            ("Skipped-entry events", "skipped_entry_events"),
            ("Accepted setups", "accepted_setups"),
            ("Rejected setups", "rejected_setups"),
            ("Capital-guard blocks", "capital_guard_blocks"),
        ]
        for label, key in event_keys:
            vals = [str(lanes[name][1][key]) if lanes[name][1] is not None else "not supplied" for name in ("Baseline", "C_025")]
            output.append(f"| {label} | {vals[0]} | {vals[1]} |")
    else:
        output.append("No terminal logs were supplied; order rejection, skip and setup-event counts are not included.")
    output.extend([
        "",
        "## Interpretation limits",
        "",
        "- This report does not compute request-to-fill slippage: the current EA result journal records the filled entry price and spread, but not the pre-request quote.",
        "- It does not reconstruct floating or intraday account drawdown. Record those from each demo account's MT5 account history/equity curve.",
        "- Compare only periods where both accounts were online, correctly configured and trading the same broker symbol.",
        "- Do not change thresholds during the validation window. The EA default strong-CISD filter remains OFF.",
        "",
    ])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(output), encoding="utf-8")
    print(f"Report written: {args.output}")
    for name in ("Baseline", "C_025"):
        m = lanes[name][0]
        print(f"{name}: trades={m['trades']} net={fmt(m['net_profit'])} winrate={fmt(m['win_rate_pct'])}% PF={fmt(m['profit_factor'], 3)} closed_DD={fmt(m['closed_trade_drawdown'])}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
