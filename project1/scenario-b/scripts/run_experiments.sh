#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/data/scenario-b"
RAW_DIR="$OUT_DIR/raw"
PROM_STATE="$REPO_ROOT/scenario-b/exporter/latest_metrics.prom"
mkdir -p "$OUT_DIR" "$RAW_DIR"
source "$REPO_ROOT/scripts/ui.sh"

REPS="${REPS:-4}"
DURATION="${DURATION:-6}"
MODE_LABEL="FULL (${REPS} reps x ${DURATION}s)"
if [[ "${1:-}" == "--quick" ]]; then
  REPS="${REPS:-3}"
  DURATION="${DURATION:-3}"
  MODE_LABEL="QUICK (${REPS} reps x ${DURATION}s)"
fi

ui_banner "SCENARIO B │ 5G SA IMPAIRMENT BENCHMARK (N3 vs. N6)" "Mode: ${MODE_LABEL} | Output: data/scenario-b/metrics.csv"

"$SCRIPT_DIR/wait_for_ready.sh" || exit 1

find_veth_by_subnet() {
  local ctr="$1"
  local sub_prefix="$2"
  local pid ifname peer_idx
  pid=$(docker inspect -f '{{.State.Pid}}' "$ctr")
  ifname=$(nsenter -t "$pid" -n ip -4 -o addr show | awk -v s="$sub_prefix" '$4 ~ s {print $2; exit}')
  if [[ -n "$ifname" ]]; then
    peer_idx=$(nsenter -t "$pid" -n ip -o link show "$ifname" | sed -n 's/.*@if\([0-9]*\).*/\1/p')
    if [[ -n "$peer_idx" ]]; then
      ip -o link | awk -F': ' -v idx="$peer_idx" '$1 == idx {print $2}' | cut -d@ -f1
    fi
  fi
}

GNB_N3_VETH=$(find_veth_by_subnet "scenario-b-gnb" "10\.20\.3\.")
UPF_N3_VETH=$(find_veth_by_subnet "scenario-b-upf" "10\.20\.3\.")
UPF_N6_VETH=$(find_veth_by_subnet "scenario-b-upf" "10\.20\.6\.")
NGINX_N6_VETH=$(find_veth_by_subnet "scenario-b-nginx" "10\.20\.6\.")
IPERF_TCP_VETH=$(find_veth_by_subnet "scenario-b-iperf3-tcp" "10\.20\.6\.")
IPERF_UDP_VETH=$(find_veth_by_subnet "scenario-b-iperf3-udp" "10\.20\.6\.")

ui_info "N3 veths : gNB=${GNB_N3_VETH}, UPF=${UPF_N3_VETH}"
ui_info "N6 veths : UPF=${UPF_N6_VETH}, Nginx=${NGINX_N6_VETH}, iperfTCP=${IPERF_TCP_VETH}, iperfUDP=${IPERF_UDP_VETH}"

ALL_VETHS=("$GNB_N3_VETH" "$UPF_N3_VETH" "$UPF_N6_VETH" "$NGINX_N6_VETH" "$IPERF_TCP_VETH" "$IPERF_UDP_VETH")

clear_all_tc() {
  for v in "${ALL_VETHS[@]}"; do
    [[ -n "$v" ]] && tc qdisc del dev "$v" root 2>/dev/null || true
  done
}

