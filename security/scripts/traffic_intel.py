"""Bounded, supplementary traffic analytics on this run's HTTP requests. Never gates the build."""
import json, re, sys
from pathlib import Path
import pandas as pd
from sklearn.ensemble import IsolationForest
from common import http_rows

run = Path(sys.argv[1]); out = run / "intel"; out.mkdir(exist_ok=True)

def features(r):
    u, hdr = r["http.request.uri"], r["http.request.line"] or ""
    label = re.search(r"X-Traffic-Class: ([\w-]+)", hdr)
    return {"frame": int(r["frame.number"]), "time": float(r["frame.time_epoch"]), "uri": u[:200],
            "label": label.group(1) if label else "unlabelled", "uri_length": len(u), "pct_encodings": u.count("%"),
            "special_chars": sum(u.count(c) for c in ["%27", "%28", "%29", "%22", "%3B", "'", "(", ";", "--"]),
            "path_depth": u.split("?")[0].count("/"), "is_post": int(r["http.request.method"] == "POST")}

df = pd.DataFrame([features(r) for r in http_rows(run)])
cols = ["uri_length", "pct_encodings", "special_chars", "path_depth", "is_post"]
summary = {"status": "experimental, supplementary evidence only", "requests": len(df)}
if len(df) and (df.label == "benign").sum() >= 10:
    model = IsolationForest(n_estimators=200, contamination="auto", random_state=42).fit(df[df.label == "benign"][cols])
    df["anomaly_score"] = -model.score_samples(df[cols])
    threshold = df[df.label == "benign"].anomaly_score.max()      # highest score seen in the baseline
    df["anomalous"] = df.anomaly_score > threshold
    # Second detector: IsolationForest cannot split on features that are constant in the baseline
    base = df[df.label == "benign"][cols]
    df["out_of_range"] = ((df[cols] < base.min()) | (df[cols] > base.max())).any(axis=1)
    summary.update(range_detector={"flagged": int(df.out_of_range.sum()),
                                   "positive_control_flagged": bool(df[df.label == "sqli-positive-control"].out_of_range.any())})
    summary.update(baseline_requests=int((df.label == "benign").sum()), threshold=float(threshold),
                   anomalous=int(df.anomalous.sum()),
                   positive_control_flagged=bool(df[df.label == "sqli-positive-control"].anomalous.any()),
                   limitation="Tiny single-run baseline of one request type; other legitimate traffic will look anomalous. No accuracy claim.")
else:
    summary["limitation"] = "Fewer than 10 benign baseline requests; model not fitted."
df.to_csv(out / "traffic-features.csv", index=False)
(out / "traffic-anomaly.json").write_text(json.dumps(summary, indent=2))
print(json.dumps(summary, indent=2))
