#!/usr/bin/env bash
# Rebuild only the KVM modules (kvm.ko + kvm-amd.ko) from the patched kernel tree and
# install them. CONFIG_KVM=m in the custom kernel => no reboot needed, only a module reload.
#
# Usage: ./build-modules.sh <kernel-src-dir> [--apply-patches]
#   <kernel-src-dir>: tree that produced the running kernel (same version/config!), e.g.
#                    $HOME/build/linux/src/linux-7.3.7  (from abs-linux PKGBUILD)
#   --apply-patches: apply patches/*.patch first (idempotent: skipped when already applied)
set -euo pipefail
SRC="${1:?kernel source dir required}"; shift || true
cd "$(dirname "$0")"
if [[ "${1:-}" == "--apply-patches" ]]; then
  for p in patches/linux-allow-runtime-hypervisor-bit.patch patches/linux-svm-rdtsc-intercept.patch patches/linux-kvm-cpuid-amd-leaf7.patch; do
    if patch -Np1 -s --dry-run -d "$SRC" -r - < "$p" >/dev/null 2>&1; then
      patch -Np1 -s -d "$SRC" < "$p" && echo "applied $p"
    else
      echo "skip (already applied or not applicable): $p"
    fi
  done
fi
make -C "$SRC" M=arch/x86/kvm -j"$(nproc)"
KVER="$(uname -r)"
echo "Built modules for $(make -s -C "$SRC" kernelrelease) (running: $KVER). They must match."
sudo mkdir -p /lib/modules/$KVER/kernel/arch/x86/kvm
sudo zstd -q -f -19 "$SRC/arch/x86/kvm/kvm.ko"     -o /lib/modules/$KVER/kernel/arch/x86/kvm/kvm.ko.zst
sudo zstd -q -f -19 "$SRC/arch/x86/kvm/kvm-amd.ko" -o /lib/modules/$KVER/kernel/arch/x86/kvm/kvm-amd.ko.zst
sudo depmod -a
echo "Installed. To load: stop all VMs (virsh destroy ...), then: sudo modprobe -r kvm_amd kvm && sudo modprobe kvm_amd"
