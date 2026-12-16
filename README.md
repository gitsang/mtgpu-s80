# mtgpu-s80 — MTT S80 驱动补丁 / 基础镜像 / llama.cpp 推理镜像

本仓库收敛摩尔线程（Moore Threads）MTT S80 在 **Debian 12（内核 6.1）** 上的三件事：

1. **`mtgpu` 3.0.0 内核驱动补丁**（`patches/` + `scripts/extract-driver-tree.sh`）——
   从你自备的官方 `.deb` 里展开厂商 DKMS 源码树，打上 Debian 12 / 6.1 兼容补丁；
2. **基础镜像 `musa-s80:tm2.0.0-sdk4.0.1`**（`Containerfile` + `scripts/prepare-stack.sh`
   + `scripts/build-base.sh` + `scripts/run-musa.sh` + `scripts/verify_musa.py`）——
   驱动 3.0.0 / MUSA userspace 4.0.1 上可用的 PyTorch 栈（torch 2.2.0 + torch_musa 2.0.0
   + mudnn 2.8.1）；
3. **llama.cpp 推理镜像 `musa-llamacpp:s80`**（`Containerfile.llamacpp` +
   `scripts/build-llamacpp.sh`）——把已经编好的 `ggml-musa` 二进制装进基于上面基础镜像
   的运行时镜像。

**本仓库不包含任何 Moore Threads 的厂商源码、闭源二进制或固件**：驱动源码树与闭源
`mtgpu_core.o_binary` 由 `extract-driver-tree.sh` 从你自己下载的官方包展开，SDK / wheel
由 `prepare-stack.sh` 从官方地址（或你自备的官方包）取得并校验 sha256。

## 目录

```
README.md
Containerfile                 基础镜像 musa-s80:tm2.0.0-sdk4.0.1
Containerfile.llamacpp        llama.cpp 镜像 musa-llamacpp:s80
patches/
  0001-debian-12-kernel-6.1-compat.patch
scripts/
  extract-driver-tree.sh      展开厂商 DKMS 源码树 + 打补丁
  prepare-stack.sh            准备基础镜像 build context（/mnt/musa-stack）
  build-base.sh               prepare-stack + docker build + 数值验收
  run-musa.sh                 基础镜像的运行封装（挂宿主驱动库）
  verify_musa.py              容器内数值验收脚本
  build-llamacpp.sh           组装 context + docker build llama.cpp 镜像
```

## 1. 环境前提

| 项 | 要求 |
|---|---|
| GPU | MTT S80（CC 2.1 / `mp_21`），16 GiB，ReBAR 解锁全量显存 |
| 系统 | Debian 12，内核 6.1（实测 `6.1.0-56` / `6.1.192`） |
| BIOS | Resizable BAR **On**、Above 4G Decoding **On**、PCIe 链路固定 **Gen2**（Auto/Gen3 会掉卡）、**Secure Boot Off**（模块未签名） |
| 运行时 | Docker + MT Container Toolkit（`default-runtime=mthreads`） |
| 磁盘 | 构建材料/镜像都在数据盘（示例 `/mnt`）：基础镜像约 20 GB，`/mnt/musa-stack` 约 19 GB |

需要**用户自备**的官方包（下载需登录 developer.mthreads.com，链接 1 小时有效）：

| 文件 | 用途 | sha256 |
|---|---|---|
| `musa_3.0.0-pc.amd64.deb` | S80 驱动 3.0.0，内含 `/usr/src/mtgpu-3.0.0` 与 MUSA userspace 4.0.1 | 以官方页面为准 |
| `v4.0.1_Intel_CPU_Ubuntu.zip`（MUSA SDK 4.0.1，2.6 GB） | `prepare-stack.sh` 只解压其中的 `muDNN_2.8.1` 与 `MUSA_Toolkits_4.0.1` | `6c91eab385d5d439b60d82f03b0fa30a94d4fa53763399d8eec95674d4172547` |
| `MUSA_SDK_4.3.0.CC2.1.zip` | **仅** llama.cpp 编译时取 `MUSA_Toolkits_4.3.0` 里的 `bin/{clang,clang++,mcc}`（4.0.1 的 mcc 3.1.0 缺 `__byte_perm`、拒绝 `-Od3`） | 以官方页面为准 |
| `libomp.so`（libomp 14） | mcc 4.3.0 的 `-fopenmp=libomp` 需要；从基础镜像 conda py310 拷出即可 | — |

