#!/bin/bash
# Show what CPUID.1:ECX[31] currently returns for the guest.
set -euo pipefail
V=(virsh -c "${LIBVIRT_URI:-qemu:///system}")
DOM="${1:-win11-stealth}"
for p in $("${V[@]}" qemu-monitor-command "$DOM" --cmd '{"execute":"query-cpus-fast"}' | jq -r '.return[]."qom-path"'); do
    printf '%s -> ' "$p"
    "${V[@]}" qemu-monitor-command "$DOM" --cmd \
      "{\"execute\":\"qom-get\",\"arguments\":{\"path\":\"$p\",\"property\":\"hypervisor\"}}" | jq -r '.return'
done