apply_tc_location() {
  local cond="$1"
  local loc="$2"
  clear_all_tc
  if [[ "$loc" == "none" ]]; then
    TC_DESC="None (unimpaired 5G SA baseline)"
    return 0
  fi

  local targets=()
  if [[ "$loc" == "n3" ]]; then
    targets=("$GNB_N3_VETH" "$UPF_N3_VETH")
  elif [[ "$loc" == "n6" ]]; then
    targets=("$UPF_N6_VETH" "$NGINX_N6_VETH" "$IPERF_TCP_VETH" "$IPERF_UDP_VETH")
  fi

  case "$cond" in
    delay_50ms)  TC_DESC="netem delay 25ms symmetric on ${loc^^} (+50ms RTT)" ;;
    loss_1pct)   TC_DESC="netem loss 0.5% symmetric on ${loc^^} (≈1.0% RTT loss)" ;;
    rate_20mbit) TC_DESC="tbf rate 20mbit burst 64kb latency 400ms on ${loc^^}" ;;
  esac

  for v in "${targets[@]}"; do
    [[ -z "$v" ]] && continue
    case "$cond" in
      delay_50ms)  tc qdisc add dev "$v" root netem delay 25ms ;;
      loss_1pct)   tc qdisc add dev "$v" root netem loss 0.5% ;;
      rate_20mbit) tc qdisc add dev "$v" root tbf rate 20mbit burst 64kb latency 400ms ;;
    esac
  done
}

update_prom_state() {
  cat > "$PROM_STATE" <<EOF
# TYPE fiveg_experiment_tcp_mbps gauge
fiveg_experiment_tcp_mbps $1
# TYPE fiveg_experiment_tcp_retransmits gauge
fiveg_experiment_tcp_retransmits $2
# TYPE fiveg_experiment_udp_goodput_mbps gauge
fiveg_experiment_udp_goodput_mbps $3
# TYPE fiveg_experiment_udp_loss_pct gauge
fiveg_experiment_udp_loss_pct $4
# TYPE fiveg_experiment_udp_jitter_ms gauge
fiveg_experiment_udp_jitter_ms $5
EOF
}

