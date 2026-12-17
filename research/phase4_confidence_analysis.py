#!/usr/bin/env python3
"""Analyse completed SMC trades against entry confidence and market context."""
from __future__ import annotations
import argparse, csv
from collections import defaultdict
from datetime import datetime
from pathlib import Path
from typing import Iterable, Mapping, Sequence

REQUIRED_COLUMNS = {"open_time","close_time","direction","confidence_score","server_session_bucket","realised_r","net_profit","market_trend","atr_ratio","volatility_band"}
SCORE_BUCKETS = (("0-59.9",0.0,60.0),("60-69.9",60.0,70.0),("70-79.9",70.0,80.0),("80-89.9",80.0,90.0),("90-100",90.0,100.0000001))
THRESHOLDS = (0,50,55,60,65,70,75,80,85,90)

def parse_number(value: str) -> float:
    number=float(value)
    if not (float("-inf") < number < float("inf")): raise ValueError("non-finite number")
    return number

def parse_time(value: str) -> datetime:
    for fmt in ("%Y.%m.%d %H:%M:%S","%Y.%m.%d %H:%M","%Y-%m-%d %H:%M:%S","%Y-%m-%dT%H:%M:%S"):
        try: return datetime.strptime((value or "").strip(),fmt)
        except ValueError: pass
    raise ValueError("unsupported timestamp")

def normalize_row(raw: Mapping[str,str], line_number: int=0) -> dict:
    missing=REQUIRED_COLUMNS.difference(raw.keys())
    if missing: raise ValueError("journal is missing columns: "+", ".join(sorted(missing)))
    try:
        opened=parse_time(raw["open_time"]); closed=parse_time(raw["close_time"])
        score=parse_number(raw["confidence_score"]); r=parse_number(raw["realised_r"]); net=parse_number(raw["net_profit"])
    except (ValueError,TypeError) as exc: raise ValueError(f"row {line_number}: invalid required value ({exc})") from exc
    if closed<opened: raise ValueError(f"row {line_number}: close_time precedes open_time")
    if not 0<=score<=100: raise ValueError(f"row {line_number}: confidence_score outside 0..100")
    metadata_status=(raw.get("metadata_status") or "").strip() or "unknown"
    # Restart recovery without persisted entry metadata must not be mistaken
    # for a genuine zero-score trade in score-band or threshold analysis.
    score_available=metadata_status not in ("recovered_incomplete","unavailable")
    direction=(raw.get("direction") or "").strip().upper()
    if direction not in ("BUY","SELL"): raise ValueError(f"row {line_number}: direction must be BUY or SELL")
    ratio_text=(raw.get("atr_ratio") or "").strip()
    ratio=parse_number(ratio_text) if ratio_text else None
    if ratio is not None and ratio<=0: ratio=None
    volatility=(raw.get("volatility_band") or "").strip().lower()
    if volatility not in ("low","normal","high"): volatility="unavailable"
    trend=(raw.get("market_trend") or "").strip().lower()
    if trend not in ("bullish","bearish"): trend="neutral_or_unfiltered"
    return {"open_time":opened,"close_time":closed,"direction":direction,"score":score if score_available else None,
            "session":(raw.get("server_session_bucket") or "").strip() or "unknown",
            "realised_r":r,"net_profit":net,"market_trend":trend,"atr_ratio":ratio,
            "volatility_band":volatility,"metadata_status":metadata_status,
            "symbol":(raw.get("symbol") or "").strip() or "unknown"}

def score_bucket(score: float|None) -> str:
    if score is None: return "unavailable"
    for label,low,high in SCORE_BUCKETS:
        if low<=score<high: return label
    return "invalid"

def volatility_bucket(ratio: float|None) -> str:
    if ratio is None or ratio<=0: return "unavailable"
    if ratio<0.8: return "low"
    if ratio<=1.2: return "normal"
    return "high"

def trade_metrics(rows: Sequence[Mapping]) -> dict:
    ordered=sorted(rows,key=lambda x:x["close_time"]); count=len(ordered)
    if not count:
        return {"trades":0,"wins":0,"losses":0,"breakeven":0,"win_rate_pct":0.0,"net_profit":0.0,
                "profit_factor_r":0.0,"expectancy_r":0.0,"average_r":0.0,"max_drawdown_r":0.0,"scored_trades":0,"average_score":0.0}
    rs=[float(x["realised_r"]) for x in ordered]
    positive=sum(v for v in rs if v>0); negative=-sum(v for v in rs if v<0)
    wins=sum(v>0 for v in rs); losses=sum(v<0 for v in rs); breakeven=count-wins-losses
    cumulative=peak=max_dd=0.0
    for value in rs:
        cumulative+=value; peak=max(peak,cumulative); max_dd=max(max_dd,peak-cumulative)
    pf=positive/negative if negative>0 else (float("inf") if positive>0 else 0.0)
    avg=sum(rs)/count
    return {"trades":count,"wins":wins,"losses":losses,"breakeven":breakeven,"win_rate_pct":wins/count*100,
            "net_profit":sum(float(x["net_profit"]) for x in ordered),"profit_factor_r":pf,
            "expectancy_r":avg,"average_r":avg,"max_drawdown_r":max_dd,
            "scored_trades":sum(x["score"] is not None for x in ordered),
            "average_score":sum(float(x["score"]) for x in ordered if x["score"] is not None)/
                            max(1,sum(x["score"] is not None for x in ordered))}

