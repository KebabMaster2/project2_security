#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$REPO_ROOT/scripts/ui.sh"

SCENARIO="all"
MODE="quick"
SKIP_DIAG=0
CAPTURE_SWEEP=1
CUSTOM_REPS=""
CUSTOM_DUR=""
TEARDOWN=0

usage() {
  cat <<'EOF'
Usage: sudo ./run_all.sh [OPTIONS]

Consolidated orchestrator for Scenario A (Linux Namespaces) and Scenario B (5G SA Open5GS/UERANSIM).

Options:
  --scenario <a|b|all>   Which scenario(s) to run (default: all)
  --quick                Run fast verification sweep: 3 reps x 3s (default)
  --full                 Run leaner full sweep: 4 reps x 6s (headers-only PCAPs)
  --reps <N>             Override number of repetitions
  --duration <S>         Override iperf3 duration in seconds
  --no-pcap              Skip continuous PCAP capture during impairment sweeps
  --skip-diag            Skip Scenario B automated fault injection/diagnosis
  --teardown             Clean up namespaces, containers, and exporter after completion
  -h, --help             Show this help message

Examples:
  sudo ./run_all.sh                        # Quick run of both Scenario A & B + charts
  sudo ./run_all.sh --scenario a --full    # Full 5x10s run of Scenario A only
  sudo ./run_all.sh --scenario b --full    # Full 5x10s run of Scenario B + fault diagnosis
  sudo ./run_all.sh --teardown             # Tear down all Scenario A & B resources
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --scenario)
      SCENARIO="${2:-all}"
      shift 2
      ;;
    --quick)
      MODE="quick"
      shift
      ;;
    --full)
      MODE="full"
      shift
      ;;
    --reps)
      CUSTOM_REPS="${2:-}"
      shift 2
      ;;
    --duration)
      CUSTOM_DUR="${2:-}"
      shift 2
      ;;
    --no-pcap)
      CAPTURE_SWEEP=0
      shift
      ;;
    --skip-diag)
      SKIP_DIAG=1
      shift
      ;;
    --teardown)
      TEARDOWN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      ui_err "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
done

if [[ "$EUID" -ne 0 ]]; then
  ui_err "Please run with sudo: sudo ./run_all.sh $*"
  exit 1
fi

REAL_USER="${SUDO_USER:-root}"
REAL_GROUP="$(id -gn "$REAL_USER" 2>/dev/null || echo root)"

fix_ownership() {
  if [[ "$REAL_USER" != "root" ]]; then
    chown -R "${REAL_USER}:${REAL_GROUP}" "$REPO_ROOT/data" "$REPO_ROOT/analysis/figures" 2>/dev/null || true
  fi
}

cleanup_all() {
  ui_banner "CLEANUP │ TEARING DOWN SCENARIO A & B RESOURCES"
  ui_step "1/2" "Stopping Scenario B containers and probe exporter..."
  pkill -f "probe_exporter.py" 2>/dev/null || true
  if [[ -f "$REPO_ROOT/scenario-b/docker-compose.yml" ]]; then
    (cd "$REPO_ROOT/scenario-b" && docker compose down >/dev/null 2>&1 || true)
  fi
  ui_info "Scenario B stack stopped"

  ui_step "2/2" "Removing Scenario A namespaces, containers, and bridge..."
  for ns in ue access core app; do
    ip netns del "$ns" 2>/dev/null || true
  done
  docker rm -f sc_a_nginx sc_a_iperf3_tcp sc_a_iperf3_udp sc_a_iperf3 >/dev/null 2>&1 || true
  docker network rm sc_a_net >/dev/null 2>&1 || true
  ui_ok "All Scenario A & B resources cleaned up."
}

if [[ "$TEARDOWN" -eq 1 && "$SCENARIO" == "all" && "${1:-}" == "" ]]; then
  :
fi

