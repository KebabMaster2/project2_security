#!/bin/bash
# Keeps 10.20.6.0/24 -> uesimtun0 in place, including after PDU session re-establishment.
( while true; do
    if ip link show uesimtun0 >/dev/null 2>&1; then
      ip route show 10.20.6.0/24 | grep -q uesimtun0 || ip route replace 10.20.6.0/24 dev uesimtun0
    fi
    sleep 2
  done ) &
exec "$(command -v nr-ue || echo ./nr-ue)" -c /etc/ueransim/ue.yaml
