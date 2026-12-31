#!/bin/bash
# Throwaway: says what the app does when a test waits for it (sample), and shows a crash report's thread.
log=$1; device=$2; seen=0; last=""
start=$(date +%s)
reports() {
    find "$HOME/Library/Logs/DiagnosticReports" -iname '*iphoneblog*.ips' -newermt "@$start" 2>/dev/null | sort | while read -r f; do
        python3 -I - "$f" <<'P'
import json,sys
t=open(sys.argv[1],errors='ignore').read(); h,_,b=t.partition('\n')
try: d=json.loads(b)
except Exception as e: print('mini: REPORT unreadable',e); sys.exit()
print('mini: REPORT',sys.argv[1].split('/')[-1],d.get('captureTime'),json.dumps(d.get('exception')),json.dumps(d.get('termination'))[:600],json.dumps(d.get('asi'))[:600])
im=d.get('usedImages',[])
for i,th in enumerate(d.get('threads',[])):
    if th.get('triggered') or i==0:
        print('mini: REPORT thread',i,th.get('name') or th.get('queue'),'triggered' if th.get('triggered') else '')
        for f in th.get('frames',[])[:45]: print('mini: REPORT  ',im[f['imageIndex']].get('name'),f.get('symbol') or hex(f.get('imageOffset',0)),f.get('sourceFile') or '',f.get('sourceLine') or '')
P
    done
}
trap 'reports; exit 0' TERM INT
while :; do
    sleep 5 & wait $!
    pid=$(pgrep -n -f "Devices/$device/.*iphoneblog.app/iphoneblog") || pid=none
    [ "$pid" = "$last" ] || { echo "mini: WATCH $(date +%T) app process $last -> $pid"; last=$pid; }
    [ "$pid" = none ] && continue
    line=$(grep -a '^mini: ' "$log" 2>/dev/null | tail -1)
    age=$(( $(date +%s) - $(stat -f %m "$log" 2>/dev/null || date +%s) ))
    case "$line" in *"tap on"*|*testCopied*|*copyLink*|*sendAndL*) if [ $age -gt 40 ] && [ $seen -lt 6 ]; then
        seen=$((seen + 1)); echo "mini: WATCH $(date +%T) no line for $age s, load $(sysctl -n vm.loadavg), app $(ps -o %cpu=,state=,time= -p "$pid")"
        sample "$pid" 3 -mayDie 2>/dev/null | awk '/^Call graph/{p=1} p' | head -90 | cut -c1-220 | sed 's/^/mini: SAMPLE /'
        sleep 25 & wait $!
    fi;; esac
done
