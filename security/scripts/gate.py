"""Security Gate: a policy decision over existing artifacts, not a scanner."""
import argparse, json, sys
from collections import Counter
from pathlib import Path
from common import load_json

ap = argparse.ArgumentParser(); ap.add_argument("run"); ap.add_argument("--mode", choices=["REPORT_ONLY", "ENFORCE"], required=True)
ap.add_argument("--max-critical", type=int, default=0); ap.add_argument("--max-high", type=int, default=0)
a = ap.parse_args(); run = Path(a.run)

cor = load_json(run / "correlation/security-event-correlation.json", {})
pre = load_json(run / "preflight/preflight.json", {})
acc = load_json(run / "scenario-a/acceptance.json", {})
sel = load_json(run / "selenium/selenium.json", {})
pc = cor.get("positive_controls", {})
TARGETS = ["fs", "config", "image-django", "image-nginx", "image-juice-shop"]
required = {
    "scenario_a_acceptance": acc.get("failed") == 0,
    "preflight_pass": pre.get("status") == "PASS",
    "zap_baseline_report": load_json(run / "zap/zap-baseline.json") is not None,
    "selenium_assertions": sel.get("passed") is True,
    "zap_40018_positive_control": pc.get("zap_40018_findings", 0) >= 1,
    "suricata_1000001_positive_control": pc.get("suricata_sid_1000001_events", 0) >= 1,
    "correlation_links_hold": bool(cor.get("links")) and all(l["holds"] for l in cor["links"]),
    "trivy_reports_present": all(load_json(run / f"trivy/{t}.json") is not None for t in TARGETS),
    "sboms_present": all(load_json(run / f"sbom/{t}.cdx.json", {}).get("bomFormat") == "CycloneDX" for t in ["django", "nginx", "juice-shop"]),
}
vulns = {}
for t in TARGETS:
    c = Counter()
    for r in (load_json(run / f"trivy/{t}.json", {}) or {}).get("Results") or []:
        for key in ("Vulnerabilities", "Misconfigurations", "Secrets"):
            c.update(x.get("Severity", "UNKNOWN") for x in r.get(key) or [])
    vulns[t] = dict(c)
crit = sum(v.get("CRITICAL", 0) for v in vulns.values()); high = sum(v.get("HIGH", 0) for v in vulns.values())
violated = crit > a.max_critical or high > a.max_high
baseline = load_json(run / "zap/zap-baseline.json", {}) or {}
failed = [k for k, v in required.items() if not v]
reject = bool(failed) or (a.mode == "ENFORCE" and violated)
decision = {"run_id": run.name, "mode": a.mode, "decision": "REJECT" if reject else "PASS",
            "required_conditions": required, "failed_required": failed,
            "blocking_in_enforce": {"critical": crit, "high": high, "max_critical": a.max_critical, "max_high": a.max_high, "violated": violated},
            "informational": {"trivy_by_target": vulns,
                              "zap_baseline_alerts": sum(len(s.get("alerts", [])) for s in baseline.get("site", [])),
                              "traffic_intelligence": load_json(run / "intel/traffic-anomaly.json")}}
(run / "gate-decision.json").write_text(json.dumps(decision, indent=2))
print(json.dumps(decision, indent=2))
sys.exit(1 if reject else 0)
