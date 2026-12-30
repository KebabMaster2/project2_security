#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/data/scenario-b"
mkdir -p "$OUT_DIR"
source "$REPO_ROOT/scripts/ui.sh"

ui_banner "SCENARIO B │ 5G SA STACK VERIFICATION & MULTI-INTERFACE CAPTURE" "Open5GS + UERANSIM + N6 DN + Prometheus/Grafana"

"$SCRIPT_DIR/wait_for_ready.sh" || exit 1

ui_step "1/4" "Checking container health & saving NF logs..."
docker ps --filter "name=scenario-b-" --format "table {{.Names}}\t{{.Status}}\t{{.Networks}}" > "$OUT_DIR/containers.txt"
docker exec scenario-b-tools ip addr show uesimtun0 > "$OUT_DIR/ue_tun.txt"
docker exec scenario-b-tools ip rule list >> "$OUT_DIR/ue_tun.txt"

running_cnt=$(docker ps --filter "name=scenario-b-" --filter "status=running" -q | wc -l)
ui_info "Active 5G/Observability containers: ${running_cnt} running (saved containers.txt & ue_tun.txt)"

for svc in ue gnb amf smf upf ausf udm udr nrf scp pcf; do
  docker logs "scenario-b-$svc" > "$OUT_DIR/log_${svc}.txt" 2>&1 || true
done
ui_info "Saved 11 NF/RAN logs -> data/scenario-b/log_<nf>.txt"

get_br_for_subnet() {
  local sub="$1"
  docker network ls -q | while read -r net; do
    if docker network inspect "$net" | grep -q "\"$sub\""; then
      echo "br-${net:0:12}"
      break
    fi
  done
}

ui_step "2/4" "Capturing packets across N2, N3, SBI, N4, and N6 interfaces..."
N2_BR=$(get_br_for_subnet "10.20.2.0/24")
N3_BR=$(get_br_for_subnet "10.20.3.0/24")
SBI_BR=$(get_br_for_subnet "10.20.4.0/24")
N4_BR=$(get_br_for_subnet "10.20.5.0/24")
N6_BR=$(get_br_for_subnet "10.20.6.0/24")

[[ -n "$N2_BR" ]] && tcpdump -s 128 -i "$N2_BR" -w "$OUT_DIR/p2_n2_ngap.pcap" >/dev/null 2>&1 & P2=$!
[[ -n "$N3_BR" ]] && tcpdump -s 128 -i "$N3_BR" -w "$OUT_DIR/p3_n3_gtpu.pcap" >/dev/null 2>&1 & P3=$!
[[ -n "$SBI_BR" ]] && tcpdump -s 128 -i "$SBI_BR" -w "$OUT_DIR/p_sbi_http.pcap" >/dev/null 2>&1 & PSBI=$!
[[ -n "$N4_BR" ]] && tcpdump -s 128 -i "$N4_BR" -w "$OUT_DIR/p4_n4_pfcp.pcap" >/dev/null 2>&1 & P4=$!
[[ -n "$N6_BR" ]] && tcpdump -s 128 -i "$N6_BR" -w "$OUT_DIR/p5_n6_ip.pcap" >/dev/null 2>&1 & P5=$!
sleep 1

ui_step "3/4" "Running end-to-end 5G user-plane baseline tests (UE -> gNB -> UPF -> DN)..."
UE_IP=$(docker exec scenario-b-tools ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1)

docker exec scenario-b-tools ping -I uesimtun0 -c 5 -W 2 10.20.6.20 > "$OUT_DIR/ping_baseline.txt" 2>&1 || true
ping_summary=$(awk -F'[,=]' '/packets transmitted/ {loss=$3} /rtt min/ {rtt=$2} END {gsub(/^ /,"",loss); print loss" | RTT min/avg/max="rtt" ms"}' "$OUT_DIR/ping_baseline.txt")
ui_info "5G ICMP Ping : $ping_summary"

docker exec scenario-b-tools curl --interface uesimtun0 -i -sS -w "\nTIME_CONNECT=%{time_connect}s TIME_TOTAL=%{time_total}s\n" http://10.20.6.20:80/ > "$OUT_DIR/http_baseline.txt" 2>&1 || true
http_code=$(awk 'NR==1 {print $2" "$3}' "$OUT_DIR/http_baseline.txt")
http_times=$(grep "TIME_CONNECT=" "$OUT_DIR/http_baseline.txt" || true)
ui_info "5G HTTP GET  : HTTP $http_code ($http_times)"

docker exec scenario-b-tools iperf3 -B "$UE_IP" -c 10.20.6.21 -p 5201 -t 4 -J > "$OUT_DIR/tcp_baseline.json" 2>&1 || true
tcp_val=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(f"{d["end"]["sum_received"]["bits_per_second"]/1e6:.1f} Mbps (retransmits: {d["end"]["sum_sent"].get("retransmits",0)})")' "$OUT_DIR/tcp_baseline.json" 2>/dev/null || echo "N/A")
ui_info "5G TCP Flow  : $tcp_val"

docker exec scenario-b-tools iperf3 -B "$UE_IP" -c 10.20.6.22 -p 5202 -u -b 20M -t 4 -J > "$OUT_DIR/udp_baseline.json" 2>&1 || true
udp_val=$(python3 -c 'import json,sys; s=json.load(open(sys.argv[1]))["end"]["sum"]; print(f"{s["bits_per_second"]/1e6:.2f} Mbps (loss: {s.get("lost_percent",0):.2f}%, jitter: {s.get("jitter_ms",0):.3f} ms)")' "$OUT_DIR/udp_baseline.json" 2>/dev/null || echo "N/A")
ui_info "5G UDP Flow  : $udp_val"

sleep 1
kill "${P2:-}" "${P3:-}" "${PSBI:-}" "${P4:-}" "${P5:-}" 2>/dev/null || true
wait "${P2:-}" "${P3:-}" "${PSBI:-}" "${P4:-}" "${P5:-}" 2>/dev/null || true

ui_step "4/4" "Decoding captured 5G protocol traces with tshark..."
"$SCRIPT_DIR/decode_traces.sh"
ui_ok "Scenario B baseline verification & PCAP decodes saved -> $OUT_DIR"
