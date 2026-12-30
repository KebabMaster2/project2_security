#!/bin/sh
# capture.sh OUTFILE : capture on eth0 of the shared namespace until SIGINT/SIGTERM.
# dumpcap drops root's file permissions, so it writes to /tmp and the file is copied afterwards.
dumpcap -q -i eth0 -f "tcp port 3000" -w /tmp/cap.pcapng &
PID=$!
trap 'kill -INT $PID' INT TERM
wait $PID; wait $PID 2>/dev/null
cp /tmp/cap.pcapng "$1" && chmod 0644 "$1"
