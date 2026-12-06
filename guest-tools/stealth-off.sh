#!/bin/bash
# Make the hypervisor bit visible again (also after an in-guest reboot).
set -uo pipefail
DOM="${1:-win11-stealth}"
S="$(dirname "$0")"
if "$S/setbit.sh" "$DOM" true; then
    echo "hypervisor bit visible on $DOM"
    exec "$S/check-bit.sh" "$DOM"
fi
echo "failed; current state:" >&2
exec "$S/check-bit.sh" "$DOM"
