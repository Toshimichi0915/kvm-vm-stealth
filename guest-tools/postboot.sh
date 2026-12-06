#!/bin/bash
# one-shot verification after rebooting into the patched kernel
LOG=/home/toshimichi/vm-stealth-bits/autotest.log
H=/home/toshimichi/vm-stealth-bits
V="virsh -c qemu:///system"; D=win11-stealth
exec >>"$LOG" 2>&1
echo "=== $(date -Is) kernel=$(uname -r) ==="
sleep 25
$V domstate $D 2>/dev/null | grep -q running || $V start $D
for i in $(seq 120); do sleep 2; $V qemu-agent-command $D --cmd '{"execute":"guest-ping"}' >/dev/null 2>&1 && break; done
for i in $(seq 120); do
  $V qemu-agent-command $D --cmd "$(jq -n --arg c 'tasklist /fi "imagename eq explorer.exe"' '{execute:"guest-exec",arguments:{path:"cmd.exe",arg:["/c",$c],"capture-output":true}}')" >/dev/null 2>&1
  sleep 1
  if $H/ps.sh 'Get-Process explorer -ErrorAction SilentlyContinue | Measure-Object | Select-Object -ExpandProperty Count' 2>/dev/null | grep -qx 2; then break; fi
done
echo "--- bit before ---"; $H/check-bit.sh | tail -2
$H/setbit.sh $D false && echo "--- bit hidden OK ---" || echo "--- setbit FAILED ---"
$H/check-bit.sh | tail -3
sleep 3
$H/c.sh 'schtasks /run /tn RR' >/dev/null
sleep 90
echo "--- processes ---"; $H/ps.sh 'Get-Process "ROB RUN","start_protected_game" -ErrorAction SilentlyContinue | Select-Object Name,Id,CPU | Format-Table -AutoSize | Out-String'
echo "--- steam log ---"; $H/ps.sh 'Get-Content "C:\Program Files (x86)\Steam\logs\console_log.txt" -Tail 10 | Out-String'
$H/c.sh 'schtasks /run /tn RR2' >/dev/null; sleep 8
$H/gread.sh 'C:\Windows\Temp\shot.png' $H/shot.png 2>/dev/null
$H/gread.sh 'C:\Windows\Temp\wins.txt' $H/wins.txt 2>/dev/null
echo "--- windows ---"; cat $H/wins.txt
echo "=== done $(date -Is) ==="
systemctl disable stealth-autotest.service >/dev/null 2>&1
