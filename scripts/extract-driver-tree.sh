#!/usr/bin/env bash
# Stage the mtgpu 3.0.0 DKMS source tree (open-source parts + the closed
# objs/x86_64/mtgpu_core.o_binary object) from the official vendor package,
# then optionally apply patches/0001-debian-12-kernel-6.1-compat.patch.
#
# The vendor .deb (musa_3.0.0-pc.amd64.deb for MTT S80) ships /usr/src/mtgpu-3.0.0:
#   open source : src/, inc/, Makefile, dkms.conf, dkms.*, conftest, mtgpu_hook
#   closed      : objs/x86_64/mtgpu_core.o_binary (prebuilt object) + firmware
# This repo only carries the patch; nothing from the vendor tree is
# redistributed here.
#
# Usage:
#   scripts/extract-driver-tree.sh <musa_3.0.0-pc.amd64.deb> [--into DIR] [--apply-patches]
#
# Defaults: DIR=/usr/src/mtgpu-3.0.0 (what DKMS builds). Requires root for the
# default target; use --into for a scratch dir.
set -euo pipefail

DEB=${1:?usage: $0 <musa_<ver>-pc.amd64.deb> [--into DIR] [--apply-patches]}
shift
INTO=/usr/src/mtgpu-3.0.0
APPLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --into) INTO=${2:?--into needs a directory}; shift 2 ;;
    --apply-patches) APPLY=1; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
HERE=$(cd "$(dirname "$0")/.." && pwd)

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
dpkg-deb -x "$DEB" "$TMP"
SRC=$(find "$TMP" -maxdepth 6 -type d -path '*usr/src/mtgpu-*' | head -1)
[ -n "$SRC" ] || { echo "no usr/src/mtgpu-* in $DEB" >&2; exit 1; }
[ -f "$SRC/objs/x86_64/mtgpu_core.o_binary" ] || { echo "no mtgpu_core.o_binary in $SRC (unexpected package layout?)" >&2; exit 1; }

mkdir -p "$INTO"
cp -a "$SRC/." "$INTO/"
rm -f "$INTO/src/common/os-interface.c.orig"
echo "staged vendor tree -> $INTO"
echo "  blob sha256: $(sha256sum "$INTO/objs/x86_64/mtgpu_core.o_binary" | cut -d' ' -f1)"

if [ "$APPLY" = 1 ]; then
  (cd "$INTO" && patch -p1 < "$HERE/patches/0001-debian-12-kernel-6.1-compat.patch")
  echo "patched with patches/0001-debian-12-kernel-6.1-compat.patch"
fi

cat <<MSG

Next steps (on the target machine, as root):
  sudo cp -a $INTO /usr/src/mtgpu-3.0.0   # if --into was elsewhere
  sudo dkms remove -m mtgpu -v 3.0.0 -k \$(uname -r) || true
  sudo dkms build  -m mtgpu -v 3.0.0 -k \$(uname -r)
  sudo dkms install -m mtgpu -v 3.0.0 -k \$(uname -r)
  sudo update-initramfs -u -k \$(uname -r)
  sudo reboot
MSG
