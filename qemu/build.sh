#!/usr/bin/env bash
# Build the patched QEMU (Arch PKGBUILD/ABS) and install it.
# Usage: ./build.sh [--build-only]
# Requires: base-devel, and the QEMU source tarball (downloaded automatically by makepkg).
set -euo pipefail
cd "$(dirname "$0")"
PKGBUILD_DIR="${QEMU_BUILD_DIR:-$HOME/build/qemu-stealth}"
mkdir -p "$PKGBUILD_DIR"
cp PKGBUILD "$PKGBUILD_DIR/"
cp patches/*.patch "$PKGBUILD_DIR/"
cd "$PKGBUILD_DIR"
# Long build (~12 min): run under a systemd user unit so an aborted shell does not kill it
if command -v systemd-run >/dev/null 2>&1; then
  systemd-run --user --unit=qemubuild --collect --working-directory="$PKGBUILD_DIR" \
    /bin/bash -c "makepkg -f --nodeps --skipinteg" && echo "build started in unit qemubuild.service (journal: systemctl --user status qemubuild / build.log)"
else
  makepkg -f --nodeps --skipinteg
fi