def grouped_rows(rows: Sequence[Mapping], field: str) -> list[dict]:
    groups=defaultdict(list)
    for row in rows:
        value=score_bucket(row["score"]) if field=="score" else row[field]
        groups[str(value)].append(row)
    return [{"group":name,**trade_metrics(group)} for name,group in sorted(groups.items())]

def chronological_split(rows: Sequence[Mapping], fraction: float=0.70):
    if not 0<fraction<1: raise ValueError("split fraction must be between zero and one")
    ordered=sorted(rows,key=lambda x:x["close_time"]); pivot=int(len(ordered)*fraction)
    if len(ordered)>1: pivot=min(max(pivot,1),len(ordered)-1)
    return ordered[:pivot],ordered[pivot:]

def threshold_sweep(rows: Sequence[Mapping], thresholds: Iterable[float]=THRESHOLDS) -> list[dict]:
    train,holdout=chronological_split(rows); result=[]
    for threshold in thresholds:
        for sample,subset in (("all",rows),("chronological_train",train),("chronological_holdout",holdout)):
            selected=list(subset) if threshold==0 else [x for x in subset if x["score"] is not None and x["score"]>=threshold]
            metrics=trade_metrics(selected)
            result.append({"threshold":threshold,"sample":sample,"trades":metrics["trades"],
                "win_rate_pct":metrics["win_rate_pct"],"profit_factor_r":metrics["profit_factor_r"],
                "expectancy_r":metrics["expectancy_r"],"net_profit":metrics["net_profit"],
                "max_drawdown_r":metrics["max_drawdown_r"]})
    return result

def load_journal(path: Path) -> tuple[list[dict],int]:
    if not path.is_file(): raise FileNotFoundError(f"trade journal not found: {path}")
    with path.open("r",newline="",encoding="utf-8-sig") as stream:
        reader=csv.DictReader(stream)
        if reader.fieldnames is None: raise ValueError("trade journal is empty or has no CSV header")
        missing=REQUIRED_COLUMNS.difference(reader.fieldnames)
        if missing: raise ValueError("journal schema is not Phase 4 compatible; missing: "+", ".join(sorted(missing)))
        rows=[]
        for line,raw in enumerate(reader,2):
            if raw and any((v or "").strip() for v in raw.values()): rows.append(normalize_row(raw,line))
    return rows,len(rows)

def write_csv(path: Path, rows: Sequence[Mapping]) -> None:
    if not rows:
        path.write_text("group,trades,wins,losses,breakeven,win_rate_pct,net_profit,profit_factor_r,expectancy_r,average_r,max_drawdown_r,average_score\n",encoding="utf-8")
        return
    with path.open("w",newline="",encoding="utf-8") as stream:
        writer=csv.DictWriter(stream,fieldnames=list(rows[0].keys())); writer.writeheader(); writer.writerows(rows)

def fmt(value: float) -> str:
    return "infinity" if value==float("inf") else f"{value:.3f}"

def markdown_table(rows: Sequence[Mapping], columns: Sequence[tuple[str,str]]) -> str:
    if not rows: return "_No completed trades in this group._"
    head="| "+" | ".join(label for _,label in columns)+" |"
    rule="| "+" | ".join("---" for _ in columns)+" |"
    body=[]
    for row in rows:
        cells=[fmt(value) if isinstance((value:=row.get(key,"")),float) else str(value) for key,_ in columns]
        body.append("| "+" | ".join(cells)+" |")
    return "\n".join([head,rule,*body])

