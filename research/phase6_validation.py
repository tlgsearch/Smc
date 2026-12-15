#!/usr/bin/env python3
"""Analyse paired MT5 Strategy Tester runs from a manifest and closed-trade CSVs.
No trade outcomes are simulated or fabricated by this program.
"""
import argparse, bisect, csv, json, math, random, statistics
from collections import defaultdict
from datetime import datetime
from pathlib import Path

REQUIRED={"run_id","pair_id","variant","broker","account_currency","symbol","timeframe_pair",
"date_from","date_to","period_role","deposit","execution_model","spread_model",
"commission_model","slippage_model","costs_verified","ea_commit","trade_file"}
ROLES={"in_sample","validation","out_of_sample","walk_forward_train","walk_forward_test","sensitivity_oos","broker_validation"}

def num(v, default=None):
    try:
        x=float(str(v).replace(",",""))
        return x if math.isfinite(x) else default
    except (TypeError,ValueError):
        return default

def dt(v):
    v=(v or "").strip()
    if not v: return None
    for f in ("%Y.%m.%d %H:%M:%S","%Y.%m.%d %H:%M","%Y-%m-%d %H:%M:%S","%Y-%m-%d %H:%M","%Y-%m-%d"):
        try: return datetime.strptime(v,f)
        except ValueError: pass
    try: return datetime.fromisoformat(v.replace("Z","+00:00")).replace(tzinfo=None)
    except ValueError: return None

def yes(v): return str(v or "").strip().lower() in {"1","true","yes","y","verified"}

def read(path):
    with Path(path).open(newline="",encoding="utf-8-sig") as f: return list(csv.DictReader(f))

def write(path, rows):
    path=Path(path); path.parent.mkdir(parents=True,exist_ok=True)
    fields=list(rows[0]) if rows else []
    with path.open("w",newline="",encoding="utf-8") as f:
        w=csv.DictWriter(f,fieldnames=fields,extrasaction="ignore"); w.writeheader(); w.writerows(rows)

def norm_trade(r,m,line,errors):
    op,cl=dt(r.get("open_time")),dt(r.get("close_time"))
    direction=str(r.get("direction",r.get("type",""))).strip().upper()
    if direction in {"LONG","0","POSITION_TYPE_BUY","DEAL_TYPE_BUY"}: direction="BUY"
    elif direction in {"SHORT","1","POSITION_TYPE_SELL","DEAL_TYPE_SELL"}: direction="SELL"
    if direction not in {"BUY","SELL"}: direction="UNKNOWN"
    net=num(r.get("net_profit"))
    if net is None:
        gross=num(r.get("gross_profit"))
        if gross is not None:
            net=gross+(num(r.get("commission"),0) or 0)+(num(r.get("swap"),0) or 0)+(num(r.get("fees"),0) or 0)
        else:
            net=num(r.get("profit"))  # legacy SMC_Results.csv already stores net of commission/swap
    risk=num(r.get("risk_money")); rr=num(r.get("realised_r"))
    if rr is None and net is not None and risk and risk>0: rr=net/risk
    symbol=(r.get("symbol") or m.get("symbol") or "").strip()
    if not op or not cl or cl<op:
        errors.append(f"{m['run_id']} row {line}: invalid open/close time"); return None
    if not symbol or net is None or rr is None:
        errors.append(f"{m['run_id']} row {line}: missing symbol, net P/L or R multiple"); return None
    return {**m,"open_time":op,"close_time":cl,"year":cl.year,"symbol":symbol,"direction":direction,
      "net_profit":net,"realised_r":rr,"risk_money":risk,"gross_profit":num(r.get("gross_profit")),
      "commission":num(r.get("commission")),"swap":num(r.get("swap")),"fees":num(r.get("fees")),
      "entry_volume":num(r.get("entry_volume")),"entry_price":num(r.get("entry_price")),
      "exit_price":num(r.get("exit_price")),"market_regime":"","source_line":line}

