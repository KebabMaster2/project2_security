#!/usr/bin/env python3
"""ISCXIDS2012 evaluation: fixed-threshold rules, Random Forest, and optionally Suricata alerts.
Labels come from <Tag>; the attack CATEGORY is inferred from the capture day in the file name."""
import argparse, gc, json, re, sys, time
from collections import defaultdict
from datetime import datetime
from pathlib import Path
import numpy as np, pandas as pd
from lxml import etree
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import confusion_matrix
from sklearn.model_selection import StratifiedGroupKFold

CATEGORY = {"FriJun11": "normal-day", "SunJun13": "infiltration", "MonJun14": "http-dos", "TueJun15": "ddos-irc-botnet",
            "ThuJun17": "ssh-bruteforce", "SatJun12": "labelled-day-category-unverified", "WedJun16": "normal-day"}
NUM = ["totalSourceBytes", "totalDestinationBytes", "totalSourcePackets", "totalDestinationPackets", "sourcePort", "destinationPort"]

def log(msg):
    print(f"[{time.strftime('%T')}] {msg}", file=sys.stderr, flush=True)

def day_of(name):
    m = re.search(r"(Fri|Sat|Sun|Mon|Tue|Wed|Thu)Jun\d\d", name)
    return m.group(0) if m else name

def compact(cols):
    """Turn a chunk of Python lists into a small DataFrame."""
    df = pd.DataFrame({k: np.asarray(cols[k], np.float32) for k in NUM})
    for k in ("src", "dst", "proto", "direction"):
        df[k] = pd.Categorical(cols[k])
    for k in ("start", "stop"):
        df[k] = pd.to_datetime(cols[k])
    df["y"] = np.asarray(cols["y"], np.int8)
    return df

def parse(path, cache):
    """Streams the XML in chunks and caches the result, so a restart does not re-parse."""
    saved = cache / (path.stem + ".pkl")
    if saved.exists() and saved.stat().st_mtime > path.stat().st_mtime:
        log(f"{path.name}: using cache")
        return pd.read_pickle(saved)
    log(f"{path.name}: parsing")
    names = {"source": "src", "destination": "dst", "protocolName": "proto", "direction": "direction",
             "startDateTime": "start", "stopDateTime": "stop"}
    keys = NUM + list(names.values()) + ["y"]
    chunks, cols = [], {k: [] for k in keys}
    for _, el in etree.iterparse(str(path), events=("end",), recover=True, huge_tree=True):
        tag = el.find("Tag")
        if tag is None:
            continue
        for k in NUM:
            cols[k].append(float((el.findtext(k) or "0").strip() or 0))
        for xml, k in names.items():
            cols[k].append(sys.intern((el.findtext(xml) or "").strip()))
        cols["y"].append(int((tag.text or "").strip().lower() == "attack"))
        el.clear()
        while el.getprevious() is not None:
            del el.getparent()[0]
        if len(cols["y"]) >= 100_000:
            chunks.append(compact(cols)); cols = {k: [] for k in keys}
    if cols["y"]:
        chunks.append(compact(cols))
    if not chunks:
        raise SystemExit(f"no <Tag> records in {path}")
    df = join(chunks)
    df["duration"] = (df.stop - df.start).dt.total_seconds().clip(lower=0).astype(np.float32)
    df = df.sort_values("start", kind="stable").reset_index(drop=True)
    df.to_pickle(saved)
    return df

def join(frames):
    """concat that keeps the text columns categorical (and therefore small)."""
    for k in ("src", "dst", "proto", "direction"):
        cats = pd.api.types.union_categoricals([f[k] for f in frames]).categories
        for f in frames:
            f[k] = f[k].cat.set_categories(cats)
    return pd.concat(frames, ignore_index=True)

def window_counts(df, keys, window=60):
    """Causal count of flows with the same key in the preceding 60 s (no labels, no future data)."""
    code = df.groupby(keys, observed=True, sort=False).ngroup().to_numpy(np.float64)
    t = (df.start - df.start.min()).dt.total_seconds().to_numpy()
    v = code * 1e7 + t                      # keeps different keys far apart
    order = np.argsort(v, kind="stable")
    sv = v[order]
    out = np.empty(len(df), np.float32)
    out[order] = np.arange(len(df)) - np.searchsorted(sv, sv - window, side="left") + 1
    return out

def features(df):
    df["pair_60s"] = window_counts(df, ["src", "dst", "destinationPort"])
    df["src_60s"] = window_counts(df, ["src"])
    df["dst_60s"] = window_counts(df, ["dst", "destinationPort"])
    X = df[NUM + ["duration", "pair_60s", "src_60s", "dst_60s"]].drop(columns=["sourcePort"]).copy()
    X["bytes_per_pkt"] = df.totalSourceBytes / df.totalSourcePackets.clip(lower=1)
    for p in ["tcp_ip", "udp_ip", "icmp_ip"]:
        X[p] = (df.proto == p).astype(int)
    return X.astype(np.float32)          # IP addresses deliberately excluded: the model must not memorise attacker hosts

