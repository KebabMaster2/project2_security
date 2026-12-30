# Project 2: Telecommunication Security, DevSecOps and Traffic Intelligence

Extends the Project 1 5G SA lab (`project1/`, unchanged) through an overlay.

```
UE -> gNB -> (N3/GTP-U) -> UPF -> (N6, dn-net) -> Nginx 10.20.6.20 (TLS) -> (app-net, internal) -> Django 10.20.8.20
Jenkins -> ZAP / Selenium -> Juice Shop 10.20.10.20 (security-net) -> PCAP -> Suricata -> correlation -> Gate
```

## Requirements
Ubuntu with Docker and Compose v2, `openssl`, sudo; about 8 GB RAM and 30 GB free disk (estimate). Run `project1/setup_ubuntu_prereqs.sh` first.

## Deploy
```bash
./scripts/deploy.sh          # .env + PKI + 5G + Django/Nginx + Scenario B
```
Jenkins (http://localhost:8080), one time:
1. Unlock with the initial password, skip extra plugin installation.
2. Add a *Secret text* credential with ID `lab-admin-password`, value `LAB_ADMIN_PASSWORD` from `.env`.
3. New item > Pipeline > *Pipeline script from SCM* > your GitHub repository, `Jenkinsfile`.
4. Run `./scripts/freeze-plugins.sh`, commit `docker/jenkins/plugins.txt`, rebuild Jenkins.
5. Build once, then **Build with Parameters** for `REPORT_ONLY` and `ENFORCE`. (The parameter appears after the first build.)

## Verify Scenario A by hand
```bash
set -a; . ./.env; set +a
security/scripts/acceptance.sh evidence/manual
```

## ISCXIDS2012
Put the labelled XML files in `datasets/iscx/` (not committed).
```bash
python3 -m venv .venv && . .venv/bin/activate && pip install -r ids-eval/requirements.txt
python ids-eval/ids_eval.py datasets/iscx/Testbed{MonJun14,ThuJun17-3,WedJun16-1}Flows.xml
```
Adjust the names to your files; use every part of a day if it is split. Optional Suricata comparison: run Suricata with the ET Open rules on that day's PCAP, then add `--eve TestbedMonJun14Flows.xml=path/eve.json` and check `--tz-offset` against a known event.

## Evidence
Jenkins archives `evidence/<RUN_ID>/`: `scenario-a/ preflight/ zap/ selenium/ pcap/ suricata/ intel/ trivy/ sbom/ correlation/ llm/ stages.jsonl gate-decision.json`.
For submission, copy one successful run into `docs/evidence/` after checking it for secrets.

## How the system is secured, tested, detected, analysed, automated, defended
Secured: TLS 1.2/1.3, private CA, segmentation, auth, CSRF, secure cookies, HSTS. Tested: acceptance script, unit tests, ZAP, Selenium.
Detected: local Suricata rule. Analysed: TShark, correlation, traffic features, ISCX evaluation. Automated: Jenkins. Defended: Security Gate, login rate limit.

Design, deviations, results and limitations: [docs/REPORT.md](docs/REPORT.md). LLM records: [docs/llm-crosscheck.md](docs/llm-crosscheck.md).
