#!/bin/bash
S="$(cd "$(dirname "$0")" && pwd)"
export DOM="${DOM:-win11-stealth}"
D=$DOM
TASK_GAME="${TASK_GAME:-RR}"
TASK_SHOT="${TASK_SHOT:-RR2}"
OUT="${OUT_DIR:-$S}"
V="virsh -c qemu:///system"
echo "=== $(date -Is) kernel=$(uname -r) ==="
sleep 25
$V domstate $D 2>/dev/null | grep -q running || $V start $D
for i in $(seq 120); do sleep 2; $V qemu-agent-command $D --cmd '{"execute":"guest-ping"}' >/dev/null 2>&1 && break; done
for i in $(seq 120); do
  $V qemu-agent-command $D --cmd "$(jq -n --arg c 'tasklist /fi "imagename eq explorer.exe"' '{execute:"guest-exec",arguments:{path:"cmd.exe",arg:["/c",$c],"capture-output":true}}')" >/dev/null 2>&1
  sleep 1
  if "$S/ps.sh" 'Get-Process explorer -ErrorAction SilentlyContinue | Measure-Object | Select-Object -ExpandProperty Count' 2>/dev/null | grep -qx 2; then break; fi
done
echo "--- bit before ---"; "$S/check-bit.sh" "$D" | tail -2
"$S/setbit.sh" "$D" false && echo "--- bit hidden OK ---" || echo "--- setbit FAILED ---"
"$S/check-bit.sh" "$D" | tail -3
sleep 3
"$S/c.sh" "schtasks /run /tn $TASK_GAME" >/dev/null
sleep 90
echo "--- processes ---"; "$S/ps.sh" 'Get-Process "ROB RUN","start_protected_game" -ErrorAction SilentlyContinue | Select-Object Name,Id,CPU | Format-Table -AutoSize | Out-String'
echo "--- steam log ---"; "$S/ps.sh" 'Get-Content "C:\Program Files (x86)\Steam\logs\console_log.txt" -Tail 10 | Out-String'
"$S/c.sh" "schtasks /run /tn $TASK_SHOT" >/dev/null; sleep 8
"$S/gread.sh" 'C:\Windows\Temp\shot.png' "$OUT/shot.png" 2>/dev/null
"$S/gread.sh" 'C:\Windows\Temp\wins.txt' "$OUT/wins.txt" 2>/dev/null
echo "--- windows ---"; cat "$OUT/wins.txt"
echo "=== done $(date -Is) ==="
systemctl disable stealth-autotest.service >/dev/null 2>&1