# column positions in the feature matrix
COL = {"pair_60s": 6, "src_60s": 7}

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
    return {"flows": len(y), "attacks": int(np.sum(y)), "TP": tp, "FP": fp, "FN": fn, "TN": tn, "precision": prec, "recall": rec,
            "f1": div(2 * tp, 2 * tp + fp + fn), "fpr": div(fp, fp + tn), "accuracy": div(tp + tn, len(y))}

def fit_predict(X, y, train, test, a):
    """Trains on a capped random sample of the training flows; predicts EVERY test flow."""
    rng = np.random.default_rng(42)
    parts = []
    for label, cap in ((0, a.max_normal), (1, a.max_attack)):
        idx = train[y[train] == label]
        parts.append(idx if len(idx) <= cap else rng.choice(idx, cap, replace=False))
    idx = np.concatenate(parts)
    model = RandomForestClassifier(n_estimators=50, max_depth=20, min_samples_leaf=2,
                                   class_weight="balanced_subsample", n_jobs=a.jobs, random_state=42)
    model.fit(X[idx], y[idx])
    return np.concatenate([model.predict(X[test[i:i + 200_000]]) for i in range(0, len(test), 200_000)])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("xml", nargs="+", type=Path); ap.add_argument("--out", type=Path, default=Path("ids-eval/results"))
    ap.add_argument("--eve", action="append", default=[], help="XMLNAME=eve.json from Suricata on that day's PCAP")
    ap.add_argument("--tz-offset", type=float, default=-3, help="hours added to eve UTC time to match XML local time")
    ap.add_argument("--max-normal", type=int, default=200_000, help="normal flows sampled per training run")
    ap.add_argument("--max-attack", type=int, default=100_000, help="attack flows sampled per training run")
    ap.add_argument("--jobs", type=int, default=2, help="CPU cores; more cores use more memory")
    a = ap.parse_args(); a.out.mkdir(parents=True, exist_ok=True)
    cache = a.out / "cache"; cache.mkdir(exist_ok=True)
    parts, Xs = [], []
    for p in a.xml:
        d = parse(p, cache)
        d["file"] = pd.Categorical([p.name] * len(d))
        Xs.append(features(d).to_numpy(np.float32))       # windows computed per file
        d = d.drop(columns=["pair_60s", "src_60s", "dst_60s"]) if not a.eve else d
        parts.append(d)
    for k in ("file",):
        cats = [p.name for p in a.xml]
        for d in parts:
            d[k] = d[k].cat.set_categories(cats)
    preds = {"rules": np.concatenate([rules(d.assign(pair_60s=x[:, COL["pair_60s"]], src_60s=x[:, COL["src_60s"]]))
                                      for d, x in zip(parts, Xs)])}
    df = join(parts); X = np.concatenate(Xs); del parts, Xs; gc.collect()
    y = df.y.to_numpy()
    files = [p.name for p in a.xml]
    category = {f: CATEGORY.get(day_of(f), "unknown") for f in files}
    day = df.file.map({f: day_of(f) for f in files}).astype(str).to_numpy()
    log(f"{len(df):,} flows, {int(y.sum()):,} attacks")

    # Grouped CV: flows from the same 10-minute block never appear in both train and test
    block10 = (df.start - pd.Timestamp("2010-01-01")).dt.total_seconds().to_numpy() // 600
    rf = np.zeros(len(df), np.int8)
    for n, (tr, te) in enumerate(StratifiedGroupKFold(5, shuffle=True, random_state=42).split(y, y, block10), 1):
        log(f"cross-validation fold {n}/5")
        rf[te] = fit_predict(X, y, tr, te, a)
    preds["random_forest_grouped_cv"] = rf

    # Leave one DAY out (all parts of a day together): can it detect an attack type it has never seen?
    if len(set(day)) > 1:
        lodo = np.zeros(len(df), np.int8)
        for d in pd.unique(day):
            te, tr = np.flatnonzero(day == d), np.flatnonzero(day != d)
            log(f"leave-one-day-out: {d}")
            if len(np.unique(y[tr])) == 2:
                lodo[te] = fit_predict(X, y, tr, te, a)
        preds["random_forest_unseen_day"] = lodo

    for spec in a.eve:
        name, eve = spec.split("=", 1)
        m = (df.file == name).to_numpy()
        preds[f"suricata:{name}"] = (m, suricata(df[m], eve, a.tz_offset))

    masks = {f: (df.file == f).to_numpy() for f in files}
    res = {"training_sample_caps": {"normal": a.max_normal, "attack": a.max_attack},
           "dataset": [], "all_normal_baseline_accuracy": float(1 - y.mean()), "methods": {}}
    for f in files:
        g = df[masks[f]]
        res["dataset"].append({"file": f, "category": category[f], "flows": len(g), "attack_flows": int(g.y.sum()),
                               "attack_share": float(g.y.mean()),
                               "bytes": float(g.totalSourceBytes.astype("float64").sum() + g.totalDestinationBytes.astype("float64").sum()),
                               "first": str(g.start.min()), "last": str(g.start.max())})
    for name, p in preds.items():
        if isinstance(p, tuple):
            m, pp = p
            res["methods"][name] = {"overall": metrics(y[m], pp), "by_file": {}}
        else:
            res["methods"][name] = {"overall": metrics(y, p),
                                    "by_file": {f"{f} [{category[f]}]": metrics(y[masks[f]], p[masks[f]]) for f in files}}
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
