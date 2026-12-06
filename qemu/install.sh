#!/usr/bin/env bash
# Install the packages produced by build.sh (after the build unit has finished).
set -euo pipefail
cd "$(dirname "$0")"
PKGBUILD_DIR="${QEMU_BUILD_DIR:-$HOME/build/qemu-stealth}"
sudo pacman -U --noconfirm \
  "$PKGBUILD_DIR"/qemu-common-*.pkg.tar.zst \
  "$PKGBUILD_DIR"/qemu-system-x86-*.pkg.tar.zst \
  "$PKGBUILD_DIR"/qemu-system-x86-firmware-*.pkg.tar.zst
echo "installed. Restart the VM to use the new binary (a running VM keeps the old one mapped)."
