"""Phase 2E correlation. Only states relationships it can show from artifacts. Usage: correlate.py RUN_DIR"""
import sys
from datetime import datetime
from pathlib import Path
from common import http_rows, jsonl, load_json, sha256

run = Path(sys.argv[1]); run_id = run.name
rows = http_rows(run)
alerts = [e for e in jsonl(run / "suricata/eve.json") if e.get("event_type") == "alert" and e["alert"]["signature_id"] == 1000001]
zap = load_json(run / "zap/alert-40018.json", [])
epoch = lambda s: datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%f%z").timestamp()

def same_packet(row, ev):
    return (row["ip.src"], int(row["tcp.srcport"]), row["ip.dst"], int(row["tcp.dstport"])) == \
           (ev["src_ip"], ev["src_port"], ev["dest_ip"], ev["dest_port"]) and \
           abs(float(row["frame.time_epoch"]) - epoch(ev["timestamp"])) < 2

control = [r for r in rows if "q=%27%28" in r["http.request.uri"] and run_id in (r["http.request.line"] or "")]
matched = [{"pcap_frame": int(r["frame.number"]), "tcp_stream": int(r["tcp.stream"]), "eve_flow_id": a.get("flow_id"),
            "time": a["timestamp"], "src": f'{r["ip.src"]}:{r["tcp.srcport"]}', "dst": f'{r["ip.dst"]}:{r["tcp.dstport"]}'}
           for r in control for a in alerts if same_packet(r, a)]
logins = [r for r in rows if r["http.request.method"] == "POST" and r["http.request.uri"].startswith("/rest/user/login")]
zap_uris = {i.get("uri", "") for a in zap for i in a.get("instances", [])}

links = [
    {"id": "L1", "claim": "Deterministic SQLi control request is in this run's PCAP (URI + X-Run-ID)",
     "holds": bool(control), "evidence": [int(r["frame.number"]) for r in control]},
    {"id": "L2", "claim": "Suricata SID 1000001 fired on that same request (5-tuple and time)",
     "holds": bool(matched), "evidence": matched},
    {"id": "L3", "claim": "ZAP 40018 reports the login endpoint and login POSTs are in this run's PCAP (endpoint-level link only)",
     "holds": bool(zap) and bool(logins) and any("/rest/user/login" in u for u in zap_uris),
     "evidence": {"zap_uris": sorted(zap_uris), "pcap_login_posts": len(logins),
                  "zap_attack_strings": sorted({i.get("attack", "") for a in zap for i in a.get("instances", [])})}},
]
files = [p for p in sorted(run.rglob("*")) if p.is_file() and "correlation" not in p.parts]
out = {
    "run_id": run_id, "target": "10.20.10.20:3000",
    "window": {k: (run / f"pcap/window_{k}").read_text().strip() if (run / f"pcap/window_{k}").exists() else None for k in ("start", "end")},
    "positive_controls": {"zap_40018_findings": len(zap), "suricata_sid_1000001_events": len(alerts)},
    "links": links,
    "not_claimed": ["ZAP 40018 (POST /rest/user/login) and SID 1000001 (GET product search) are DIFFERENT transactions.",
                    "A rule match shows the pattern was on the wire, not that exploitation succeeded.",
                    "Selenium, Trivy and SBOM evidence share only the RUN_ID/build; no packet-level causality is claimed."],
    "selenium": load_json(run / "selenium/selenium.json"),
    "traffic_intelligence": load_json(run / "intel/traffic-anomaly.json"),
    "stages": jsonl(run / "stages.jsonl"),
    "artifacts": [{"file": str(p.relative_to(run)), "bytes": p.stat().st_size, "sha256": sha256(p)} for p in files],
}
d = run / "correlation"; d.mkdir(exist_ok=True)
import json
(d / "security-event-correlation.json").write_text(json.dumps(out, indent=2))
md = [f"# Security event correlation: run {run_id}", "", f"Target {out['target']}", "", "| Link | Holds | Claim |", "|---|---|---|"]
md += [f"| {l['id']} | {'yes' if l['holds'] else 'NO'} | {l['claim']} |" for l in links]
md += ["", f"ZAP 40018 findings: {len(zap)}. SID 1000001 events: {len(alerts)}.", "", "## Not claimed"] + [f"- {x}" for x in out["not_claimed"]]
md += ["", "## Stages"] + [f"- {s['stage']}: exit {s['exit_code']}" for s in out["stages"]]
md += ["", "## Artifact hashes", "| File | SHA-256 |", "|---|---|"] + [f"| {a['file']} | `{a['sha256'][:16]}…` |" for a in out["artifacts"]]
(d / "security-event-correlation.md").write_text("\n".join(md) + "\n")
sys.exit(0 if all(l["holds"] for l in links) else 1)
