#!/bin/bash
V="virsh -c qemu:///system"; DOM=${DOM:-win11-stealth}
payload=$(jq -n --arg c "$1" '{execute:"guest-exec",arguments:{path:"powershell.exe",arg:["-NoProfile","-NonInteractive","-Command",$c],"capture-output":true}}')
p=$($V qemu-agent-command $DOM --cmd "$payload" | jq -r .return.pid)
for i in $(seq 60); do sleep 1
  r=$($V qemu-agent-command $DOM --cmd "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$p}}")
  if [ "$(echo "$r"|jq -r .return.exited)" = "true" ]; then
    echo "exit=$(echo "$r"|jq -r .return.exitcode)"
    echo "$r" | jq -r '(.return."out-data"//"")|@base64d'
    echo "$r" | jq -r '(.return."err-data"//"")|@base64d' | sed 's/^/ERR: /'
    exit 0
  fi
done; echo TIMEOUT
