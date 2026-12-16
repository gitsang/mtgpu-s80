#!/usr/bin/env bash
# 从官方厂商包（MTT S80 的 musa_3.0.0-pc.amd64.deb）里提取 mtgpu 3.0.0 的 DKMS 源码树
# （开源部分 + 闭源预编译对象 objs/x86_64/mtgpu_core.o_binary），然后可选地打上
# patches/0001-debian-12-kernel-6.1-compat.patch。
#
# 厂商 .deb 内的 /usr/src/mtgpu-3.0.0 结构：
#   开源：src/, inc/, Makefile, dkms.conf, dkms.*, conftest, mtgpu_hook
#   闭源：objs/x86_64/mtgpu_core.o_binary（预编译可重定位对象）+ 固件
# 本仓库只带补丁，不分发任何厂商源码/二进制。
#
# 用法:
#   scripts/extract-driver-tree.sh <musa_3.0.0-pc.amd64.deb> [--into DIR] [--apply-patches]
#
# 默认 DIR=/usr/src/mtgpu-3.0.0（DKMS 构建的位置，需要 root）；用 --into 可指定临时目录。
set -euo pipefail

DEB=${1:?用法: $0 <musa_<ver>-pc.amd64.deb> [--into DIR] [--apply-patches]}
shift
INTO=/usr/src/mtgpu-3.0.0
APPLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --into) INTO=${2:?--into 需要一个目录}; shift 2 ;;
    --apply-patches) APPLY=1; shift ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done
HERE=$(cd "$(dirname "$0")/.." && pwd)

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
dpkg-deb -x "$DEB" "$TMP"
SRC=$(find "$TMP" -maxdepth 6 -type d -path '*usr/src/mtgpu-*' | head -1)
[ -n "$SRC" ] || { echo "$DEB 里找不到 usr/src/mtgpu-*" >&2; exit 1; }
[ -f "$SRC/objs/x86_64/mtgpu_core.o_binary" ] || { echo "$SRC 里找不到 mtgpu_core.o_binary（包布局和预期不符？）" >&2; exit 1; }

mkdir -p "$INTO"
cp -a "$SRC/." "$INTO/"
rm -f "$INTO/src/common/os-interface.c.orig"
echo "厂商源码树已展开到 -> $INTO"
echo "  闭源对象 sha256: $(sha256sum "$INTO/objs/x86_64/mtgpu_core.o_binary" | cut -d' ' -f1)"

if [ "$APPLY" = 1 ]; then
  (cd "$INTO" && patch -p1 < "$HERE/patches/0001-debian-12-kernel-6.1-compat.patch")
  echo "已打补丁 patches/0001-debian-12-kernel-6.1-compat.patch"
fi

cat <<MSG

后续步骤（在目标机器上用 root 执行）：
  sudo cp -a $INTO /usr/src/mtgpu-3.0.0   # 如果 --into 指向别处
  sudo dkms remove -m mtgpu -v 3.0.0 -k \$(uname -r) || true
  sudo dkms build  -m mtgpu -v 3.0.0 -k \$(uname -r)
  sudo dkms install -m mtgpu -v 3.0.0 -k \$(uname -r)
  sudo update-initramfs -u -k \$(uname -r)
  sudo reboot
MSG