def build_report(rows: Sequence[Mapping], source: str):
    score_rows=grouped_rows(rows,"score"); direction=grouped_rows(rows,"direction")
    session=grouped_rows(rows,"session"); volatility=grouped_rows(rows,"volatility_band")
    trend=grouped_rows(rows,"market_trend")
    by_direction_score=[]
    for side in ("BUY","SELL"):
        for label,low,high in SCORE_BUCKETS:
            subset=[x for x in rows if x["direction"]==side and x["score"] is not None and low<=x["score"]<high]
            by_direction_score.append({"direction":side,"score_band":label,**trade_metrics(subset)})
        unavailable=[x for x in rows if x["direction"]==side and x["score"] is None]
        by_direction_score.append({"direction":side,"score_band":"unavailable",**trade_metrics(unavailable)})
    sweep=threshold_sweep(rows); train,holdout=chronological_split(rows); overall=trade_metrics(rows)
    report=[
        "# Phase 4 — Confidence score performance","",f"Source: {source}. Completed trades: **{overall['trades']}**.","",
        "This is descriptive analysis of closed trades. realised_r and net profit include recorded costs. "
        "The chronological split uses the first 70% of closed trades as a research segment and the last 30% as holdout; "
        "the holdout is not independent if it overlaps periods already used for parameter selection or review.","",
        "## Overall","",
        markdown_table([overall],[("trades","Trades"),("wins","Wins"),("losses","Losses"),("breakeven","BE"),
          ("win_rate_pct","Win %"),("net_profit","Net"),("profit_factor_r","PF (R)"),("expectancy_r","Expectancy R"),
          ("max_drawdown_r","Max DD R"),("average_score","Avg score")]),"",
        f"Chronological research/holdout sample: **{len(train)} / {len(holdout)}** trades.","",
        "## Score bands","",markdown_table(score_rows,[("group","Score"),("trades","Trades"),("win_rate_pct","Win %"),
          ("profit_factor_r","PF (R)"),("expectancy_r","Avg R"),("net_profit","Net"),("max_drawdown_r","Max DD R")]),"",
        "## BUY and SELL separately","",markdown_table(direction,[("group","Direction"),("trades","Trades"),
          ("win_rate_pct","Win %"),("profit_factor_r","PF (R)"),("expectancy_r","Avg R"),("net_profit","Net")]),"",
        "### Direction by score band","",markdown_table(by_direction_score,[("direction","Direction"),("score_band","Score"),
          ("trades","Trades"),("win_rate_pct","Win %"),("profit_factor_r","PF (R)"),("expectancy_r","Avg R")]),"",
        "## Trading session (broker server time)","",markdown_table(session,[("group","Session"),("trades","Trades"),
          ("win_rate_pct","Win %"),("profit_factor_r","PF (R)"),("expectancy_r","Avg R")]),"",
        "## Market volatility","",
        "Buckets use closed-bar ATR divided by the preceding average ATR: low <0.8, normal 0.8–1.2, high >1.2. These are diagnostics, not entry rules.","",
        markdown_table(volatility,[("group","Volatility"),("trades","Trades"),("win_rate_pct","Win %"),
          ("profit_factor_r","PF (R)"),("expectancy_r","Avg R")]),"",
        "## Trend direction","",
        "Trend direction is the sign of the existing signed OB-timeframe displacement score. Neutral/unfiltered means no signed trend direction was available.","",
        markdown_table(trend,[("group","Trend"),("trades","Trades"),("win_rate_pct","Win %"),
          ("profit_factor_r","PF (R)"),("expectancy_r","Avg R")]),"",
        "## Optional minimum-score sensitivity","",
        "The following fixed thresholds are evaluated on all trades and on chronological research/holdout samples. No threshold is selected automatically. Review holdout sample size, expectancy, drawdown and stability before considering a restriction.","",
        markdown_table([x for x in sweep if x["sample"]!="all"],[("threshold","Minimum score"),("sample","Sample"),
          ("trades","Trades"),("win_rate_pct","Win %"),("profit_factor_r","PF (R)"),("expectancy_r","Avg R"),
          ("net_profit","Net"),("max_drawdown_r","Max DD R")]),"",
        "## Interpretation safeguards","",
        "- This report does not prove that a higher score predicts a better trade.",
        "- Small groups are descriptive only; do not adopt a threshold from a handful of observations.",
        "- A threshold must improve genuinely unseen out-of-sample results versus the unchanged baseline, with adequate trade counts and acceptable drawdown.",
        "- The minimum confidence score input remains disabled by default. Existing score weights and baseline behaviour are unchanged.",
        "- Missing volatility data and neutral/unfiltered trend must not be interpreted as measured market states.",
        "- Trades recovered after restart without saved entry metadata remain in overall returns but are excluded from score bands and non-zero threshold tests.",""
    ]
    breakdowns={"score_bands":score_rows,
      "scenario_breakdowns":[{"dimension":dim,**row} for dim,group in
        (("direction",direction),("session",session),("volatility",volatility),("trend",trend)) for row in group],
      "threshold_sweep":sweep}
    return "\n".join(report),breakdowns

def main(argv: Sequence[str]|None=None) -> int:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("journal",nargs="?",default="SMC_Results_v3.csv")
    parser.add_argument("--output-dir",default="phase4-confidence-report")
    args=parser.parse_args(argv); source=Path(args.journal); output=Path(args.output_dir)
    try:
        rows,_=load_journal(source)
        if not rows: raise ValueError("journal contains no completed trades")
        report,parts=build_report(rows,str(source)); output.mkdir(parents=True,exist_ok=True)
        (output/"phase4-confidence-summary.md").write_text(report,encoding="utf-8")
        write_csv(output/"phase4-score-bands.csv",parts["score_bands"])
        write_csv(output/"phase4-scenario-breakdowns.csv",parts["scenario_breakdowns"])
        write_csv(output/"phase4-threshold-sweep.csv",parts["threshold_sweep"])
    except (OSError,ValueError) as exc: parser.error(str(exc))
    print(f"PASS: analysed {len(rows)} closed trades; report written to {output}")
    return 0

if __name__=="__main__": raise SystemExit(main())
