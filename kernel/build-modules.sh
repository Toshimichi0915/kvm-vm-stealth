#!/usr/bin/env bash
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
case "$(sed -n 's/^vendor_id[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -1)" in
  AuthenticAMD|HygonGenuine) KVM_HW=kvm-amd; KVM_HW_MOD=kvm_amd ;;
  GenuineIntel) KVM_HW=kvm-intel; KVM_HW_MOD=kvm_intel ;;
  *) echo "unknown CPU vendor" >&2; exit 1 ;;
esac
sudo mkdir -p /lib/modules/$KVER/kernel/arch/x86/kvm
sudo zstd -q -f -19 "$SRC/arch/x86/kvm/kvm.ko" -o /lib/modules/$KVER/kernel/arch/x86/kvm/kvm.ko.zst
sudo zstd -q -f -19 "$SRC/arch/x86/kvm/$KVM_HW.ko" -o /lib/modules/$KVER/kernel/arch/x86/kvm/$KVM_HW.ko.zst
sudo depmod -a
echo "Installed. To load: stop all VMs (virsh destroy ...), then: sudo modprobe -r $KVM_HW_MOD kvm && sudo modprobe $KVM_HW_MOD"
