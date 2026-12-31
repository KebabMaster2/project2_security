"""Builds LLM cross-check inputs AND an independent ground truth (never shown to the LLM)."""
import json, sys
from pathlib import Path
from common import load_json

run = Path(sys.argv[1]); out = run / "llm"; out.mkdir(exist_ok=True)

# Task 1: Trivy findings vs SBOM components (same image)
for img in ["django", "juice-shop"]:
    sbom = load_json(run / f"sbom/{img}.cdx.json", {}); tr = load_json(run / f"trivy/image-{img}.json", {})
    comps = {(c.get("name", "").lower(), c.get("version", "")) for c in sbom.get("components", [])}
    comps |= {(f'{c["group"]}/{c.get("name", "")}'.lower(), c.get("version", "")) for c in sbom.get("components", []) if c.get("group")}
    names = {n for n, _ in comps}
    finds = [{"id": v["VulnerabilityID"], "pkg": v["PkgName"], "version": v.get("InstalledVersion", ""), "severity": v["Severity"]}
             for r in tr.get("Results") or [] for v in r.get("Vulnerabilities") or [] if v["Severity"] in ("HIGH", "CRITICAL")]
    # full package name, including scopes such as @fastify/
    exact = [f for f in finds if (f["pkg"].lower(), f["version"]) in comps]
    name_only = [f for f in finds if f not in exact and f["pkg"].lower() in names]
    missing = [f for f in finds if f not in exact and f not in name_only]
    sample = finds[:40]
    wanted = {f["pkg"].lower() for f in sample}
    excerpt = sorted(f"{n}@{v}" for n, v in comps if n in wanted)
    (out / f"task1-{img}-prompt.txt").write_text(
        "Compare the vulnerability findings with the SBOM components below. For each finding say whether the affected "
        "package AND version appear in the SBOM, list any mismatch, and say what cannot be concluded from this data.\n\n"
        f"FINDINGS:\n{json.dumps(sample, indent=1)}\n\nSBOM EXCERPT ({len(comps)} components in total):\n{json.dumps(excerpt, indent=1)}\n")
    (out / f"task1-{img}-truth.json").write_text(json.dumps(
        {"high_critical": len(finds), "name_and_version_match": len(exact), "name_only_match": len(name_only),
         "not_in_sbom": missing, "shown_to_llm": len(sample)}, indent=2))

# Task 2: a correlation claim that is deliberately too strong
cor = load_json(run / "correlation/security-event-correlation.json", {})
L = {l["id"]: l for l in cor.get("links", [])}
(out / "task2-prompt.txt").write_text(
    "Claim: 'ZAP alert 40018 and Suricata SID 1000001 independently confirmed the same SQL injection attack, which succeeded.' "
    "Judge each part of the claim using only the evidence below.\n\n" +
    json.dumps({"zap": L.get("L3", {}).get("evidence"), "suricata_matches": L.get("L2", {}).get("evidence")}, indent=1) + "\n")
(out / "task2-truth.json").write_text(json.dumps(
    {"same_transaction": False, "reason": "40018 targets POST /rest/user/login; SID 1000001 matches GET /rest/products/search.",
     "exploitation_success_established_by_ids": False}, indent=2))
