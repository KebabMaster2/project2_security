#!/bin/sh
set -e
# Project 1 UPF does not NAT, so replies to UE addresses must go back via the UPF N6 address.
ip route replace 10.45.0.0/16 via "${UPF_N6_IP:-10.20.6.14}"
exec /docker-entrypoint.sh "$@"
