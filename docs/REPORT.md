# Project 2 technical report

Items marked **PENDING** need a run on your host or the dataset. Do not fill them from expectations.

## 1. Implementation
- **Scenario A:** Compose overlay on Project 1. Django 6.0.8 + Gunicorn on an internal `app-net`; Nginx terminates TLS with a private CA; UE image maintains `10.20.6.0/24 dev uesimtun0`; Nginx adds `10.45.0.0/16 via 10.20.6.14` because the Project 1 UPF does not NAT.
- **Scenario B:** Jenkins starts ephemeral ZAP, capture, Suricata, Trivy, Syft and Python jobs. Evidence is namespaced by RUN_ID.

## 2. Results
### 2.1 Verified during development (30 Dec 2026; no Docker, no 5G, stand-in services)
| Test | Result |
|---|---|
| Django unit tests (Django 6.0.8) | 4 of 4 passed |
| `acceptance.sh` against real Nginx 1.24 TLS + Gunicorn/Django on loopback | 24 of 24 passed (PDU route, container health and network checks were **stubbed**) |
| Suricata 7.0.3, SID 1000001, on a live capture from a mock server | 1 alert on the probe, none on 14 benign searches |
| Correlation L1 and L2 on that capture | held (L3 used a stubbed ZAP result) |
| Gate with a synthetic HIGH finding | REPORT_ONLY passed, ENFORCE rejected |
| Isolation Forest on that capture | **missed** the SQLi probe |
| Range-based detector | flagged the probe and 1 other of 16 requests |

These show the code paths work. They are **not** project evidence. The Jenkinsfile, image builds, ZAP, Selenium, Trivy, Syft, Suricata 8.0 and the 5G path have not been executed.

### 2.2 Pipeline run on the lab host: PENDING
| Item | Value |
|---|---|
| RUN_ID / commit | |
| Scenario A acceptance (passed/failed) | |
| ZAP baseline alerts | |
| Selenium assertions; token cookie flags | |
| ZAP 40018 findings | |
| SID 1000001 events | |
| Trivy CRITICAL/HIGH per target | |
| SBOM component counts | |
| Gate decision REPORT_ONLY / ENFORCE | |

### 2.3 ISCXIDS2012: PENDING (dataset not yet processed)
Paste `ids-eval/results/report.md` here.

**Subset:** HTTP DoS day (14 June) and SSH brute-force day (17 June) as two intrusion scenarios, plus a 16 June file for normal traffic.
**Methodology:** binary labels from `<Tag>`; category inferred from the capture day, because the flows carry no attack type. Three methods: (1) rules with thresholds fixed in advance; (2) Random Forest with 5-fold cross-validation grouped by 10-minute block; (3) leave-one-day-out, which tests an unseen attack type. IP addresses and payloads are excluded from features. Report per category: detected, missed, and how normal flows were classified (FP, TN).

**Discussion to complete against the numbers**
- *Class imbalance:* attacks are a minority, so compare accuracy with the all-normal baseline and judge by precision, recall, F1 and FPR. Even a small FPR can mean many false alarms at carrier flow volumes.
- *Dataset limitations:* 2010 testbed, generated background profiles, old protocols and tools, little TLS compared with today, day-level attack categories, possible labelling errors. UNB's page describes 12 June as normal although its flow file is reported to contain attack labels, so that day is left out.
- *Method limitations:* offline; flow totals are only known when a flow ends; grouped CV still shares attacker behaviour between train and test; fixed rules miss slow or distributed attacks.
- *Benchmark vs telecom reality:* no GTP-U, NGAP, PFCP or SBI traffic, no slices, no mobility. A score here says nothing direct about detecting attacks on a 5G core, where the IDS needs tap points at N3 (decapsulation), N4, N6 and SBI (encrypted), and drift monitoring.

## 3. Security Gate
| Class | Conditions | REPORT_ONLY | ENFORCE |
|---|---|---|---|
| Required | acceptance, preflight, baseline report, Selenium assertions, ZAP 40018, SID 1000001, correlation links, Trivy reports, SBOMs | block | block |
| Policy | Trivy CRITICAL > 0 or HIGH > 0 (all targets, including IaC and secrets) | recorded | block |
| Informational | ZAP baseline alerts, lower severities, traffic intelligence | recorded | recorded |

A required failure means the validation itself cannot be trusted, so it blocks in both modes. Juice Shop is deliberately vulnerable, so ENFORCE is expected to reject. A pipeline PASS does not mean the target is secure. A failed stage stops the pipeline before the gate; the build is then FAILED with partial evidence archived.

## 4. Deviations from the reference
| Deviation | Reason / equivalence |
|---|---|
| ZAP baseline is an Automation Framework plan, not `zap-baseline.py` | Same spider + passive scan and HTML/MD/JSON reports, pinned in Git |
| ZAP pinned to 2.17.0 instead of `stable` | Reproducibility |
| Suricata uses `-S` (local rules only) and `-k none` | Deterministic positive control; veth captures can have offloaded checksums |
| Capture uses `dumpcap` in Juice Shop's network namespace | Sees every request; preflight proves it |
| TShark and jq are inside the Jenkins image | The "host" tools must be available to the pipeline |
| TLS 1.2/1.3 checked with curl in the UE namespace; no separate alpine/curl image for this | Same handshake and CA validation over the PDU interface |
| cAdvisor and `obs-net` added | The guide lists them as Project 1 components, but the supplied Project 1 has neither |
| `nginx:latest` kept as the guide requires | Conflicts with pinning; record the built digest |
| Analytics adds a range detector | Isolation Forest cannot split on features constant in the baseline |

## 5. Limitations and residual risks
- Jenkins holds the Docker socket, which is root on the host. Lab use only; port bound to localhost.
- Django admin has no static styling (no static file server). SQLite, one host, no certificate revocation.
- HTTP redirect on the first visit is not protected until HSTS is learned.
- Django 6.0.8 and base images follow the guide; check the Trivy report for newer fixes.
- Plugin versions are unpinned until `freeze-plugins.sh` is run. Image tags are not digest-pinned; preflight records digests.
- Trivy had a supply-chain compromise in March 2026 (0.69.4 to 0.69.6, GHSA-69fq-xp46-6x23). Keep the pinned 0.75.0; never use `latest`. It also receives the Docker socket.
- The local rule matches one literal pattern and is trivially evaded; it validates the detection chain only.
- Trivy's database changes daily, so counts are not reproducible across dates.
