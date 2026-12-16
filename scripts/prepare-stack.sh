#!/usr/bin/env bash
# 在 VM (debian@192.168.5.158) 上准备 musa-s80 基础镜像的构建材料。
#
# 产物（全部在数据盘 /mnt/musa-stack，作为 docker build context）：
#   sdk/tk401/          MUSA Toolkits 4.0.1（头文件/库/cmake；mublas 1.6.0, mupti 0.7.3）
#   sdk/muDNN_2.8.1/    muDNN 2.8.1（lib/lib*.so*）
#   wheels/             GitHub torch_musa v2.0.0 的 torch 2.2.0 / torch_musa 2.0.0 py310 wheel
#   stack/lib/          mudnn 2.8.1 全套 + toolkits 的 libmublas.so / libmupti.so*
#   Containerfile, verify_musa.py   （从本仓库拷入：../Containerfile、../scripts/verify_musa.py）
#
# 需要用户自行准备（developer.mthreads.com 登录后可下，链接 1h 有效）：
#   $BASE/v4.0.1_Intel_CPU_Ubuntu.zip   （MUSA SDK 4.0.1；本脚本校验 sha256）
set -euo pipefail
BASE=${BASE:-/mnt/musa-stack}
HERE=$(cd "$(dirname "$0")" && pwd)        # scripts/
ROOT=$(cd "$HERE/.." && pwd)               # 仓库根目录

SDK_ZIP="$BASE/v4.0.1_Intel_CPU_Ubuntu.zip"
SDK_ZIP_SHA=6c91eab385d5d439b60d82f03b0fa30a94d4fa53763399d8eec95674d4172547
TORCH_WHL=torch-2.2.0-cp310-cp310-linux_x86_64.whl
TORCH_WHL_SHA=8d60e927d25720dfe84a682ee090c7971e259f836fe97bfe898ad6d08c253548
MUSA_WHL=torch_musa-2.0.0-cp310-cp310-linux_x86_64.whl
MUSA_WHL_SHA=8e055076be7d1a6248c25860900ad64df1abca25cea10a0b49520a87cac8b5f8
WHL_URL=https://github.com/MooreThreads/torch_musa/releases/download/v2.0.0

mkdir -p "$BASE"/{sdk,wheels,stack/lib}

# 1) SDK 4.0.1：只解压 muDNN 与 toolkits 两个 tar（2.6 GB 的 zip 里含驱动/文档/MTML，这里不装）
if [ ! -f "$BASE/sdk/tk401/version.json" ] || ! ls "$BASE"/sdk/muDNN_2.8.1/mudnn/lib/libmudnn.so >/dev/null 2>&1; then
  [ -f "$SDK_ZIP" ] || { echo "缺少 $SDK_ZIP（官方 MUSA SDK 4.0.1 包，需登录 developer.mthreads.com 下载）" >&2; exit 1; }
  echo "$SDK_ZIP_SHA  $SDK_ZIP" | sha256sum -c -
  unzip -o -q "$SDK_ZIP" -d "$BASE/sdk" \
    'muDNN_2.8.1/mudnn_2.8.1.tar.gz' 'MUSA_Toolkits_4.0.1/musa_toolkits_4.0.1.tar.gz'
  mkdir -p "$BASE/sdk/muDNN_2.8.1"
  tar xzf "$BASE/sdk/muDNN_2.8.1/mudnn_2.8.1.tar.gz" -C "$BASE/sdk/muDNN_2.8.1"
  mkdir -p "$BASE/sdk/tk401"
  tar xzf "$BASE/sdk/MUSA_Toolkits_4.0.1/musa_toolkits_4.0.1.tar.gz" -C "$BASE/sdk/tk401" --strip-components=1
  rm -f "$BASE/sdk/muDNN_2.8.1/mudnn_2.8.1.tar.gz" "$BASE/sdk/MUSA_Toolkits_4.0.1/musa_toolkits_4.0.1.tar.gz"
fi

# 2) GitHub torch_musa v2.0.0 wheels（py310，链接 soname 1.5）
fetch() { # url dest sha256
  if [ ! -f "$2" ] || ! echo "$3  $2" | sha256sum -c - >/dev/null 2>&1; then
    wget -q -O "$2.part" "$1" && mv "$2.part" "$2"
  fi
  echo "$3  $2" | sha256sum -c -
}
fetch "$WHL_URL/$TORCH_WHL" "$BASE/wheels/$TORCH_WHL" "$TORCH_WHL_SHA"
fetch "$WHL_URL/$MUSA_WHL" "$BASE/wheels/$MUSA_WHL" "$MUSA_WHL_SHA"

# 3) 配套库集合（mudnn 2.8.1 全套 + mublas 1.6.0 + mupti 0.7.3）
cp -a "$BASE"/sdk/muDNN_2.8.1/mudnn/lib/lib*.so* "$BASE/stack/lib/"
cp -a "$BASE"/sdk/tk401/lib/libmublas.so "$BASE"/sdk/tk401/lib/libmupti.so* "$BASE/stack/lib/"

# 4) build context 里的 Containerfile / 验收脚本（单一事实来源 = 本仓库）
cp -a "$ROOT/Containerfile" "$HERE/verify_musa.py" "$BASE/"

echo "构建材料准备完成: $BASE"