`torch` / `torch_musa` wheel 不用手工准备：`prepare-stack.sh` 从 GitHub
`MooreThreads/torch_musa` release **v2.0.0** 下载并校验 sha256
（`torch-2.2.0-cp310-cp310-linux_x86_64.whl` `8d60e927…`、
`torch_musa-2.0.0-cp310-cp310-linux_x86_64.whl` `8e055076…`）。

前置包（宿主机）：`linux-headers-$(uname -r)`、`dkms`、`build-essential`、`libdrm2`
（≥ 2.4.97）、`libgles2`、`docker` 与 mthreads container runtime。

## 2. 驱动安装（mtgpu 3.0.0 → Debian 12 / 内核 6.1）

官方 `.deb` 里的 `/usr/src/mtgpu-3.0.0` 是**一半开源、一半预编译对象**：

| 部分 | 位置 | 许可 |
|---|---|---|
| DRM/KMS、显示、音频、VPU、PVR 服务、OS glue（约 394 个 `.c`/`.h`） | `src/`、`inc/`、`Makefile`、`dkms.conf`、`conftest` | 各文件头：Dual MIT/GPLv2（© Moore Threads；`src/pvr/*` © Imagination Technologies） |
| 命令提交 / 调度 / 内存管理核心（**无源码**） | `objs/x86_64/mtgpu_core.o_binary`（5.8 MB 预编译可重定位对象，`Makefile:119-120` 链进 `mtgpu.ko`） | 闭源，只随厂商 `.deb` 分发 |
| 固件（`mtfw-gen2.bin`、`musa.fw.*` …） | `.deb` 内的 `/lib/firmware/mthreads/` | 闭源 |

S80 的 PC 驱动停在 **3.0.0**（2025-04-29）；Debian 12 不在厂商支持矩阵（Intel/AMD +
Ubuntu）内，所以要打两个补丁（`patches/0001-debian-12-kernel-6.1-compat.patch`）：

1. **`pci_resize_resource` 第 4 个参数**（`src/common/os-interface.c:3237`）：Debian 6.1.192
   回合了 4 参 API `pci_resize_resource(dev, resno, size, exclude_bars)`，厂商树还是 3 参
   调用，编不过。补 `0`＝旧行为。
2. **`os_get_utsname_version()` 追加 `" Ubuntu"`**（`src/common/os-interface.c:4614`）：闭源
   `mtgpu_core.o_binary` 用 `strstr(utsname.version, "Ubuntu")` 做发行版白名单，非 Ubuntu
   内核在 S80 上 probe 直接失败（`Unsupported OS version` / `-524`）。Debian 的内核版本串
   没有这个标记，于是在 `os_get_utsname_version()` 返回值末尾拼 `" Ubuntu"`。白名单本身在
   闭源对象里，能改的只有它读的版本字符串。

安装步骤（在目标机器上执行）：

```bash
# 1) 从自备的官方 .deb 展开源码树到 /usr/src/mtgpu-3.0.0 并打补丁
scripts/extract-driver-tree.sh ~/src/musa/musa_3.0.0-pc.amd64.deb --apply-patches

# 2) 重建 DKMS 模块并重启
sudo dkms remove  -m mtgpu -v 3.0.0 -k $(uname -r) || true
sudo dkms build   -m mtgpu -v 3.0.0 -k $(uname -r)
sudo dkms install -m mtgpu -v 3.0.0 -k $(uname -r)
sudo update-initramfs -u -k $(uname -r)
sudo reboot

# 3) 验证
mthreads-gmi
```

`extract-driver-tree.sh` 支持 `--into DIR` 展开到临时目录（默认目标 `/usr/src/mtgpu-3.0.0`
需要 root），并打印闭源对象的 sha256 便于留档。

> **重装厂商 `.deb` 会覆盖 `/usr/src/mtgpu-3.0.0`**（补丁一起被冲掉）→ 重新跑上面的
> extract + patch + dkms 三步即可；内核升级同样需要重新 build。

## 3. 基础镜像 `musa-s80:tm2.0.0-sdk4.0.1`

### 为什么需要这个镜像

宿主是 MTT S80（16 GiB）+ 驱动 **3.0.0**（内嵌 MUSA userspace **4.0.1**，soname
`libmusa.so.1.5.4`）。官方公开 PyTorch 镜像里的 torch_musa 组合和驱动都错配：`rc3.1.0`
是 torch_musa 1.3 / soname 1.0（GEMM/conv 静默算错），`rc4.2.0` 要求驱动 ≥ 3.1.0
（`mtgpu_query_dev_info failed (-22)` 崩）。解法：**驱动不动**，用官方
`rc3.1.0-v1.3.0-S80-py310` 当底座，容器内换成 GitHub 的 torch 2.2.0 + torch_musa 2.0.0
（soname 1.5），再放 SDK 4.0.1 自带的 mudnn 2.8.1 / mublas 1.6.0 / mupti 0.7.3；
`libmusa.so.1.5` / `libmusart.so.1.5` 由宿主 `/usr/local/musa/lib` 只读挂载提供，
驱动升级后容器免重建。

