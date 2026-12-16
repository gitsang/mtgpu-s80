#!/usr/bin/env bash
# 构建 llama.cpp（ggml-musa）推理镜像（默认 musa-llamacpp:s80）。
#
# 只把已经编好的 llama.cpp 二进制装进镜像，不重新编译；llama.cpp 本身的构建见
# README「llama.cpp 镜像」一节（gitsang/llama.cpp 的 musa 分支 + 混合工具链）。
#
# 环境变量:
#   BUILD_DIR  已有构建目录，里面含 bin/（llama-server + libggml*.so / libllama*.so）
#              默认 /mnt/llama-cpp/build-final
#   OMP_LIB    含 libomp.so 的目录（来自基础镜像 conda py310 的 libomp 14）
#              默认 /mnt/llama-cpp/omp-lib
#   IMAGE      镜像 tag，默认 musa-llamacpp:s80
#   CTX        build context 目录（会被重建/覆盖），默认 /mnt/musa-stack/llamacpp-ctx
#
# 用法:
#   scripts/build-llamacpp.sh
#   BUILD_DIR=/mnt/llama-cpp/build-musa IMAGE=musa-llamacpp:test scripts/build-llamacpp.sh
set -euo pipefail

BUILD_DIR=${BUILD_DIR:-/mnt/llama-cpp/build-final}
OMP_LIB=${OMP_LIB:-/mnt/llama-cpp/omp-lib}
IMAGE=${IMAGE:-musa-llamacpp:s80}
CTX=${CTX:-/mnt/musa-stack/llamacpp-ctx}

ROOT=$(cd "$(dirname "$0")/.." && pwd)

[ -x "$BUILD_DIR/bin/llama-server" ] || {
  echo "找不到可执行文件 $BUILD_DIR/bin/llama-server（BUILD_DIR 设对了吗？）" >&2
  exit 1
}
[ -f "$OMP_LIB/libomp.so" ] || {
  echo "找不到 $OMP_LIB/libomp.so（从基础镜像里拷：docker run --rm -v $OMP_LIB:/m musa-s80:tm2.0.0-sdk4.0.1 cp /opt/conda/envs/py310/lib/libomp.so /m/）" >&2
  exit 1
}

# 1) 组装 build context：bin/（排除 core 之类 coredump）+ omp-lib/ + Containerfile.llamacpp
mkdir -p "$CTX"
sync_bin() { # 把 $BUILD_DIR/bin 同步到 $CTX/bin，排除 core
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --delete --exclude 'core' --exclude 'core.[0-9]*' "$BUILD_DIR/bin/" "$CTX/bin/"
  else
    rm -rf "$CTX/bin"
    cp -a "$BUILD_DIR/bin" "$CTX/bin"
    find "$CTX/bin" -maxdepth 1 -type f \( -name core -o -name 'core.[0-9]*' \) -delete
  fi
}
sync_bin
[ -f "$CTX/bin/core" ] && { echo "排除 core 失败: $CTX/bin/core 仍在" >&2; exit 1; }

mkdir -p "$CTX/omp-lib"
cp -a "$OMP_LIB/libomp.so" "$CTX/omp-lib/libomp.so"
cp -a "$ROOT/Containerfile.llamacpp" "$CTX/Containerfile.llamacpp"

echo "build context 已就绪: $CTX（$(du -sh "$CTX" | cut -f1)）"

# 2) 构建镜像
docker build -f "$CTX/Containerfile.llamacpp" -t "$IMAGE" "$CTX"
echo "镜像构建完成: $IMAGE"
