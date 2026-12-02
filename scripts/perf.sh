#!/usr/bin/env bash
# Consolidated performance snapshot, polled by the Performance tab and by
# the Overview tab's hardware mini-chart (see Dashboard.qml).
# Samples /proc/stat and /proc/net/dev 0.5s apart, emits one JSON line

s1=$(grep '^cpu' /proc/stat)
n1=$(awk '/:/{gsub(":","",$1); if($1!="lo"){rx+=$2; tx+=$10}} END{print rx+0, tx+0}' /proc/net/dev)
sleep 0.5
s2=$(grep '^cpu' /proc/stat)
n2=$(awk '/:/{gsub(":","",$1); if($1!="lo"){rx+=$2; tx+=$10}} END{print rx+0, tx+0}' /proc/net/dev)

# Busy% per /proc/stat line from the two samples; line 1 is the total, rest are cores
cpu_json=$(awk -v s1="$s1" -v s2="$s2" 'BEGIN {
    n = split(s1, a, "\n"); split(s2, b, "\n")
    out = ""
    for (i = 1; i <= n; i++) {
        split(a[i], x, " "); split(b[i], y, " ")
        idle1 = x[5] + x[6]; idle2 = y[5] + y[6]
        tot1 = 0; tot2 = 0
        for (j = 2; j <= 11; j++) { tot1 += x[j]; tot2 += y[j] }
        dt = tot2 - tot1
        pct = dt > 0 ? (100 * (dt - (idle2 - idle1)) / dt) : 0
        if (i == 1) total = pct
        else out = out (out == "" ? "" : ",") sprintf("%.0f", pct)
    }
    printf "%.0f [%s]", total, out
}')
cpu=${cpu_json%% *}
cores=${cpu_json#* }

# Match frequencies by CPU ID to the same /proc/stat order used for the bars.
freq_json=$(awk -F: -v stats="$s1" '
    /^processor[[:space:]]*:/ { id = $2 + 0 }
    /^cpu MHz[[:space:]]*:/ {
        mhz = $2 + 0
        if (mhz > 0) { freqs[id] = mhz / 1000; sum += mhz; count++ }
    }
    END {
        n = split(stats, lines, "\n")
        out = ""
        for (i = 1; i <= n; i++) {
            split(lines[i], fields, " ")
            if (fields[1] !~ /^cpu[0-9]+$/) continue
            id = substr(fields[1], 4) + 0
            value = id in freqs ? sprintf("%.1f", freqs[id]) : "null"
            out = out (out == "" ? "" : ",") value
        }
        printf "%.1f [%s]", count ? sum / count / 1000 : 0, out
    }
' /proc/cpuinfo)
freq=${freq_json%% *}
core_freqs=${freq_json#* }
# Prefer AMD Tctl or Intel package temperature; older Intel CPUs may only expose cores.
ctemp=$(sensors 2>/dev/null | awk -F: '
    /^(Tctl|Package id [0-9]+|Core [0-9]+):/ {
        split($2, fields, " ")
        temp = fields[1]
        gsub(/[+°C]/, "", temp)
        if (temp !~ /^-?[0-9]+(\.[0-9]+)?$/) next
        if ($1 !~ /^Core /) { selected = temp; exit }
        if (hottest == "" || temp + 0 > hottest) hottest = temp + 0
    }
    END { print selected != "" ? selected : hottest }
')
gpu=$(nvidia-smi --id=0 --query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,name --format=csv,noheader,nounits 2>/dev/null)
IFS=, read -r gutil gtemp vramU vramT gname <<< "$gpu"
gutil=${gutil// /}
gtemp=${gtemp// /}
vramU=${vramU// /}
vramT=${vramT// /}
number='^(0|[1-9][0-9]*)$'
# Newer NVIDIA drivers report temperature with decimals, such as 52.53
decimal='^(0|[1-9][0-9]*)(\.[0-9]+)?$'
[[ $gutil =~ $number ]] || gutil=0
[[ $gtemp =~ $decimal ]] || gtemp=0
if ! [[ $vramU =~ $number && $vramT =~ $number && $vramT != 0 ]]; then
    vramU=-1
    vramT=0
fi
gname=${gname# }
gname=${gname#NVIDIA GeForce }
gnameJson=$(printf '%s' "$gname" | python3 -c 'import json, sys; print(json.dumps(sys.stdin.read()))')
read -r ramU ramT < <(free -m | awk 'NR==2{printf "%.1f %.1f", $3/1024, $2/1024}')
read -r dU dT < <(df -BG / | awk 'NR==2{gsub("G",""); print $3, $2}')
procs=$(ps -e --no-headers | wc -l)
read -r rx1 tx1 <<< "$n1"
read -r rx2 tx2 <<< "$n2"
up=$(awk -v a="$tx1" -v b="$tx2" 'BEGIN{printf "%.1f", (b-a)/0.5/1000000}')
down=$(awk -v a="$rx1" -v b="$rx2" 'BEGIN{printf "%.1f", (b-a)/0.5/1000000}')

printf '{"cpu":%s,"cores":%s,"freq":%s,"coreFreqs":%s,"ctemp":%s,"gpu":%s,"gtemp":%s,"gname":%s,"vramU":%s,"vramT":%s,"ramU":%s,"ramT":%s,"up":%s,"down":%s,"diskU":%s,"diskT":%s,"procs":%s}\n' \
    "${cpu:-0}" "${cores:-[]}" "${freq:-0}" "${core_freqs:-[]}" "${ctemp:-0}" "${gutil:-0}" "${gtemp:-0}" "$gnameJson" \
    "${vramU:--1}" "${vramT:-0}" \
    "${ramU:-0}" "${ramT:-0}" "${up:-0}" "${down:-0}" "${dU:-0}" "${dT:-0}" "${procs:-0}"
