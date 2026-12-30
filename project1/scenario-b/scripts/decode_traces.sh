#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/data/scenario-b"
source "$REPO_ROOT/scripts/ui.sh"

if ! command -v tshark >/dev/null 2>&1; then
  ui_warn "tshark not installed; skipping PCAP decodes."
  exit 0
fi

if [[ -f "$OUT_DIR/p3_n3_gtpu.pcap" ]]; then
  tshark -r - -Y "gtp" -T fields \
    -e frame.number -e frame.time_relative -e ip.src -e ip.dst -e udp.dstport -e gtp.teid -e _ws.col.Info \
    < "$OUT_DIR/p3_n3_gtpu.pcap" 2>/dev/null | head -n 30 > "$OUT_DIR/decode_n3_gtpu.txt" || true
fi

if [[ -f "$OUT_DIR/p5_n6_ip.pcap" ]]; then
  tshark -r - -Y "ip.addr == 10.45.0.0/16" -T fields \
    -e frame.number -e frame.time_relative -e ip.src -e ip.dst -e _ws.col.Protocol -e _ws.col.Info \
    < "$OUT_DIR/p5_n6_ip.pcap" 2>/dev/null | head -n 30 > "$OUT_DIR/decode_n6_inner_ip.txt" || true
fi

if [[ -f "$OUT_DIR/p2_n2_ngap.pcap" ]]; then
  tshark -r - -Y "ngap || sctp" -c 30 < "$OUT_DIR/p2_n2_ngap.pcap" > "$OUT_DIR/decode_n2_ngap.txt" 2>/dev/null || true
fi

if [[ -f "$OUT_DIR/p4_n4_pfcp.pcap" ]]; then
  tshark -r - -Y "pfcp" -c 30 < "$OUT_DIR/p4_n4_pfcp.pcap" > "$OUT_DIR/decode_n4_pfcp.txt" 2>/dev/null || true
fi

if [[ -f "$OUT_DIR/p_sbi_http.pcap" ]]; then
  tshark -r - -d tcp.port==7777,http2 -Y "http2" -c 30 < "$OUT_DIR/p_sbi_http.pcap" > "$OUT_DIR/decode_sbi_http2.txt" 2>/dev/null || true
fi

n3_cnt=$(wc -l < "$OUT_DIR/decode_n3_gtpu.txt" 2>/dev/null || echo 0)
n6_cnt=$(wc -l < "$OUT_DIR/decode_n6_inner_ip.txt" 2>/dev/null || echo 0)
n2_cnt=$(wc -l < "$OUT_DIR/decode_n2_ngap.txt" 2>/dev/null || echo 0)
ui_info "Decoded traces -> N3 GTP-U: ${n3_cnt} lines | N6 Inner IP: ${n6_cnt} lines | N2 SCTP/NGAP: ${n2_cnt} lines"
