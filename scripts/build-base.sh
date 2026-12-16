#!/usr/bin/env bash
# 构建基础镜像 musa-s80:tm2.0.0-sdk4.0.1（build context: /mnt/musa-stack）。
# 先跑本仓库的 scripts/prepare-stack.sh（准备 wheels、SDK 4.0.1 库、Containerfile、
# verify_musa.py），再 docker build，最后在容器里跑数值验收。
#
# 用法:
#   scripts/build-base.sh
#   IMAGE=musa-s80:test scripts/build-base.sh
set -euo pipefail
BASE=${BASE:-/mnt/musa-stack}
IMAGE=${IMAGE:-musa-s80:tm2.0.0-sdk4.0.1}
DIR=$(cd "$(dirname "$0")" && pwd)
"$DIR/prepare-stack.sh"
docker build -f "$BASE/Containerfile" -t "$IMAGE" "$BASE"
docker run --rm -v /usr/local/musa/lib:/host-musa-lib:ro "$IMAGE" \
  /opt/conda/envs/py310/bin/python /opt/verify_musa.py
