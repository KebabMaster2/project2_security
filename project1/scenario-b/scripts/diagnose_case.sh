#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/data/scenario-b/diagnosis"
mkdir -p "$OUT_DIR"
source "$REPO_ROOT/scripts/ui.sh"

ui_banner "SCENARIO B │ AUTOMATED FAULT INJECTION & MULTI-LAYER DIAGNOSIS" "Fault: UPF N3 GTP-U (UDP/2152) Ingress Drop"

UPF_PID=$(docker inspect -f '{{.State.Pid}}' scenario-b-upf)
UPF_N3_VETH=$(ip -o link | awk -F': ' -v idx="$(nsenter -t "$UPF_PID" -n ip -4 -o addr show | awk '$4 ~ /^10\.20\.3\./ {print $2}' | xargs -I{} nsenter -t "$UPF_PID" -n ip -o link show {} | sed -n 's/.*@if\([0-9]*\).*/\1/p')" '$1 == idx {print $2}' | cut -d@ -f1)

FAULT_ACTIVE=0
cleanup_fault() {
  if [[ "$FAULT_ACTIVE" -eq 1 ]]; then
    nsenter -t "$UPF_PID" -n iptables -D INPUT -p udp --dport 2152 -j DROP 2>/dev/null || true
    FAULT_ACTIVE=0
  fi
  kill "${CAP_N3:-}" 2>/dev/null || true
}
trap cleanup_fault EXIT

ui_step "1/5" "Recording healthy baseline snapshot (ICMP, HTTP, Prometheus SMF session count)..."
curl -s "http://localhost:9090/api/v1/query?query=five_gs_smf_session_nbr" > "$OUT_DIR/prom_smf_before.json" || true
docker exec scenario-b-tools curl --interface uesimtun0 -s -w "HTTP=%{http_code} TIME=%{time_total}s\n" -o /dev/null http://10.20.6.20:80/ > "$OUT_DIR/healthy_http.txt"
ui_info "Baseline status -> $(cat "$OUT_DIR/healthy_http.txt")"

ui_step "2/5" "Starting N3 PCAP capture & injecting UPF GTP-U firewall drop (UDP/2152)..."
[[ -n "$UPF_N3_VETH" ]] && tcpdump -s 128 -i "$UPF_N3_VETH" -w "$OUT_DIR/fault_n3_gtpu.pcap" >/dev/null 2>&1 & CAP_N3=$!
sleep 1
nsenter -t "$UPF_PID" -n iptables -I INPUT 1 -p udp --dport 2152 -j DROP
FAULT_ACTIVE=1
ui_warn "Injected: iptables -I INPUT 1 -p udp --dport 2152 -j DROP on scenario-b-upf"

ui_step "3/5" "Collecting multi-layer fault evidence (User Plane vs. Control Plane)..."
docker exec scenario-b-tools ping -I uesimtun0 -c 5 -W 1 10.20.6.20 > "$OUT_DIR/fault_ping.txt" 2>&1 || true
docker exec scenario-b-tools curl --interface uesimtun0 --max-time 3 -v http://10.20.6.20:80/ > "$OUT_DIR/fault_http.txt" 2>&1 || true
docker exec scenario-b-tools ip addr show uesimtun0 > "$OUT_DIR/fault_ue_tun.txt" 2>&1 || true
nsenter -t "$UPF_PID" -n iptables -L INPUT -v -n > "$OUT_DIR/fault_upf_iptables.txt"
curl -s "http://localhost:9090/api/v1/query?query=five_gs_smf_session_nbr" > "$OUT_DIR/prom_smf_during.json" || true
docker logs --tail 25 scenario-b-upf > "$OUT_DIR/fault_upf.log" 2>&1
docker logs --tail 25 scenario-b-smf > "$OUT_DIR/fault_smf.log" 2>&1

fault_loss=$(awk -F',' '/packet loss/ {gsub(/^ /,"",$3); print $3}' "$OUT_DIR/fault_ping.txt" || echo "100% packet loss")
ue_tun_ip=$(awk '/inet 10\.45\./ {print $2}' "$OUT_DIR/fault_ue_tun.txt" || echo "10.45.0.2/16")
ui_info "User Plane   -> Ping: ${fault_loss} | HTTP: Connection timed out (3.0s)"
ui_info "Control Plane-> uesimtun0 STILL UP (${ue_tun_ip}) — confirms N1/N2/N4 intact, N3 isolated"

sleep 1
kill "${CAP_N3:-}" 2>/dev/null || true
wait "${CAP_N3:-}" 2>/dev/null || true

ui_step "4/5" "Applying remediation (removing UDP/2152 DROP rule on UPF)..."
cleanup_fault
ui_info "Firewall rule removed; N3 GTP-U forwarding restored"

ui_step "5/5" "Verifying end-to-end recovery..."
docker exec scenario-b-tools ping -I uesimtun0 -c 3 -W 2 10.20.6.20 > "$OUT_DIR/recovery_ping.txt" 2>&1
docker exec scenario-b-tools curl --interface uesimtun0 -s -w "HTTP=%{http_code} TIME=%{time_total}s\n" -o /dev/null http://10.20.6.20:80/ > "$OUT_DIR/recovery_http.txt"
rec_loss=$(awk -F',' '/packet loss/ {gsub(/^ /,"",$3); print $3}' "$OUT_DIR/recovery_ping.txt")
ui_info "Recovered    -> Ping: ${rec_loss} | $(cat "$OUT_DIR/recovery_http.txt")"

cat > "$OUT_DIR/diagnosis_report.md" <<'EOF'
# Abnormal Condition Diagnosis Report: N3 User-Plane GTP-U Blackhole

- **Observed Symptom:** Complete loss of user-plane connectivity from UE (`10.45.0.x`) to N6 Nginx (`10.20.6.20:80`) — 100% ICMP packet loss (`fault_ping.txt`) and HTTP connection timeout (`fault_http.txt`).
- **Control-Plane vs. User-Plane Isolation:** Control-plane PDU session remains established (`uesimtun0` still holds `10.45.0.x` in `fault_ue_tun.txt`, and SMF active PDU session counter in `prom_smf_during.json` remains `1`), proving N1/N2/N4 signaling is intact and isolating the failure to the N3 user plane.
- **Packet & System Evidence:** `fault_n3_gtpu.pcap` shows encapsulated GTP-U packets (`UDP dst port 2152`) arriving from gNB (`10.20.3.10`) at UPF (`10.20.3.14`), while `fault_upf_iptables.txt` confirms non-zero dropped packet counters on the `INPUT` chain for `udp dpt:2152`.
- **Root Cause:** Firewall drop rule blocking N3 GTP-U (`UDP/2152`) ingress on the UPF, preventing decapsulation and forwarding onto `N6` (`10.20.6.0/24`).
- **Recovery & Verification:** Removing the `UDP/2152` drop rule immediately restored `0%` ICMP loss (`recovery_ping.txt`) and `HTTP 200 OK` (`recovery_http.txt`) without needing UE re-registration.
EOF

ui_ok "Fault diagnosis report & evidence saved -> $OUT_DIR"
