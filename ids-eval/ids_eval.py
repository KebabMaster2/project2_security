#!/usr/bin/env python3
"""ISCXIDS2012 evaluation: fixed-threshold rules, Random Forest, and optionally Suricata alerts.
Labels come from <Tag>; the attack CATEGORY is inferred from the capture day in the file name."""
import argparse, json, re
from collections import defaultdict, deque
from datetime import datetime
from pathlib import Path
import numpy as np, pandas as pd
from lxml import etree
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import confusion_matrix
from sklearn.model_selection import StratifiedGroupKFold

CATEGORY = {"SunJun13": "infiltration", "MonJun14": "http-dos", "TueJun15": "ddos-irc-botnet",
            "ThuJun17": "ssh-bruteforce", "SatJun12": "labelled-day-category-unverified", "WedJun16": "normal-day"}
NUM = ["totalSourceBytes", "totalDestinationBytes", "totalSourcePackets", "totalDestinationPackets", "sourcePort", "destinationPort"]

def parse(path):
    rows = []
    for _, el in etree.iterparse(str(path), events=("end",), recover=True, huge_tree=True):
        if el.find("Tag") is None:
            continue
        g = lambda k: (el.findtext(k) or "").strip()
        rows.append({**{k: float(g(k) or 0) for k in NUM}, "src": g("source"), "dst": g("destination"),
                     "proto": g("protocolName"), "direction": g("direction"),
                     "start": g("startDateTime"), "stop": g("stopDateTime"), "y": int(g("Tag").lower() == "attack")})
        el.clear()
        while el.getprevious() is not None:
            del el.getparent()[0]
    df = pd.DataFrame(rows)
    if df.empty:
        raise SystemExit(f"no <Tag> records in {path}")
    day = re.search(r"(Fri|Sat|Sun|Mon|Tue|Wed|Thu)Jun\d\d", path.name)
    df["file"], df["category"] = path.name, CATEGORY.get(day.group(0) if day else "", "unknown")
    df["start"], df["stop"] = pd.to_datetime(df.start), pd.to_datetime(df.stop)
    df["duration"] = (df.stop - df.start).dt.total_seconds().clip(lower=0)
    return df.sort_values("start").reset_index(drop=True)

def window_counts(df, keys, window=60):
    """Causal count of flows with the same key in the preceding 60 s (no labels, no future data)."""
    q, out = defaultdict(deque), np.zeros(len(df))
    t = (df.start - df.start.min()).dt.total_seconds().to_numpy()
    for i, k in enumerate(zip(*(df[c] for c in keys))):
        d = q[k]; d.append(t[i])
        while d[0] < t[i] - window:
            d.popleft()
        out[i] = len(d)
    return out

def features(df):
    df["pair_60s"] = window_counts(df, ["src", "dst", "destinationPort"])
    df["src_60s"] = window_counts(df, ["src"])
    df["dst_60s"] = window_counts(df, ["dst", "destinationPort"])
    X = df[NUM + ["duration", "pair_60s", "src_60s", "dst_60s"]].drop(columns=["sourcePort"]).copy()
    X["bytes_per_pkt"] = df.totalSourceBytes / df.totalSourcePackets.clip(lower=1)
    for p in ["tcp_ip", "udp_ip", "icmp_ip"]:
        X[p] = (df.proto == p).astype(int)
    return X          # IP addresses deliberately excluded: the model must not memorise attacker hosts

def rules(df):
    """Thresholds chosen before looking at results; do not tune them on the test data."""
    ssh = (df.destinationPort == 22) & (df.pair_60s > 10)
    dos = (df.destinationPort == 80) & ((df.pair_60s > 100) | ((df.duration > 120) & (df.totalDestinationBytes < 1000)))
    irc = df.destinationPort.isin([6667, 6697])
    scan = (df.src_60s > 300) & (df.totalDestinationPackets <= 2)
    return (ssh | dos | irc | scan).astype(int).to_numpy()

def suricata(df, eve, tz_offset_h, slack=5):
    """Flow flagged if an alert shares its endpoints (either direction) inside the flow's time span."""
    idx = defaultdict(list)
    for line in open(eve):
        e = json.loads(line)
        if e.get("event_type") == "alert":
            ts = datetime.strptime(e["timestamp"], "%Y-%m-%dT%H:%M:%S.%f%z").timestamp() + tz_offset_h * 3600
            idx[frozenset([(e["src_ip"], e.get("src_port", 0)), (e["dest_ip"], e.get("dest_port", 0))])].append(ts)
    epoch = lambda s: (s - pd.Timestamp("1970-01-01")).total_seconds()
    return np.array([int(any(epoch(r.start) - slack <= t <= epoch(r.stop) + slack for t in
                             idx.get(frozenset([(r.src, int(r.sourcePort)), (r.dst, int(r.destinationPort))]), [])))
                     for r in df.itertuples()])

