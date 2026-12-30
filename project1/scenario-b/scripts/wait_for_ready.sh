#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/ui.sh"

ui_step "READY" "Waiting for UE 5G registration & PDU session (uesimtun0)..."
UE_IP=""
for i in $(seq 1 45); do
  if docker exec scenario-b-ue ip -4 addr show uesimtun0 2>/dev/null | grep -q "10\.45\."; then
    UE_IP=$(docker exec scenario-b-ue ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1)
    break
  fi
  ui_progress "Polling uesimtun0 (${i}/45)..."
  sleep 2
done
ui_progress_done

if [[ -z "$UE_IP" ]]; then
  ui_err "uesimtun0 did not come up within 90s. Check 'sudo docker logs scenario-b-ue' and 'sudo docker logs scenario-b-amf'."
  exit 1
fi
ui_ok "5G PDU session active -> UE IP: ${UE_IP}/16 (interface: uesimtun0)"

UE_PID=$(docker inspect -f '{{.State.Pid}}' scenario-b-ue)
nsenter -t "$UE_PID" -n ip route replace default dev uesimtun0 table 100
nsenter -t "$UE_PID" -n ip rule del from "$UE_IP" table 100 2>/dev/null || true
nsenter -t "$UE_PID" -n ip rule add from "$UE_IP" table 100
ui_info "Policy routing active: 'from ${UE_IP} lookup 100 -> dev uesimtun0'"

for ctr in scenario-b-nginx scenario-b-iperf3-tcp scenario-b-iperf3-udp; do
  PID=$(docker inspect -f '{{.State.Pid}}' "$ctr")
  nsenter -t "$PID" -n ip route replace 10.45.0.0/16 via 10.20.6.14
done
ui_info "N6 return routes configured (10.45.0.0/16 via UPF 10.20.6.14 — NAT disabled)"

for i in $(seq 1 30); do
  if docker exec scenario-b-tools which iperf3 curl ping >/dev/null 2>&1; then
    ui_info "Tools sidecar (scenario-b-tools) ready"
    exit 0
  fi
  ui_progress "Waiting for scenario-b-tools packages (${i}/30)..."
  sleep 2
done
ui_progress_done
ui_warn "Tools sidecar still installing packages."