def load_manifest(path,errors):
    rows=read(path)
    if not rows: errors.append("Manifest contains no runs."); return [],[]
    missing=REQUIRED-set(rows[0])
    if missing: errors.append("Manifest missing columns: "+", ".join(sorted(missing))); return [],[]
    runs=[]; trades=[]
    for raw in rows:
        m={k:(v or "").strip() for k,v in raw.items()}
        if not m.get("run_id") or m.get("variant") not in {"baseline","improved"}:
            errors.append(f"Invalid run_id/variant in manifest row {m.get('run_id')}"); continue
        if m.get("period_role") not in ROLES:
            errors.append(f"{m['run_id']}: unsupported period_role {m.get('period_role')}"); continue
        if not m.get("trade_file"): errors.append(f"{m['run_id']}: missing trade_file"); continue
        m["deposit"]=num(m.get("deposit"),0) or 0
        m["costs_verified_flag"]=yes(m.get("costs_verified"))
        runs.append(m)
        file=(Path(path).resolve().parent/m["trade_file"]).resolve()
        if not file.exists(): errors.append(f"{m['run_id']}: trade file not found: {file}"); continue
        for line,row in enumerate(read(file),2):
            x=norm_trade(row,m,line,errors)
            if x: trades.append(x)
    return runs,trades

def pf(values):
    win=sum(x for x in values if x>0); loss=-sum(x for x in values if x<0)
    return (math.inf if win>0 else 0) if loss==0 else win/loss

def dd_stats(ts,deposit):
    cash=float(deposit or 0); peak=cash; maxcash=maxpct=maxr=0.; er=rp=0.
    for t in ts:
        cash+=t["net_profit"]; peak=max(peak,cash); maxcash=max(maxcash,peak-cash)
        if peak>0: maxpct=max(maxpct,(peak-cash)/peak*100)
        er+=t["realised_r"]; rp=max(rp,er); maxr=max(maxr,rp-er)
    return maxcash,maxpct,maxr

def bootstrap(ts,n=1500,seed=20261215):
    months=defaultdict(list)
    for t in ts: months[t["close_time"].strftime("%Y-%m")].append(t["realised_r"])
    keys=sorted(months)
    if len(keys)<3:return None,None,None
    rng=random.Random(seed); samples=[]
    for _ in range(n):
        a=[]
        for _ in keys:a.extend(months[rng.choice(keys)])
        if a:samples.append(sum(a)/len(a))
    samples.sort()
    return samples[int(.025*(len(samples)-1))],samples[int(.975*(len(samples)-1))],sum(x>0 for x in samples)/len(samples)

def metrics(ts,deposit=0):
    ts=sorted(ts,key=lambda x:(x["close_time"],x["open_time"],x["run_id"]))
    if not ts:return {"trades":0,"wins":0,"win_rate_pct":0.,"profit_factor":0.,"net_profit":0.,
      "expectancy_r":0.,"total_r":0.,"max_drawdown_cash":0.,"max_drawdown_pct":0.,"max_drawdown_r":0.,
      "max_consecutive_losses":0,"expectancy_ci95_low":None,"expectancy_ci95_high":None,"bootstrap_p_positive":None}
    rs=[x["realised_r"] for x in ts]; ps=[x["net_profit"] for x in ts]
    wins=sum(x>0 for x in ps); cash,pct,dr=dd_stats(ts,deposit)
    streak=best=0
    for x in ps: streak=streak+1 if x<0 else 0; best=max(best,streak)
    lo,hi,p=bootstrap(ts)
    return {"trades":len(ts),"wins":wins,"win_rate_pct":100*wins/len(ts),"profit_factor":pf(rs),"money_profit_factor":pf(ps),
      "net_profit":sum(ps),"expectancy_r":statistics.mean(rs),"total_r":sum(rs),
      "max_drawdown_cash":cash,"max_drawdown_pct":pct,"max_drawdown_r":dr,
      "max_consecutive_losses":best,"expectancy_ci95_low":lo,"expectancy_ci95_high":hi,"bootstrap_p_positive":p}

def groups(ts,keys,deposits):
    d=defaultdict(list)
    for t in ts:d[tuple(t.get(k,"") for k in keys)].append(t)
    out=[]
    for key,items in sorted(d.items(),key=lambda x:tuple(str(z) for z in x[0])):
        row=dict(zip(keys,key))
        row.update(metrics(items,0.0))
        # Pooled groups can contain separate tester runs. Report the worst
        # single-run percent drawdown rather than inventing a combined account.
        by_run=defaultdict(list)
        for trade in items: by_run[trade["run_id"]].append(trade)
        row["max_drawdown_pct"]=max(
            (metrics(v,deposits.get(k,0.0))["max_drawdown_pct"] for k,v in by_run.items()),
            default=0.0
        )
        row["max_drawdown_r"]=max(
            (metrics(v,deposits.get(k,0.0))["max_drawdown_r"] for k,v in by_run.items()),
            default=0.0
        )
        row["run_count"]=len(by_run)
        out.append(row)
    return out