def metrics(y, p):
    tn, fp, fn, tp = (int(v) for v in confusion_matrix(y, p, labels=[0, 1]).ravel())
    div = lambda a, b: a / b if b else None
    prec, rec = div(tp, tp + fp), div(tp, tp + fn)
    return {"flows": len(y), "attacks": int(sum(y)), "TP": tp, "FP": fp, "FN": fn, "TN": tn, "precision": prec, "recall": rec,
            "f1": div(2 * tp, 2 * tp + fp + fn), "fpr": div(fp, fp + tn), "accuracy": div(tp + tn, len(y))}

def forest():
    return RandomForestClassifier(n_estimators=100, min_samples_leaf=2, class_weight="balanced_subsample", n_jobs=-1, random_state=42)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("xml", nargs="+", type=Path); ap.add_argument("--out", type=Path, default=Path("ids-eval/results"))
    ap.add_argument("--eve", action="append", default=[], help="XMLNAME=eve.json from Suricata on that day's PCAP")
    ap.add_argument("--tz-offset", type=float, default=-3, help="hours added to eve UTC time to match XML local time")
    a = ap.parse_args(); a.out.mkdir(parents=True, exist_ok=True)
    parts = [parse(p) for p in a.xml]
    Xs = [features(d) for d in parts]           # windows computed per file
    df, X = pd.concat(parts, ignore_index=True), pd.concat(Xs, ignore_index=True)
    y = df.y.to_numpy()
    preds = {"rules": rules(df)}

    # Grouped CV: flows from the same 10-minute block never appear in both train and test
    groups = df.file + df.start.dt.floor("10min").astype(str)
    rf = np.zeros(len(df), int)
    for tr, te in StratifiedGroupKFold(5, shuffle=True, random_state=42).split(X, y, groups):
        rf[te] = forest().fit(X.iloc[tr], y[tr]).predict(X.iloc[te])
    preds["random_forest_grouped_cv"] = rf

    # Leave one day out: can it detect an attack type it has never seen?
    if df.file.nunique() > 1:
        lodo = np.zeros(len(df), int)
        for f in df.file.unique():
            te = (df.file == f).to_numpy()
            if len(set(y[~te])) == 2:
                lodo[te] = forest().fit(X[~te], y[~te]).predict(X[te])
        preds["random_forest_unseen_day"] = lodo

    for spec in a.eve:
        name, eve = spec.split("=", 1)
        m = (df.file == name).to_numpy()
        preds[f"suricata:{name}"] = (m, suricata(df[m], eve, a.tz_offset))

    res = {"dataset": [{"file": f, "category": g.category.iloc[0], "flows": len(g), "attack_flows": int(g.y.sum()),
                        "attack_share": float(g.y.mean()), "bytes": float((g.totalSourceBytes + g.totalDestinationBytes).sum()),
                        "first": str(g.start.min()), "last": str(g.start.max())} for f, g in df.groupby("file")],
           "all_normal_baseline_accuracy": float(1 - y.mean()), "methods": {}}
    for name, p in preds.items():
        if isinstance(p, tuple):
            m, pp = p
            res["methods"][name] = {"overall": metrics(y[m], pp), "by_file": {}}
        else:
            res["methods"][name] = {"overall": metrics(y, p),
                "by_file": {f"{f} [{df[df.file == f].category.iloc[0]}]": metrics(y[df.file == f], p[(df.file == f).to_numpy()])
                            for f in df.file.unique()}}
    (a.out / "metrics.json").write_text(json.dumps(res, indent=2))
    f = lambda v: "n/a" if v is None else f"{v:.4f}"
    md = ["# ISCXIDS2012 results", "", "| File | Category | Flows | Attack flows | Share |", "|---|---|---|---|---|"]
    md += [f"| {d['file']} | {d['category']} | {d['flows']} | {d['attack_flows']} | {d['attack_share']:.2%} |" for d in res["dataset"]]
    md += ["", f"Accuracy of always answering 'normal': {res['all_normal_baseline_accuracy']:.4f}", "",
           "| Method | Scope | TP | FP | FN | TN | Precision | Recall | F1 | FPR |", "|---|---|---|---|---|---|---|---|---|---|"]
    for name, m in res["methods"].items():
        for scope, v in [("all", m["overall"]), *m["by_file"].items()]:
            md.append(f"| {name} | {scope} | {v['TP']} | {v['FP']} | {v['FN']} | {v['TN']} | "
                      + " | ".join(f(v[k]) for k in ("precision", "recall", "f1", "fpr")) + " |")
    (a.out / "report.md").write_text("\n".join(md) + "\n")
    print("\n".join(md))

if __name__ == "__main__":
    main()
