#!/bin/bash
# Withdraw the CPUID "hypervisor present" bit from a running guest.
# Run AFTER Windows reached the desktop: Windows only samples the bit at boot,
# so it keeps using the Hyper-V helpers it negotiated, while everything started
# from now on sees bare metal.
set -uo pipefail
DOM="${1:-win11-stealth}"
S="$(dirname "$0")"
if "$S/setbit.sh" "$DOM" false; then
    echo "hypervisor bit hidden on $DOM"
    exec "$S/check-bit.sh" "$DOM"
fi
echo "failed; current state:" >&2
exec "$S/check-bit.sh" "$DOM"
