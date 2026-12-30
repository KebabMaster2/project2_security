# Project 1: Network Deployment, Measurement, and Observability (v2)

Production-hardened deployment, packet capture & `tshark` protocol decode, controlled `tc/netem` & `tbf` degradation, real-time Prometheus/Grafana telemetry, automated fault diagnosis, and statistical/visual analysis for **Scenario A (Hybrid Linux + Docker)** and **Scenario B (5G Standalone: UERANSIM + Open5GS)** on **Ubuntu Linux 26.04 LTS (VirtualBox)**.

## What Was Fixed & Added in v2
1. **True Container `veth` Impairments in Scenario B:** `tc` is applied directly to the host-side `veth` pairs of gNB/UPF (N3) and UPF/DN (N6) rather than Docker bridge switches (`br-xxxx`), ensuring every packet traverses the configured `netem`/`tbf` qdisc.
2. **Guaranteed 5G Path Routing & Sidecar Tools:** `scenario-b-tools` shares `scenario-b-ue`'s network namespace (`uesimtun0`) with policy-based routing (`ip rule from <UE_IP> table 100 -> dev uesimtun0`) and dedicated TCP (`5201`) / UDP (`5202`) `iperf3` servers.
3. **End-to-End UE IP Preservation (No UPF NAT):** Static return routes (`10.45.0.0/16 via 10.20.6.14`) on N6 containers preserve the UE's `10.45.0.x` PDU address across N6 captures and Nginx logs.
4. **Fixed Subscriber Provisioning & Readiness Gating:** Escaped `$$set` in `docker-compose.yml` and added `wait_for_ready.sh` so experiments wait until `uesimtun0` receives `10.45.0.x`.
5. **Clean `NaN` + Status Accounting & UDP Goodput:** Failed runs record `NaN` with a `status` flag instead of corrupting averages with zeros, and UDP received goodput is computed alongside offered bitrate.
6. **Full Observability Stack:** Automated `tshark` decoders (`decode_traces.sh`), live Python E2E probe exporter (`probe_exporter.py`), pre-provisioned 6-panel Grafana dashboard, `trap`-protected fault diagnosis (`diagnose_case.sh`), and statistical analysis with 95% confidence intervals, N3-vs-N6 plots, and Mathis TCP model verification.

## Quick Start (Ubuntu 26.04 LTS)

```bash
chmod +x setup_ubuntu_prereqs.sh scenario-a/*.sh scenario-b/scripts/*.sh scenario-b/exporter/*.py analysis/analyze_results.py
./setup_ubuntu_prereqs.sh

# Scenario A (use --quick for 3x3s smoke run, or omit for full 5x10s run)
(cd scenario-a && sudo ./deploy_topo.sh && sudo ./verify_and_capture.sh && sudo ./run_impairments.sh --quick)
python3 analysis/analyze_results.py --input data/scenario-a/metrics.csv --outdir analysis/figures/scenario-a

# Scenario B
(cd scenario-b && docker compose up -d)
python3 scenario-b/exporter/probe_exporter.py &
(cd scenario-b/scripts && sudo ./verify_and_capture.sh && sudo ./run_experiments.sh --quick && sudo ./diagnose_case.sh)
python3 analysis/analyze_results.py --input data/scenario-b/metrics.csv --outdir analysis/figures/scenario-b
```

- **Prometheus UI:** `http://localhost:9090`
- **Grafana Dashboard:** `http://localhost:3000` (login: `admin` / `admin` -> *Project 1: 5G SA Network & Application Observability*)
