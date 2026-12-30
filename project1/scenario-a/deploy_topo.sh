#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$REPO_ROOT/scripts/ui.sh"

ui_banner "SCENARIO A │ TOPOLOGY DEPLOYMENT" "Linux Network Namespaces (ue -> access -> core -> app) + Docker Bridge (sc_a_net)"

ui_step "1/4" "Cleaning up any previous namespaces and containers..."
for ns in ue access core app; do
  ip netns del "$ns" 2>/dev/null || true
done
docker rm -f sc_a_nginx sc_a_iperf3_tcp sc_a_iperf3_udp sc_a_iperf3 >/dev/null 2>&1 || true
docker network rm sc_a_net >/dev/null 2>&1 || true
ui_info "Previous lab state cleared"

ui_step "2/4" "Creating 4 network namespaces and veth point-to-point links..."
for ns in ue access core app; do
  ip netns add "$ns"
  ip netns exec "$ns" ip link set lo up
done

ip link add veth-ue type veth peer name veth-acc-ue
ip link add veth-acc-core type veth peer name veth-core-acc
ip link add veth-core-app type veth peer name veth-app

ip link set veth-ue netns ue
ip link set veth-acc-ue netns access
ip link set veth-acc-core netns access
ip link set veth-core-acc netns core
ip link set veth-core-app netns core
ip link set veth-app netns app

sysctl -w net.ipv4.ip_forward=1 >/dev/null
sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
sysctl -w net.ipv4.conf.default.rp_filter=0 >/dev/null

# UE (10.0.1.10/24)
ip netns exec ue ip addr add 10.0.1.10/24 dev veth-ue
ip netns exec ue ip link set veth-ue up
ip netns exec ue ip route add default via 10.0.1.1

# Access (10.0.1.1/24, 10.0.2.1/24)
ip netns exec access ip addr add 10.0.1.1/24 dev veth-acc-ue
ip netns exec access ip addr add 10.0.2.1/24 dev veth-acc-core
ip netns exec access ip link set veth-acc-ue up
ip netns exec access ip link set veth-acc-core up
ip netns exec access sysctl -w net.ipv4.ip_forward=1 >/dev/null
ip netns exec access sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
ip netns exec access ip route add 10.0.3.0/24 via 10.0.2.2
ip netns exec access ip route add 10.0.4.0/24 via 10.0.2.2

# Core (10.0.2.2/24, 10.0.3.1/24)
ip netns exec core ip addr add 10.0.2.2/24 dev veth-core-acc
ip netns exec core ip addr add 10.0.3.1/24 dev veth-core-app
ip netns exec core ip link set veth-core-acc up
ip netns exec core ip link set veth-core-app up
ip netns exec core sysctl -w net.ipv4.ip_forward=1 >/dev/null
ip netns exec core sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
ip netns exec core ip route add 10.0.1.0/24 via 10.0.2.1
ip netns exec core ip route add 10.0.4.0/24 via 10.0.3.2
ui_info "ue (10.0.1.10) <-> access (10.0.1.1 / 10.0.2.1) <-> core (10.0.2.2 / 10.0.3.1)"

ui_step "3/4" "Launching Docker bridge (10.0.4.0/24) & application containers..."
docker network create --driver bridge --subnet 10.0.4.0/24 --gateway 10.0.4.1 sc_a_net >/dev/null
docker run -d --name sc_a_nginx --cap-add NET_ADMIN --network sc_a_net --ip 10.0.4.10 nginx:1.27.2-alpine >/dev/null
docker run -d --name sc_a_iperf3_tcp --cap-add NET_ADMIN --network sc_a_net --ip 10.0.4.20 networkstatic/iperf3 -s -p 5201 >/dev/null
docker run -d --name sc_a_iperf3_udp --cap-add NET_ADMIN --network sc_a_net --ip 10.0.4.21 networkstatic/iperf3 -s -p 5202 >/dev/null
ui_info "sc_a_nginx (10.0.4.10:80), sc_a_iperf3_tcp (10.0.4.20:5201), sc_a_iperf3_udp (10.0.4.21:5202)"

ui_step "4/4" "Bridging 'app' namespace (10.0.4.254) & configuring symmetric return routes..."
BR_ID=$(docker network inspect sc_a_net -f '{{.Id}}' | cut -c1-12)
BR_DEV="br-${BR_ID}"

ip link add veth-app-br type veth peer name veth-br-app
ip link set veth-br-app master "$BR_DEV"
ip link set veth-br-app up
ip link set veth-app-br netns app

ip netns exec app ip addr add 10.0.3.2/24 dev veth-app
ip netns exec app ip addr add 10.0.4.254/24 dev veth-app-br
ip netns exec app ip link set veth-app up
ip netns exec app ip link set veth-app-br up
ip netns exec app sysctl -w net.ipv4.ip_forward=1 >/dev/null
ip netns exec app sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
ip netns exec app ip route add 10.0.1.0/24 via 10.0.3.1
ip netns exec app ip route add 10.0.2.0/24 via 10.0.3.1

for ctr in sc_a_nginx sc_a_iperf3_tcp sc_a_iperf3_udp; do
  PID=$(docker inspect -f '{{.State.Pid}}' "$ctr")
  for net in 10.0.1.0/24 10.0.2.0/24 10.0.3.0/24; do
    nsenter -t "$PID" -n ip route replace "$net" via 10.0.4.254
  done
done
# Disable TSO/GSO/GRO on Scenario A veth links so tc tbf shapes standard 1500B MTU TCP frames accurately
for pair in "ue:veth-ue" "access:veth-acc-ue" "access:veth-acc-core" "core:veth-core-acc" "core:veth-core-app" "app:veth-app" "app:veth-app-br"; do
  ns="${pair%%:*}"
  dev="${pair##*:}"
  ip netns exec "$ns" ethtool -K "$dev" tso off gso off gro off 2>/dev/null || true
done
ethtool -K veth-br-app tso off gso off gro off 2>/dev/null || true

sleep 1
ui_ok "Scenario A deployed cleanly with symmetric return routing (via 10.0.4.254)."
