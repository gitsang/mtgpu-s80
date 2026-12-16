# MTT S80 可用推理栈基础镜像（驱动 3.0.0 / SDK 4.0.1 userspace）
# 仓库: https://github.com/gitsang/mtgpu-s80
#
# 底座: rc3.1.0（torch 2.2 nightly + torch_musa 1.3, soname 1.0）
# 替换为 GitHub torch_musa v2.0.0 wheel（soname 1.5，匹配驱动 3.0.0 内嵌 SDK 4.0.1）
# + SDK 4.0.1 配套 mudnn 2.8.1 / toolkits 4.0.1（libmublas/libmupti）。
#
# 构建（context = /mnt/musa-stack，需先由 scripts/prepare-stack.sh 准备好 wheels/ 与
#       stack/lib/；该脚本同时把本文件与 scripts/verify_musa.py 拷进 context，
#       或在仓库根目录直接跑 scripts/build-base.sh = prepare-stack.sh + docker build + 验收）:
#   scripts/prepare-stack.sh
#   docker build -t musa-s80:tm2.0.0-sdk4.0.1 -f /mnt/musa-stack/Containerfile /mnt/musa-stack
#
# 运行（宿主驱动库通过只读挂载提供 libmusa.so.1.5 / libmusart.so.1.5）:
#   scripts/run-musa.sh
#   docker run --rm \
#     -v /usr/local/musa/lib:/host-musa-lib:ro \
#     musa-s80:tm2.0.0-sdk4.0.1 /opt/conda/envs/py310/bin/python /opt/verify_musa.py
FROM registry.mthreads.com/mcconline/musa-pytorch-release-public:rc3.1.0-v1.3.0-S80-py310

# 1) 替换 torch / torch_musa 为 v2.0.0 release wheel（py310, soname 1.5）
COPY wheels/torch-2.2.0-cp310-cp310-linux_x86_64.whl \
     wheels/torch_musa-2.0.0-cp310-cp310-linux_x86_64.whl /tmp/wheels/
RUN /opt/conda/envs/py310/bin/pip install --no-deps --force-reinstall \
      /tmp/wheels/torch-2.2.0-cp310-cp310-linux_x86_64.whl \
      /tmp/wheels/torch_musa-2.0.0-cp310-cp310-linux_x86_64.whl \
 && rm -rf /tmp/wheels

# 2) SDK 4.0.1 配套库：mudnn 2.8.1 全套 + libmublas + libmupti（soname 1.5）
COPY stack/lib/ /opt/stack/lib/

# 3) 驱动注入库快照：mthreads runtime 注入的 UMD 库（/usr/lib/x86_64-linux-gnu/musa）
#    与镜像基础驱动库 soname 1.0（部分 UMD 组件仍链接 1.0）。
#    注意：libmusa.so.1.5 / libmusart.so.1.5 不放这里——由宿主只读挂载提供，
#    保证驱动升级后容器不用重建。
RUN mkdir -p /opt/driver-libs \
 && cp -a /usr/lib/x86_64-linux-gnu/musa/* /opt/driver-libs/ \
 && cp -a /usr/local/musa-3.1.0/lib/libmusa.so.1.0* \
          /usr/local/musa-3.1.0/lib/libmusart.so.1.0* /opt/driver-libs/

# 4) 搜索顺序：宿主 1.5 驱动库 > SDK 4.0.1 配套库 > 镜像旧 musa 3.1.0（clang/mcc 等）> UMD 快照
ENV LD_LIBRARY_PATH=/host-musa-lib:/opt/stack/lib:/usr/local/musa/lib:/opt/driver-libs
ENV PATH=/opt/conda/envs/py310/bin:/usr/local/musa/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

COPY verify_musa.py /opt/verify_musa.py

# 5) 基础镜像 entrypoint /home/check_status.sh 末尾是 exec /bin/bash（交互式），
#    会吞掉 CMD；覆盖为直接执行传入命令。
ENTRYPOINT []

# 已知限制（mudnn 2.8.1 @ S80）：
# - conv2d 无原生 HALF kernel（NOT_SUPPORTED），fp16 conv 需转 fp32 计算再转回
# - bf16 datacast kernel 缺失（err 98），勿用 bf16
# - fp16 GEMM 数值正确但走慢速路径（2048^3 约 357 GFLOPS；fp32 约 5100 GFLOPS）
CMD ["/opt/conda/envs/py310/bin/python", "/opt/verify_musa.py"]
