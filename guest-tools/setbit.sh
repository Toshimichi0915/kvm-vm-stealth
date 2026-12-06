#!/bin/bash
# usage: setbit.sh <domain> true|false
set -uo pipefail
V=(virsh -c "${LIBVIRT_URI:-qemu:///system}")
DOM="${1:?domain}"; VAL="${2:?true|false}"
paths=$("${V[@]}" qemu-monitor-command "$DOM" --cmd '{"execute":"query-cpus-fast"}' \
        | jq -r '.return[]."qom-path"')
[ -n "$paths" ] || { echo "no vCPUs found for $DOM" >&2; exit 1; }

"${V[@]}" suspend "$DOM" >/dev/null
rc=0
for p in $paths; do
    out=$("${V[@]}" qemu-monitor-command "$DOM" --cmd \
      "{\"execute\":\"qom-set\",\"arguments\":{\"path\":\"$p\",\"property\":\"hypervisor\",\"value\":$VAL}}")
    if ! jq -e '.return' >/dev/null 2>&1 <<<"$out"; then
        echo "$p: $(jq -r '.error.desc // "unknown error"' <<<"$out")" >&2
        rc=1
        break
    fi
done
"${V[@]}" resume "$DOM" >/dev/null
if [ $rc -ne 0 ] && grep -qi 'anonymous device' <<<"$out"; then
    cat >&2 <<'HINT'
hint: この QEMU は未パッチです。qemu-runtime-hypervisor-bit.patch を当てた
      QEMU (および linux-allow-runtime-hypervisor-bit.patch を当てた kernel)
      でないと実行時変更はできません。README の 3 章を参照。
HINT
fi
exit $rc