# Handle standalone --teardown if user only passed --teardown
if [[ "$TEARDOWN" -eq 1 ]]; then
  # Check if user explicitly passed --scenario or --full/--quick alongside --teardown
  RUN_BEFORE_TEARDOWN=0
  for arg in "$@"; do
    [[ "$arg" == "--scenario" || "$arg" == "--full" || "$arg" == "--quick" ]] && RUN_BEFORE_TEARDOWN=1
  done
  if [[ "$RUN_BEFORE_TEARDOWN" -eq 0 ]]; then
    cleanup_all
    exit 0
  fi
fi

IMP_FLAG="--quick"
[[ "$MODE" == "full" ]] && IMP_FLAG=""
if [[ "$MODE" == "full" ]]; then
  export REPS="${CUSTOM_REPS:-4}"
  export DURATION="${CUSTOM_DUR:-6}"
else
  export REPS="${CUSTOM_REPS:-3}"
  export DURATION="${CUSTOM_DUR:-3}"
fi
export CAPTURE_SWEEP

chmod +x "$REPO_ROOT/scripts/ui.sh"          "$REPO_ROOT/scenario-a/"*.sh          "$REPO_ROOT/scenario-b/scripts/"*.sh          "$REPO_ROOT/analysis/analyze_results.py"

START_TS=$(date +%s)
ui_banner "PROJECT 1 │ UNIFIED NETWORK OBSERVABILITY RUNNER" "Target: ${SCENARIO^^} | Mode: ${MODE^^} | User: ${REAL_USER}"

run_scenario_a() {
  (cd "$REPO_ROOT/scenario-a" && ./deploy_topo.sh)
  (cd "$REPO_ROOT/scenario-a" && ./verify_and_capture.sh)
  (cd "$REPO_ROOT/scenario-a" && ./run_impairments.sh $IMP_FLAG)

  ui_step "PLOT" "Generating Scenario A statistical tables & labeled charts..."
  python3 "$REPO_ROOT/analysis/analyze_results.py"     --input "$REPO_ROOT/data/scenario-a/metrics.csv"     --outdir "$REPO_ROOT/analysis/figures/scenario-a"
}

run_scenario_b() {
  ui_banner "SCENARIO B │ DEPLOYING 5G SA STACK & PROBE EXPORTER" "Open5GS + UERANSIM + N6 DN + Prometheus/Grafana"
  ui_step "BOOT" "Starting Docker Compose stack..."
  (cd "$REPO_ROOT/scenario-b" && docker compose up -d)

  pkill -f "probe_exporter.py" 2>/dev/null || true
  nohup python3 "$REPO_ROOT/scenario-b/exporter/probe_exporter.py" >/tmp/probe_exporter.log 2>&1 &
  sleep 2
  ui_info "E2E probe exporter running on :9105 (log: /tmp/probe_exporter.log)"

  (cd "$REPO_ROOT/scenario-b/scripts" && ./verify_and_capture.sh)
  (cd "$REPO_ROOT/scenario-b/scripts" && ./run_experiments.sh $IMP_FLAG)

  if [[ "$SKIP_DIAG" -eq 0 ]]; then
    (cd "$REPO_ROOT/scenario-b/scripts" && ./diagnose_case.sh)
  else
    ui_warn "Skipping fault diagnosis (--skip-diag)"
  fi

  ui_step "PLOT" "Generating Scenario B statistical tables & labeled charts..."
  python3 "$REPO_ROOT/analysis/analyze_results.py"     --input "$REPO_ROOT/data/scenario-b/metrics.csv"     --outdir "$REPO_ROOT/analysis/figures/scenario-b"
}

case "$SCENARIO" in
  a|A)
    run_scenario_a
    ;;
  b|B)
    run_scenario_b
    ;;
  all|ALL)
    run_scenario_a
    run_scenario_b
    ;;
  *)
    ui_err "Invalid --scenario value '$SCENARIO'. Expected: a, b, or all."
    exit 1
    ;;
esac

fix_ownership

if [[ "$TEARDOWN" -eq 1 ]]; then
  cleanup_all
fi

ELAPSED=$(( $(date +%s) - START_TS ))
ui_banner "ALL REQUESTED TASKS COMPLETE (${ELAPSED}s)" "Figures: analysis/figures/ | Raw Data & PCAPs: data/ | Grafana: http://localhost:3000"