measure_once() {
  local cond="$1"
  local loc="$2"
  local rep="$3"
  local status="ok"
  local ue_ip

  ue_ip=$(docker exec scenario-b-tools ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1)
  docker exec scenario-b-tools ping -I uesimtun0 -c 1 -W 1 10.20.6.20 >/dev/null 2>&1 || true

  # 1. ICMP
  ui_progress "[Rep ${rep}/${REPS}] Step 1/4: ICMP ping over uesimtun0 (150 pkts @ 20ms)..."
  local ping_out="$RAW_DIR/${cond}_${loc}_rep${rep}_ping.txt"
  docker exec scenario-b-tools ping -I uesimtun0 -c 150 -i 0.02 -W 2 10.20.6.20 > "$ping_out" 2>&1 || true
  read -r icmp_loss rtt_min rtt_avg rtt_max rtt_mdev < <(python3 -c '
import re, sys
txt = open(sys.argv[1]).read()
m_loss = re.search(r"(\d+(?:\.\d+)?)% packet loss", txt)
m_rtt = re.search(r"rtt min/avg/max/mdev = ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+)", txt)
loss = m_loss.group(1) if m_loss else "NaN"
if m_rtt:
    print(loss, m_rtt.group(1), m_rtt.group(2), m_rtt.group(3), m_rtt.group(4))
else:
    print(loss, "NaN", "NaN", "NaN", "NaN")
' "$ping_out")
  [[ "$rtt_avg" == "NaN" ]] && status="partial_fail"

  # 2. HTTP (5 requests)
  ui_progress "[Rep ${rep}/${REPS}] Step 2/4: HTTP GET x5 over uesimtun0..."
  local http_out="$RAW_DIR/${cond}_${loc}_rep${rep}_http.txt"
  : > "$http_out"
  for _ in 1 2 3 4 5; do
    docker exec scenario-b-tools curl --interface uesimtun0 -o /dev/null -s --connect-timeout 3 --max-time 6 -w "%{http_code} %{time_connect} %{time_total}\n" http://10.20.6.20:80/ >> "$http_out" 2>&1 || echo "000 NaN NaN" >> "$http_out"
  done
  read -r http_conn_s http_time_s http_ok_cnt < <(python3 -c '
import sys, numpy as np
conns, tots, oks = [], [], 0
for line in open(sys.argv[1]):
    parts = line.strip().split()
    if len(parts) == 3 and parts[0] == "200":
        oks += 1
        conns.append(float(parts[1]))
        tots.append(float(parts[2]))
print(f"{np.mean(conns):.6f}" if conns else "NaN", f"{np.mean(tots):.6f}" if tots else "NaN", oks)
' "$http_out")
  [[ "$http_ok_cnt" -lt 5 ]] && status="partial_fail"

  # 3. TCP iperf3 (with retry in case iperf3 -s is still closing prior session)
  ui_progress "[Rep ${rep}/${REPS}] Step 3/4: TCP throughput (${DURATION}s -> 10.20.6.21:5201)..."
  local tcp_out="$RAW_DIR/${cond}_${loc}_rep${rep}_tcp.json"
  local tcp_mbps="NaN" retr="NaN"
  for _attempt in 1 2 3; do
    timeout $((DURATION + 12)) docker exec scenario-b-tools iperf3 -B "$ue_ip" -c 10.20.6.21 -p 5201 -t "$DURATION" --connect-timeout 3000 -J > "$tcp_out" 2>&1 || true
    read -r tcp_mbps retr < <(python3 -c '
import sys, json
try:
    d = json.load(open(sys.argv[1]))
    mbps = round(d["end"]["sum_received"]["bits_per_second"] / 1e6, 3)
    r = d["end"]["sum_sent"].get("retransmits", 0)
    print(mbps, r)
except Exception:
    print("NaN NaN")
' "$tcp_out")
    [[ "$tcp_mbps" != "NaN" ]] && break
    sleep 1.5
  done
  [[ "$tcp_mbps" == "NaN" ]] && status="partial_fail"

  sleep 1

  # 4. UDP iperf3 (with retry)
  ui_progress "[Rep ${rep}/${REPS}] Step 4/4: UDP goodput/loss/jitter (${DURATION}s -> 10.20.6.22:5202)..."
  local udp_out="$RAW_DIR/${cond}_${loc}_rep${rep}_udp.json"
  local udp_offered_mbps="NaN" udp_goodput_mbps="NaN" udp_loss="NaN" udp_jitter="NaN"
  for _attempt in 1 2 3; do
    timeout $((DURATION + 12)) docker exec scenario-b-tools iperf3 -B "$ue_ip" -c 10.20.6.22 -p 5202 -u -b 20M -t "$DURATION" --connect-timeout 3000 -J > "$udp_out" 2>&1 || true
    read -r udp_offered_mbps udp_goodput_mbps udp_loss udp_jitter < <(python3 -c '
import sys, json
try:
    d = json.load(open(sys.argv[1]))
    s = d["end"]["sum"]
    offered = s["bits_per_second"] / 1e6
    loss = float(s.get("lost_percent", 0.0))
    goodput = offered * (1.0 - loss / 100.0)
    jit = float(s.get("jitter_ms", 0.0))
    print(round(offered, 3), round(goodput, 3), round(loss, 3), round(jit, 3))
except Exception:
    print("NaN NaN NaN NaN")
' "$udp_out")
    [[ "$udp_goodput_mbps" != "NaN" ]] && break
    sleep 1.5
  done
  [[ "$udp_goodput_mbps" == "NaN" ]] && status="partial_fail"

  sleep 0.5

  ui_progress_done
  local badge="${C_GREEN}OK${C_RESET}"
  [[ "$status" != "ok" ]] && badge="${C_YELLOW}WARN${C_RESET}"
  local http_ms
  http_ms=$(python3 -c "import sys; v=sys.argv[1]; print('NaN' if v=='NaN' else f'{float(v)*1000:.2f}')" "$http_time_s")

  printf "      [Rep %d/%d] %b │ RTT: %6s ms (loss %4s%%) │ TCP: %7s Mbps (%4s retr) │ UDP: %6s Mbps (loss %5s%%, jit %5s ms) │ HTTP: %6s ms\n" \
    "$rep" "$REPS" "$badge" "$rtt_avg" "$icmp_loss" "$tcp_mbps" "$retr" "$udp_goodput_mbps" "$udp_loss" "$udp_jitter" "$http_ms"

  update_prom_state "$tcp_mbps" "$retr" "$udp_goodput_mbps" "$udp_loss" "$udp_jitter"
  echo "scenario_b,$cond,$loc,$rep,$status,$icmp_loss,$rtt_min,$rtt_avg,$rtt_max,$rtt_mdev,$tcp_mbps,$retr,$udp_offered_mbps,$udp_goodput_mbps,$udp_loss,$udp_jitter,$http_conn_s,$http_time_s" >> "$OUT_DIR/metrics.csv"
}

trap clear_all_tc EXIT
echo "scenario,condition,location,repetition,status,icmp_loss_pct,rtt_min_ms,rtt_avg_ms,rtt_max_ms,rtt_mdev_ms,tcp_throughput_mbps,tcp_retransmits,udp_offered_mbps,udp_goodput_mbps,udp_loss_pct,udp_jitter_ms,http_connect_s,http_time_s" > "$OUT_DIR/metrics.csv"

EXPERIMENTS=(
  "baseline:none"
  "delay_50ms:n3"
  "delay_50ms:n6"
  "loss_1pct:n3"
  "loss_1pct:n6"
  "rate_20mbit:n3"
  "rate_20mbit:n6"
)

TOTAL=${#EXPERIMENTS[@]}
IDX=0

for entry in "${EXPERIMENTS[@]}"; do
  IDX=$((IDX + 1))
  IFS=':' read -r cond loc <<< "$entry"
  apply_tc_location "$cond" "$loc"
  echo ""
  ui_step "${IDX}/${TOTAL}" "Condition: ${cond} | Location: ${loc^^}  —  ${TC_DESC}"

  if [[ "$loc" == "n3" && -n "$GNB_N3_VETH" ]]; then
    tc -s qdisc show dev "$GNB_N3_VETH" > "$RAW_DIR/tc_${cond}_${loc}_before.txt"
  elif [[ "$loc" == "n6" && -n "$UPF_N6_VETH" ]]; then
    tc -s qdisc show dev "$UPF_N6_VETH" > "$RAW_DIR/tc_${cond}_${loc}_before.txt"
  fi

  P_N3=""
  P_N6=""
  if [[ "${CAPTURE_SWEEP:-1}" -eq 1 ]]; then
    [[ -n "$GNB_N3_VETH" ]] && tcpdump -s 128 -c 50000 -i "$GNB_N3_VETH" -w "$OUT_DIR/n3_${cond}_${loc}.pcap" >/dev/null 2>&1 & P_N3=$!
    [[ -n "$UPF_N6_VETH" ]] && tcpdump -s 128 -c 50000 -i "$UPF_N6_VETH" -w "$OUT_DIR/n6_${cond}_${loc}.pcap" >/dev/null 2>&1 & P_N6=$!
  fi

  for rep in $(seq 1 "$REPS"); do
    measure_once "$cond" "$loc" "$rep"
  done

  [[ -n "${P_N3:-}" ]] && kill "${P_N3}" 2>/dev/null || true
  [[ -n "${P_N6:-}" ]] && kill "${P_N6}" 2>/dev/null || true
  [[ -n "${P_N3:-}" ]] && wait "${P_N3}" 2>/dev/null || true
  [[ -n "${P_N6:-}" ]] && wait "${P_N6}" 2>/dev/null || true

  if [[ "$loc" == "n3" && -n "$GNB_N3_VETH" ]]; then
    tc -s qdisc show dev "$GNB_N3_VETH" > "$RAW_DIR/tc_${cond}_${loc}_after.txt"
  elif [[ "$loc" == "n6" && -n "$UPF_N6_VETH" ]]; then
    tc -s qdisc show dev "$UPF_N6_VETH" > "$RAW_DIR/tc_${cond}_${loc}_after.txt"
  fi
done

clear_all_tc
echo ""
ui_ok "Scenario B measurements completed -> $OUT_DIR/metrics.csv"
