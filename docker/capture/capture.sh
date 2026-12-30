#!/bin/sh
# capture.sh OUTFILE : capture on eth0 of the shared namespace until SIGINT/SIGTERM.
dumpcap -q -i eth0 -f "tcp port 3000" -w "$1" &
PID=$!
trap 'kill -INT $PID' INT TERM
wait $PID; wait $PID 2>/dev/null
chmod 0644 "$1"
