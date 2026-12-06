#!/bin/bash
V="virsh -c qemu:///system"; D=win11-stealth
h=$($V qemu-agent-command $D --cmd "$(jq -n --arg p "$1" '{execute:"guest-file-open",arguments:{path:$p,mode:"r"}}')" | jq -r .return)
: > "$2"
while :; do
  r=$($V qemu-agent-command $D --cmd "{\"execute\":\"guest-file-read\",\"arguments\":{\"handle\":$h,\"count\":1048576}}")
  echo "$r" | jq -r '."return"."buf-b64"' | base64 -d >> "$2" 2>/dev/null
  [ "$(echo "$r" | jq -r '.return.eof')" = "true" ] && break
done
$V qemu-agent-command $D --cmd "{\"execute\":\"guest-file-close\",\"arguments\":{\"handle\":$h}}" >/dev/null