def paired(ts,deposits):
    d=defaultdict(list)
    for t in ts:
        if t["period_role"] in {"out_of_sample","validation","walk_forward_test"}:
            d[(t["pair_id"],t["period_role"],t["symbol"],t["timeframe_pair"])].append(t)
    out=[]
    for (pid,role,sym,tf),items in d.items():
        v=defaultdict(list)
        for t in items:v[t["variant"]].append(t)
        if not v["baseline"] or not v["improved"]:continue
        b=metrics(v["baseline"],statistics.mean([deposits.get(x["run_id"],0) for x in v["baseline"]]))
        i=metrics(v["improved"],statistics.mean([deposits.get(x["run_id"],0) for x in v["improved"]]))
        out.append({"pair_id":pid,"period_role":role,"symbol":sym,"timeframe_pair":tf,
          "baseline_trades":b["trades"],"improved_trades":i["trades"],
          "baseline_expectancy_r":b["expectancy_r"],"improved_expectancy_r":i["expectancy_r"],
          "delta_expectancy_r":i["expectancy_r"]-b["expectancy_r"],
          "baseline_pf":b["profit_factor"],"improved_pf":i["profit_factor"],
          "baseline_net":b["net_profit"],"improved_net":i["net_profit"],
          "baseline_dd_pct":b["max_drawdown_pct"],"improved_dd_pct":i["max_drawdown_pct"]})
    return sorted(out,key=lambda x:(x["period_role"],x["symbol"],x["pair_id"]))

def quantile(vals,q):
    vals=sorted(vals)
    if not vals:return None
    p=(len(vals)-1)*q; a=int(math.floor(p)); b=int(math.ceil(p))
    return vals[a] if a==b else vals[a]*(b-p)+vals[b]*(p-a)

def add_regimes(trades,bars_file,errors):
    if not bars_file:return False
    grouped=defaultdict(list)
    for r in read(bars_file):
        sym=(r.get("symbol") or "").strip(); tm=dt(r.get("time") or r.get("bar_time"))
        hi,lo,cl=num(r.get("high")),num(r.get("low")),num(r.get("close"))
        if sym and tm and hi is not None and lo is not None and cl and cl>0:
            grouped[sym].append((tm,hi,lo,cl))
    lookup={}
    for sym,bars in grouped.items():
        bars.sort(key=lambda x:x[0]); cls=[x[3] for x in bars]; tr=[]
        for i,x in enumerate(bars):
            pc=cls[i-1] if i else x[3]
            tr.append(max(x[1]-x[2],abs(x[1]-pc),abs(x[2]-pc)))
        values=[]; vol=[]; eff=[]
        for i in range(len(bars)):
            if i<20:values.append(None);continue
            v=statistics.mean(tr[i-19:i+1])/cls[i]*100
            path=sum(abs(cls[j]-cls[j-1]) for j in range(i-19,i+1))
            e=abs(cls[i]-cls[i-20])/path if path else 0.
            values.append((v,e));vol.append(v);eff.append(e)
        if len(vol)<60:continue
        vlo,vhi=quantile(vol,.25),quantile(vol,.75); elo,ehi=quantile(eff,.25),quantile(eff,.75)
        times=[];labels=[]
        for i,val in enumerate(values):
            if val is None:continue
            v,e=val; vs="high_vol" if v>=vhi else ("low_vol" if v<=vlo else "mid_vol")
            es="trending" if e>=ehi else ("ranging" if e<=elo else "mixed")
            times.append(bars[i][0]);labels.append(vs+"_"+es)
        lookup[sym]=(times,labels)
    for t in trades:
        pair=lookup.get(t["symbol"])
        if pair:
            idx=bisect.bisect_right(pair[0],t["open_time"])-1
            if idx>=0:t["market_regime"]=pair[1][idx]
    return bool(lookup)

