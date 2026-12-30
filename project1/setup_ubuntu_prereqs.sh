#!/usr/bin/env bash
set -euo pipefail

echo "[*] Configuring noninteractive debconf for tshark..."
echo "wireshark-common wireshark-common/install-setuid boolean true" | sudo debconf-set-selections

echo "[*] Installing required packages and kernel extras on Ubuntu 26.04 LTS..."
sudo DEBIAN_FRONTEND=noninteractive apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  iproute2 iputils-ping curl tcpdump tshark iperf3 iptables util-linux \
  python3 python3-pip python3-pandas python3-numpy python3-matplotlib python3-scipy \
  ca-certificates gnupg

sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "linux-modules-extra-$(uname -r)" || true

echo "[*] Loading required kernel modules (tun, sctp, sch_netem, sch_tbf, ifb)..."
for mod in tun sctp sch_netem sch_tbf ifb; do
  sudo modprobe "$mod" || echo "[WARN] Could not modprobe $mod (may be built-in)"
done

echo "[*] Checking Docker..."
if ! command -v docker >/dev/null 2>&1; then
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io docker-compose-v2
  sudo systemctl enable --now docker
fi

echo "[OK] Ubuntu 26.04 LTS prerequisites and kernel modules are ready."