### 构建

需要先把自备的 `v4.0.1_Intel_CPU_Ubuntu.zip` 放到 `/mnt/musa-stack/`（脚本校验 sha256）。

```bash
# 一条命令：准备 context → docker build → 容器内数值验收
scripts/build-base.sh
# 等价分步：
scripts/prepare-stack.sh
docker build -f /mnt/musa-stack/Containerfile -t musa-s80:tm2.0.0-sdk4.0.1 /mnt/musa-stack
docker run --rm -v /usr/local/musa/lib:/host-musa-lib:ro musa-s80:tm2.0.0-sdk4.0.1 \
  /opt/conda/envs/py310/bin/python /opt/verify_musa.py
```

`scripts/prepare-stack.sh` 在 `/mnt/musa-stack` 下产出（幂等）：

- `sdk/tk401/` MUSA Toolkits 4.0.1（头文件/库/cmake；mublas 1.6.0、mupti 0.7.3）
- `sdk/muDNN_2.8.1/` muDNN 2.8.1
- `wheels/` torch 2.2.0 + torch_musa 2.0.0（py310）wheel
- `stack/lib/` mudnn 2.8.1 全套 + `libmublas.so` + `libmupti.so*`
- `Containerfile`、`verify_musa.py`（从本仓库拷入，单一事实来源＝本仓库）

`scripts/run-musa.sh` 是带 `-v /usr/local/musa/lib:/host-musa-lib:ro` 的运行封装：

```bash
scripts/run-musa.sh                          # 跑数值验收（镜像 CMD）
scripts/run-musa.sh python /path/script.py   # 指定命令
MUSA_RUN_OPTS="-d --name svc -v /mnt/models:/models" scripts/run-musa.sh python serve.py
```

### 验收脚本期望输出

`verify_musa.py` 逐项和 CPU 结果对比，最后一行 `RESULT: ALL PASS`：

- `torch 版本: 2.2.0`、`torch_musa 版本: 2.0.0+e2b573d`、`torch.musa.is_available() == True`
- `设备: MTT S80`
- `mm fp32` n=256/1024/2048 rel_err 0 / 1.3e-6 / 2.2e-6，PASS
- `mm fp16` rel_err ~4e-4 / ~3.5e-4 / ~2.6e-4，PASS
- `conv2d fp32` rel_err ~3.7e-7 PASS；`conv2d fp16`（走 fp32 计算路径）rel_err ~3.8e-4 PASS
- transformer block（matmul+softmax+silu）rel_err ~2.6e-5 PASS
- 性能：`mm fp32 2048^3` ~3.35 ms / ~5100 GFLOPS；`mm fp16 2048^3` ~48 ms / ~357 GFLOPS

### 镜像内容摘要（对应 `Containerfile` 五步）

| 层 | 来源 |
|---|---|
| 底座 | `registry.mthreads.com/mcconline/musa-pytorch-release-public:rc3.1.0-v1.3.0-S80-py310`（conda env `py310`） |
| 1) 换 PyTorch | `wheels/torch-2.2.0-*.whl` + `wheels/torch_musa-2.0.0-*.whl`，`pip install --no-deps --force-reinstall` |
| 2) SDK 4.0.1 库 | `stack/lib/` → `/opt/stack/lib/`（2.94 GB）：`libmudnn.so.2.8.0.0` 全套 + `libmublas.so`（`5b4f83fe…`）+ `libmupti.so.0.7.3`（`377a393c…`） |
| 3) 驱动 UMD 快照 | 镜像内 `/usr/lib/x86_64-linux-gnu/musa/*` 与旧 `libmusa.so.1.0*`/`libmusart.so.1.0*` → `/opt/driver-libs/`（给仍链接 soname 1.0 的 UMD 组件） |
| 4) ENV | `LD_LIBRARY_PATH=/host-musa-lib:/opt/stack/lib:/usr/local/musa/lib:/opt/driver-libs`（顺序敏感），`PATH` 前置 conda py310 |
| 5) ENTRYPOINT / CMD | `ENTRYPOINT []`（底座 entrypoint 末尾 `exec /bin/bash` 会吞掉 CMD）；`CMD` = `python /opt/verify_musa.py` |
| 挂载 | 宿主 `/usr/local/musa/lib` 只读挂 `/host-musa-lib`（提供 `libmusa.so.1.5` / `libmusart.so.1.5`） |

