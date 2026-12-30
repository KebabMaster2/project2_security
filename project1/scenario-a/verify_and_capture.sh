#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/data/scenario-a"
mkdir -p "$OUT_DIR"
source "$REPO_ROOT/scripts/ui.sh"

ui_banner "SCENARIO A │ BASELINE VERIFICATION & PACKET CAPTURE" "Saving full details to data/scenario-a/"

ui_step "1/4" "Inspecting namespaces, routes, and Docker services..."
{
  echo "=== 1. Network Namespaces ==="
  ip netns list
  for ns in ue access core app; do
    echo "--- Namespace: $ns ---"
    ip netns exec "$ns" ip -br addr
    ip netns exec "$ns" ip route
  done
  echo "=== 2. Docker Bridge & Services ==="
  docker network inspect sc_a_net --format '{{.Name}}: {{range .IPAM.Config}}{{.Subnet}} (gw {{.Gateway}}){{end}}'
  docker ps --filter "name=sc_a_" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
  docker exec sc_a_nginx netstat -tulnp 2>/dev/null || true
} > "$OUT_DIR/topology_verification.txt"

for ns in ue access core app; do
  addrs=$(ip netns exec "$ns" ip -4 -br addr | awk '{print $1"="$3}' | paste -sd ", " -)
  ui_info "$(printf '%-8s' "$ns") : $addrs"
done
while read -r line; do
  ui_info "Docker   : $line"
done < <(docker ps --filter "name=sc_a_" --format "{{.Names}} ({{.Status}})")

ui_step "2/4" "Starting packet captures on ue (veth-ue) and core (veth-core-app)..."
ip netns exec ue tcpdump -s 128 -i veth-ue -w "$OUT_DIR/ue_hop.pcap" >/dev/null 2>&1 &
PID_UE=$!
ip netns exec core tcpdump -s 128 -i veth-core-app -w "$OUT_DIR/core_hop.pcap" >/dev/null 2>&1 &
PID_CORE=$!
sleep 1

ui_step "3/4" "Running baseline connectivity & throughput checks (ICMP, HTTP, TCP, UDP)..."
ip netns exec ue ping -c 2 -W 2 10.0.4.10 >/dev/null 2>&1 || true

ip netns exec ue ping -c 5 -W 2 10.0.4.10 > "$OUT_DIR/ping_baseline.txt" 2>&1 || true
ping_summary=$(awk -F'[,=]' '/packets transmitted/ {loss=$3} /rtt min/ {rtt=$2} END {gsub(/^ /,"",loss); print loss" | RTT min/avg/max="rtt" ms"}' "$OUT_DIR/ping_baseline.txt")
ui_info "ICMP Ping : $ping_summary"

ip netns exec ue curl -i -sS --max-time 5 -w "\nTIME_CONNECT=%{time_connect}s TIME_TOTAL=%{time_total}s\n" http://10.0.4.10:80/ > "$OUT_DIR/http_baseline.txt" 2>&1 || true
http_code=$(awk 'NR==1 {print $2" "$3}' "$OUT_DIR/http_baseline.txt")
http_times=$(grep "TIME_CONNECT=" "$OUT_DIR/http_baseline.txt" || true)
ui_info "HTTP GET  : HTTP $http_code ($http_times)"

ip netns exec ue iperf3 -c 10.0.4.20 -p 5201 -t 4 -J > "$OUT_DIR/tcp_baseline.json" 2>&1 || true
tcp_val=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(f"{d["end"]["sum_received"]["bits_per_second"]/1e6:.1f} Mbps (retransmits: {d["end"]["sum_sent"].get("retransmits",0)})")' "$OUT_DIR/tcp_baseline.json" 2>/dev/null || echo "N/A")
ui_info "TCP Flow  : $tcp_val"

ip netns exec ue iperf3 -c 10.0.4.21 -p 5202 -u -b 20M -t 4 -J > "$OUT_DIR/udp_baseline.json" 2>&1 || true
udp_val=$(python3 -c 'import json,sys; s=json.load(open(sys.argv[1]))["end"]["sum"]; print(f"{s["bits_per_second"]/1e6:.2f} Mbps (loss: {s.get("lost_percent",0):.2f}%, jitter: {s.get("jitter_ms",0):.3f} ms)")' "$OUT_DIR/udp_baseline.json" 2>/dev/null || echo "N/A")
ui_info "UDP Flow  : $udp_val"

sleep 1
kill "$PID_UE" "$PID_CORE" 2>/dev/null || true
wait "$PID_UE" "$PID_CORE" 2>/dev/null || true

ui_step "4/4" "Decoding PCAP headers with tshark..."
if command -v tshark >/dev/null 2>&1; then
  tshark -r - -c 30 < "$OUT_DIR/ue_hop.pcap" > "$OUT_DIR/tshark_ue_hop.txt" 2>/dev/null || true
  tshark -r - -c 30 < "$OUT_DIR/core_hop.pcap" > "$OUT_DIR/tshark_core_hop.txt" 2>/dev/null || true
  ui_info "Saved tshark_ue_hop.txt ($(wc -l < "$OUT_DIR/tshark_ue_hop.txt") frames) & tshark_core_hop.txt ($(wc -l < "$OUT_DIR/tshark_core_hop.txt") frames)"
fi
ui_ok "Scenario A verification complete -> $OUT_DIR"
