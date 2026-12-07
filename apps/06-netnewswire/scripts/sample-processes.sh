#!/usr/bin/env bash
# Sample host-visible simulator/app processes once per second.
# Usage: sample-processes.sh OUTPUT.csv
set -euo pipefail
out=${1:?}
printf 'epoch_ms,pid,comm,rss_kb,cpu_percent\n' > "$out"
while :; do
	now=$(date +%s%3N)
	# The x86Sim guest and its application run as host processes; match the
	# product and the simulator's system processes without assuming a PID.
	ps -eo pid=,comm=,rss=,pcpu= | awk -v now="$now" '
		$2 ~ /(x86sim|[Dd]arling|NetNewsWire|backboardd|SpringBoard|launchd_sim)/ {
			gsub(/,/, "", $2);
			printf "%s,%s,%s,%s,%s\n", now, $1, $2, $3, $4
		}' >> "$out"
	sleep 1
done