def sensitivity_rows(ts):
    d=defaultdict(list)
    for t in ts:
        p=t.get("sensitivity_parameter","")
        if t["period_role"]=="sensitivity_oos" and p:
            d[(t["variant"],t["broker"],t["symbol"],t["timeframe_pair"],p)].append(t)
    out=[]
    for (variant,broker,sym,timeframe,param),items in sorted(d.items()):
        vals=defaultdict(list)
        for x in items:vals[str(x.get("sensitivity_value","")).strip()].append(x)
        ordered=[]
        for val,arr in vals.items():ordered.append((num(val),val,metrics(arr)))
        ordered.sort(key=lambda x:(x[0] is None,x[0] if x[0] is not None else x[1]))
        adjacent=sum(1 for a,b in zip(ordered,ordered[1:]) if a[2]["expectancy_r"]>0 and b[2]["expectancy_r"]>0 and a[2]["profit_factor"]>1 and b[2]["profit_factor"]>1)
        out.append({"variant":variant,"broker":broker,"symbol":sym,"timeframe_pair":timeframe,"parameter":param,"tested_values":len(ordered),
          "positive_values":sum(x[2]["expectancy_r"]>0 and x[2]["profit_factor"]>1 for x in ordered),
          "adjacent_positive_pairs":adjacent,"values":"|".join(x[1] for x in ordered)})
    return out

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--manifest",required=True);ap.add_argument("--out",required=True)
    ap.add_argument("--bars",default="");ap.add_argument("--min-oos-trades",type=int,default=100)
    ap.add_argument("--min-xau-oos-trades",type=int,default=50);ap.add_argument("--min-direction-trades",type=int,default=30)
    ap.add_argument("--min-walk-forward-folds",type=int,default=4)
    ap.add_argument("--max-oos-drawdown-pct",type=float,default=None,
                    help="Pre-registered maximum acceptable drawdown; needed for full GO")
    a=ap.parse_args(); manifest=Path(a.manifest).resolve(); out=Path(a.out).resolve();out.mkdir(parents=True,exist_ok=True)
    errors=[];runs,trades=load_manifest(manifest,errors)
    regime_ok=add_regimes(trades,a.bars,errors) if a.bars else False
    deposits={r["run_id"]:r["deposit"] for r in runs}
    summary=[]
    for r in runs:
        ts=[t for t in trades if t["run_id"]==r["run_id"]]
        row={k:r.get(k,"") for k in ("run_id","pair_id","variant","broker","symbol","timeframe_pair","period_role","ea_commit","execution_model","spread_model","commission_model","slippage_model","costs_verified")}
        row.update(metrics(ts,r["deposit"]))
        summary.append(row)
    write(out/"run_summary.csv",summary)
    pairs=paired(trades,deposits);write(out/"paired_comparison.csv",pairs)
    directions=groups(trades,["run_id","variant","broker","symbol","timeframe_pair","period_role","direction"],deposits);write(out/"buy_sell_comparison.csv",directions)
    years=groups(trades,["variant","broker","symbol","timeframe_pair","period_role","year"],deposits);write(out/"calendar_year_comparison.csv",years)
    sens=sensitivity_rows(trades);write(out/"parameter_sensitivity.csv",sens)
    wf=[x for x in pairs if x["period_role"]=="walk_forward_test"];write(out/"walk_forward_comparison.csv",wf)
    broker=groups(trades,["variant","broker","symbol","timeframe_pair","period_role"],deposits);write(out/"broker_comparison.csv",broker)
    regimes=groups([x for x in trades if x["market_regime"]],["variant","broker","symbol","period_role","market_regime"],deposits) if regime_ok else []
    write(out/"market_regime_comparison.csv",regimes)

    oos=[x for x in trades if x["period_role"]=="out_of_sample"]
    imp=[x for x in oos if x["variant"]=="improved"];base=[x for x in oos if x["variant"]=="baseline"]
    depimp=statistics.mean([deposits.get(x["run_id"],0) for x in imp]) if imp else 0
    depbase=statistics.mean([deposits.get(x["run_id"],0) for x in base]) if base else 0
    im=metrics(imp,depimp);bm=metrics(base,depbase)
    # Separate Strategy Tester runs do not form one synthetic equity curve.
    # Use the worst single-run percentage drawdown for the risk-budget gate.
    def worst_run_dd(items, deposits):
        by_run=defaultdict(list)
        for trade in items: by_run[trade["run_id"]].append(trade)
        return max((metrics(v,deposits.get(k,0.0))["max_drawdown_pct"] for k,v in by_run.items()),default=0.0)
    im["max_drawdown_pct"]=worst_run_dd(imp,deposits)
    bm["max_drawdown_pct"]=worst_run_dd(base,deposits)
    xau=[x for x in imp if x["symbol"].upper().startswith("XAU")]
    xau_buy=[x for x in xau if x["direction"]=="BUY"]
    xau_sell=[x for x in xau if x["direction"]=="SELL"]
    buy=[x for x in imp if x["direction"]=="BUY"];sell=[x for x in imp if x["direction"]=="SELL"]
    po=[x for x in pairs if x["period_role"]=="out_of_sample"]
    better=[x for x in po if x["delta_expectancy_r"]>0]
    wfimp=[x for x in wf if x["improved_trades"]>0]
    wfpos=[x for x in wfimp if x["improved_expectancy_r"]>0]
    wfb=[x for x in wfimp if x["delta_expectancy_r"]>0]
    pct=lambda x,n: len(x)/len(n) if n else 0.
    costs=bool(runs) and all(r["costs_verified_flag"] and r.get("execution_model") and r.get("spread_model") and r.get("commission_model") and r.get("slippage_model") for r in runs)
    senseok=bool(sens) and all(x["tested_values"]>=3 and x["adjacent_positive_pairs"]>=1 for x in sens)
    broker_count=len({r["broker"] for r in runs if r["period_role"] in {"out_of_sample","broker_validation"} and r["broker"]})
    unknown_direction=[x for x in oos if x["direction"]=="UNKNOWN"]
    checks={
      "trade_export_integrity":{"pass":bool(runs) and bool(trades) and not errors and not unknown_direction,
        "manifest_runs":len(runs),"trade_rows":len(trades),"errors":len(errors),"unknown_direction_rows":len(unknown_direction)},
      "cost_models_verified":{"pass":costs,"detail":"tester model, spread, commission and slippage documented for every run"},
      "minimum_improved_oos_trades":{"pass":len(imp)>=a.min_oos_trades,"actual":len(imp),"required":a.min_oos_trades},
      "separate_xauusd_oos_sample":{"pass":len(xau)>=a.min_xau_oos_trades,"actual":len(xau),"required":a.min_xau_oos_trades},
      "xauusd_buy_and_sell_sample":{"pass":len(xau_buy)>=a.min_direction_trades and len(xau_sell)>=a.min_direction_trades,
        "buy":len(xau_buy),"sell":len(xau_sell),"required_each":a.min_direction_trades},
      "both_directions_have_sample":{"pass":len(buy)>=a.min_direction_trades and len(sell)>=a.min_direction_trades,"buy":len(buy),"sell":len(sell),"required_each":a.min_direction_trades},
      "positive_improved_oos_expectancy":{"pass":bool(imp) and im["expectancy_r"]>0,"expectancy_r":im["expectancy_r"]},
      "improved_oos_profit_factor_above_one":{"pass":bool(imp) and im["profit_factor"]>1,"profit_factor":im["profit_factor"]},
      "matched_oos_improvement":{"pass":bool(po) and pct(better,po)>=.60 and sum(x["delta_expectancy_r"] for x in po)>0,"positive_pair_fraction":pct(better,po),"pairs":len(po)},
      "walk_forward_stability":{"pass":len(wfimp)>=a.min_walk_forward_folds and pct(wfpos,wfimp)>=.60 and pct(wfb,wfimp)>=.60,"folds":len(wfimp),"positive_fraction":pct(wfpos,wfimp),"beats_baseline_fraction":pct(wfb,wfimp)},
      "parameter_sensitivity_plateau":{"pass":senseok,"groups":len(sens)},
      "multiple_calendar_years":{"pass":len({x["year"] for x in trades})>=3,"years":sorted({x["year"] for x in trades})},
      "drawdown_within_preregistered_budget":{"pass":a.max_oos_drawdown_pct is not None and im["max_drawdown_pct"]<=a.max_oos_drawdown_pct,"actual_pct":im["max_drawdown_pct"],"budget_pct":a.max_oos_drawdown_pct},
      "cross_broker_comparison":{"pass":broker_count>=2,"status":"available" if broker_count>=2 else "not_available","brokers":broker_count},
      "ohlc_regime_analysis":{"pass":regime_ok and bool(regimes),"status":"available" if regime_ok and regimes else "bars_not_supplied_or_insufficient"},
    }
    core=[k for k in checks if k not in {"cross_broker_comparison","ohlc_regime_analysis"}]
    core_pass=all(checks[k]["pass"] for k in core)
    full_optional=checks["cross_broker_comparison"]["pass"] and checks["ohlc_regime_analysis"]["pass"]
    verdict="PASS_REVIEW_REQUIRED" if core_pass and full_optional else ("CONDITIONAL" if core_pass else "NOT_PASSED")
    status={"verdict":verdict,"baseline_oos":bm,"improved_oos":im,"checks":checks,"data_errors":errors,
      "notes":["This script analyses imported MT5 results; it does not run MetaTrader 5.",
      "A pass is not permission for live trading. Manually inspect the raw reports and approve the risk budget.",
      "Direction results are reported separately; do not disable BUY or SELL from a small sample."]}
    def json_safe(value):
        if isinstance(value,dict): return {k:json_safe(v) for k,v in value.items()}
        if isinstance(value,list): return [json_safe(v) for v in value]
        if isinstance(value,float) and not math.isfinite(value):
            return "Infinity" if value>0 else "NaN"
        return value
    (out/"validation_status.json").write_text(json.dumps(json_safe(status),indent=2,allow_nan=False),encoding="utf-8")
    lines=["# Phase 6 — Backtesting and Strategy Validation","",f"**Status: {verdict}**","",
      "Generated from the run manifest and imported closed-trade exports; no trades are simulated.","",
      "| Metric | Baseline | Improved Phase 2–5 |","|---|---:|---:|",
      "| PF is calculated on realized R; money PF and per-run money results are in the CSV exports. | | |",
      f"| Trades | {bm['trades']} | {im['trades']} |",f"| Win rate | {bm['win_rate_pct']:.2f}% | {im['win_rate_pct']:.2f}% |",
      f"| Profit factor | {bm['profit_factor']:.3f} | {im['profit_factor']:.3f} |",
      f"| Expectancy | {bm['expectancy_r']:.4f} R | {im['expectancy_r']:.4f} R |",
      f"| Net profit | {bm['net_profit']:.2f} | {im['net_profit']:.2f} |",
      f"| Maximum drawdown | {bm['max_drawdown_pct']:.2f}% | {im['max_drawdown_pct']:.2f}% |","",
      "## Mandatory checks","","| Check | Result | Evidence |","|---|---|---|"]
    for k,v in checks.items():
        detail=", ".join(f"{a}={b}" for a,b in v.items() if a!="pass")
        lines.append(f"| {k} | {'PASS' if v['pass'] else 'NOT MET'} | {detail} |")
    lines += ["","## XAUUSD and direction","",f"XAUUSD OOS trades: {len(xau)} (BUY {len(xau_buy)}, SELL {len(xau_sell)}); all-symbol BUY OOS trades: {len(buy)}; SELL: {len(sell)}.",
      "See buy_sell_comparison.csv for per-symbol, per-run and per-direction results.","",
      "Net currency P/L in this pooled table is the sum across independent tester runs, not a combined live-portfolio curve.","",
      "## Additional evidence","","See paired_comparison.csv, calendar_year_comparison.csv, walk_forward_comparison.csv, parameter_sensitivity.csv, broker_comparison.csv, and market_regime_comparison.csv.","",
      "## Data quality",""]
    lines += [f"- {x}" for x in errors] if errors else ["- No file/schema errors were reported."]
    lines += ["","Before any live decision, inspect the original MT5 reports, modelling quality, deal exports, cost configuration, symbol contract specifications and account risk limits."]
    (out/"REPORT.md").write_text("\n".join(lines)+"\n",encoding="utf-8")
    print(json.dumps({"verdict":verdict,"runs":len(runs),"trades":len(trades),"paired":len(pairs),"errors":len(errors),"output":str(out)},indent=2))

if __name__=="__main__": main()