### 已知限制（mudnn 2.8.1 + torch_musa 2.0.0 @ S80）

- **bf16 不可用**：S80 硬件不支持 BF16，datacast kernel 缺失（err 98）。
- **fp16 GEMM 慢约 13×**：2048³ 约 357 GFLOPS，而 fp32 约 5100 GFLOPS → 计算走 fp32。
- **conv2d 无原生 HALF kernel**（`NOT_SUPPORTED: HALF,HALF,HALF`）→ SD1.5 等整条管线 fp32。
- 镜像内的 torch_musa wheel 是 **py310（conda env `py310`）**，其它 Python 版本不适用。
- **不要升级底座到 rc4.2.0+**（要驱动 ≥ 3.1.0，当前 3.0.0 不兼容）。

## 4. llama.cpp 镜像 `musa-llamacpp:s80`

### 二进制从哪来

本镜像**不编译** llama.cpp，只装已经编好的二进制。源码是
[`gitsang/llama.cpp` 的 `musa` 分支](https://github.com/gitsang/llama.cpp/tree/musa)：
上游 master `4f0f968` + **16 处 S80 / SDK 4.0.1 fixup 直接提交在源码树里**（7 个文件，
全在 `ggml/src/ggml-cuda/`，+112/−16 行），所以 `git clone -b musa` 可以直接构建。
fixup 覆盖 mublas 1.6.0 缺少的 `MUBLAS_TENSOR_OP_MATH` / `mublasGetStatusString`、
CUB 1.12 没有的 `cub::DeviceSegmentedSort`、`__dp4a` 主机侧声明、mcc 4.3.0 的 ISel 崩溃
（wkv `#pragma unroll 4`）、S80 `warpSize=128` 的修正、`mublasGemmBatchedEx` 分段循环、
禁用 device VMM pool、batched 指针数组异步拷贝、MUSA 下 BF16 计算转 F32 等；完整表格和
每处原因见 `gitsang/llama.cpp` 的 `docs/musa/README.md`。

构建用**混合工具链**（驱动始终不动）：

| 角色 | 来源 |
|---|---|
| 编译器 | `mcc` / `clang` **4.3.0**（`MUSA_Toolkits_4.3.0` 的 `bin/`，有 `__byte_perm`、接受 `-Od3`） |
| 头文件 / 库 | **MUSA SDK 4.0.1**（`/mnt/musa-stack/sdk/tk401`，匹配宿主驱动 3.0.0 的 userspace） |
| 运行时 | 宿主 `/usr/local/musa/lib`（soname 1.5）+ `/opt/stack/lib`（mudnn 2.8.1） |
| OpenMP | libomp 14（基础镜像 conda py310 的 `/opt/conda/envs/py310/lib/libomp.so`） |

完整 cmake 命令（`toolchain/` 里 `bin/` → SDK 4.3.0，`include`+`lib`+`cmake` → SDK 4.0.1）：

```bash
cmake -S . -B build \
  -DGGML_MUSA=ON -DMUSA_ARCHITECTURES=21 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=toolchain/bin/clang -DCMAKE_CXX_COMPILER=toolchain/bin/clang++ \
  -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=ON \
  -DCMAKE_EXE_LINKER_FLAGS="-L/opt/omp-lib -Wl,-rpath,/opt/omp-lib" \
  -DCMAKE_SHARED_LINKER_FLAGS="-L/opt/omp-lib -Wl,-rpath,/opt/omp-lib" \
  -DMUSA_PATH=$PWD/toolchain -DMUSAToolkit_ROOT=$PWD/toolchain
cmake --build build -j12 --target llama-server
```

混合工具链的容器内构建脚本在 moore 仓库
`deploy/scripts/build-llama-cpp-musa.sh`，产物在 `/mnt/llama-cpp/build-final/bin`
（`llama-server` + `libggml*.so` / `libllama*.so`）。

`libomp.so` 单独拷到 `/mnt/llama-cpp/omp-lib`（**只能拷这一个文件**）：

```bash
docker run --rm -v /mnt/llama-cpp/omp-lib:/m \
  musa-s80:tm2.0.0-sdk4.0.1 cp /opt/conda/envs/py310/lib/libomp.so /m/
```

不能把整个 conda lib 目录加进搜索路径——那里的 `libtinfo.so.6` 是宽字符版本，缺
`libmusa.so.1.5` 需要的 `NCURSES6_TINFO_*` 版本化符号。

### 构建镜像

`Containerfile.llamacpp` 的 build context（`bin/` + `omp-lib/` + Containerfile）由脚本
组装到 `/mnt/musa-stack/llamacpp-ctx`，**不要直接 `docker build`**：

```bash
scripts/build-llamacpp.sh                                  # -> musa-llamacpp:s80
BUILD_DIR=/mnt/llama-cpp/build-musa IMAGE=musa-llamacpp:test scripts/build-llamacpp.sh
```

脚本做三件事：(1) `rsync --delete` 同步 `BUILD_DIR/bin/` 到 context（排除 `core` /
`core.[0-9]*` 这类 coredump，并断言 `core` 不在）；(2) 拷入 `omp-lib/libomp.so` 与
`Containerfile.llamacpp`；(3) `docker build -t musa-llamacpp:s80`。

环境变量：`BUILD_DIR`（默认 `/mnt/llama-cpp/build-final`）、`OMP_LIB`（默认
`/mnt/llama-cpp/omp-lib`）、`IMAGE`（默认 `musa-llamacpp:s80`）、`CTX`（默认
`/mnt/musa-stack/llamacpp-ctx`）。

镜像本体：`FROM musa-s80:tm2.0.0-sdk4.0.1` → `bin/` → `/opt/llama/bin/`、`omp-lib/` →
`/opt/omp-lib/`、`LD_LIBRARY_PATH=/host-musa-lib:/opt/stack/lib:/opt/omp-lib:/opt/llama/bin:/usr/local/musa/lib:/opt/driver-libs`、
`WORKDIR /opt/llama/bin`、`CMD []`、`ENTRYPOINT ["/opt/llama/bin/llama-server"]`。
`/opt/llama/bin` 必须在 `LD_LIBRARY_PATH` 里——这些 `.so` 的 `DT_RUNPATH` 保留的是构建机
路径（`/mnt/llama-cpp/build-final/bin`），镜像里不存在。

### 运行示例

```bash
docker run --rm --runtime mthreads \
  -v /usr/local/musa/lib:/host-musa-lib:ro \
  -v /mnt/models:/mnt/models \
  musa-llamacpp:s80 \
  -m /mnt/models/qwen4/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf \
  -ngl 99 -c 262144 --n-cpu-moe 48 -fa on -ctk q4_0 -ctv q4_0 \
  --host 0.0.0.0 --port 8080
```

生产用的完整命令（含 `--ple`、`-ot per_layer_token_embd=CPU`、`-np 1`、`-b/-ub`、`--fit off`、
`--alias`、`--metrics --slots`）见 moore 仓库的 `deploy/compose.yaml` 的 `qwen4` 服务与
`deploy/scripts/serve-qwen4.sh`；两者的关键三件：`-c 262144 --n-cpu-moe 48`
（256K 上下文、仅 5194 MiB 显存）、`-fa on`（`-fa auto` 在该后端会静默退化）与
`-ctk/-ctv q4_0`（16 GiB 卡上唯一能装下 256K 的 KV 量化）。

不跑模型的冒烟检查：

```bash
docker run --rm -v /usr/local/musa/lib:/host-musa-lib:ro musa-llamacpp:s80 --version
docker run --rm --entrypoint bash musa-llamacpp:s80 -c \
  'ldd /opt/llama/bin/llama-server | grep -i "not found" || echo OK'
```

## 已知限制

- S80 硬件不支持 bf16；fp16 GEMM 约慢 13×（见上）。
- `GGML_MUSA_GRAPHS=ON` 能编过，但第一次 graph capture/launch 在 `libmusart.so.1.5.4` 里
  SIGSEGV → graph 保持关闭。
- 非默认 MUSA 流上的 RNG 类算子不可靠（multinomial 返回未初始化索引），采样留在默认流。
- `--moe-cache-mib` 在 Qwen4-35B-A3B 上 ≥ 4750 MiB 会退化输出，默认关闭。
- `--spec-type draft-mtp` 会改变 greedy 输出（上游 batch-invariance 问题），默认关闭。

## 相关链接

- [gitsang/llama.cpp `musa` 分支](https://github.com/gitsang/llama.cpp/tree/musa) —
  S80 / SDK 4.0.1 兼容 fixup（16 处，7 文件）+ `docs/musa/README.md`（完整构建命令与表格）
- [gitsang/moore](https://github.com/gitsang/moore) — S80 VM 的完整部署仓库：混合工具链构建脚本
  （`deploy/scripts/build-llama-cpp-musa.sh`）、服务栈 compose、实测数据与踩坑记录
  （`docs/deploy-env-check.md` §7、`docs/adaptation-qwen4-35b-a3b.md`）
