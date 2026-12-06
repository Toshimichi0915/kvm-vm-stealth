#!/bin/bash
# usage: gwrite.sh <winpath> <hostfile>
V="virsh -c qemu:///system"; D=${DOM:-win11-stealth}
h=$($V qemu-agent-command $D --cmd "$(jq -n --arg p "$1" '{execute:"guest-file-open",arguments:{path:$p,mode:"w"}}')" | jq -r .return)
split -b 60000 "$2" /tmp/gw.chunk.
for c in /tmp/gw.chunk.*; do
  b=$(base64 -w0 "$c")
  $V qemu-agent-command $D --cmd "$(jq -n --argjson h "$h" --arg b "$b" '{execute:"guest-file-write",arguments:{handle:$h,"buf-b64":$b}}')" >/dev/null
done
$V qemu-agent-command $D --cmd "{\"execute\":\"guest-file-close\",\"arguments\":{\"handle\":$h}}" >/dev/null
rm -f /tmp/gw.chunk.*
