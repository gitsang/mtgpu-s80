#!/usr/bin/env bash
# MTT S80 容器启动封装：挂载宿主驱动库（soname 1.5），其余库已固化在镜像内。
# 用法:
#   scripts/run-musa.sh                          # 跑数值验收（镜像 CMD）
#   scripts/run-musa.sh python /path/script.py   # 指定命令
#   MUSA_RUN_OPTS="-d --name svc -v /mnt/models:/models" scripts/run-musa.sh python serve.py
set -euo pipefail
IMAGE=${MUSA_IMAGE:-musa-s80:tm2.0.0-sdk4.0.1}
# shellcheck disable=SC2086
exec docker run --rm ${MUSA_RUN_OPTS:-} \
  -v /usr/local/musa/lib:/host-musa-lib:ro \
  "$IMAGE" "$@"
