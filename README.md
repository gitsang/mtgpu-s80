# mtgpu-s80 — MTT S80 driver (mtgpu 3.0.0) Debian 12 patches

Minimal repository: **only the patch** needed to build and load the Moore
Threads `mtgpu` 3.0.0 kernel driver on **Debian 12 / kernel 6.1** for an
**MTT S80**, plus a script that stages the vendor driver source tree and the
closed prebuilt object from your own copy of the official `.deb`.

Nothing from Moore Threads' driver package is redistributed here.

## Background

The official `musa_3.0.0-pc.amd64.deb` ships a DKMS kernel module source tree at
`/usr/src/mtgpu-3.0.0/`, which is **half open source, half prebuilt object**:

| Part | Where | License |
|---|---|---|
| DRM/KMS, display, audio, VPU, PVR services, OS glue — ~394 `.c`/`.h` files | `src/`, `inc/`, `Makefile`, `dkms.conf`, `conftest` | per-file headers: **Dual MIT/GPLv2** (© Moore Threads; `src/pvr/*` © Imagination Technologies, also Dual MIT/GPLv2) |
| Core command submission / scheduling / memory — **no source** | `objs/x86_64/mtgpu_core.o_binary` (5.8 MB prebuilt relocatable object, linked into `mtgpu.ko` as `mtgpu_core.o`, `Makefile:119-120`) | proprietary, shipped only inside the vendor `.deb` |
| GPU firmware (`mtfw-gen2.bin`, `musa.fw.*`, ...) | `/lib/firmware/mthreads/` in the `.deb` | proprietary |

The PC driver for S80 is frozen at **3.0.0** (2025-04-29, download from
mthreads.com). Debian 12 is not in the vendor's support matrix (Intel/AMD +
Ubuntu only) — hence the two patches below.

## The patch (`patches/0001-debian-12-kernel-6.1-compat.patch`)

1. **`pci_resize_resource` 4th argument** (`src/common/os-interface.c:3237`):
   Debian 6.1.192 backported the 4-argument
   `pci_resize_resource(dev, resno, size, exclude_bars)`; the vendor tree
   calls the 3-argument form and fails to compile. `0` = old behaviour.
2. **"Ubuntu" distro marker** (`src/common/os-interface.c:4614`):
   the closed `mtgpu_core.o_binary` probes the running distro with
   `strstr(utsname.version, "Ubuntu")` and rejects non-Ubuntu kernels for S80
   with `Unsupported OS version` / probe `-524`. The Debian kernel version
   string lacks it, so `os_get_utsname_version()` appends `" Ubuntu"`.
   (The whitelist itself lives inside the closed object; only the version
   string it reads can be changed.)

## Usage

```bash
# 1) stage the vendor tree + closed blob from your own official .deb and patch it
scripts/extract-driver-tree.sh ~/musa/musa_3.0.0-pc.amd64.deb --apply-patches

# 2) rebuild DKMS and reboot
sudo dkms remove -m mtgpu -v 3.0.0 -k $(uname -r) || true
sudo dkms build  -m mtgpu -v 3.0.0 -k $(uname -r)
sudo dkms install -m mtgpu -v 3.0.0 -k $(uname -r)
sudo update-initramfs -u -k $(uname -r)
sudo reboot

# 3) verify
mthreads-gmi
```

Prerequisites: `linux-headers-$(uname -r)`, `dkms`, `build-essential`,
`libdrm2 (>= 2.4.97)`, `libgles2`, **Secure Boot off** (unsigned module),
and BIOS: Resizable BAR + Above 4G Enabled, PCIe link fixed at **Gen2** on
this X99 board.

Reinstalling `musa_*.deb` overwrites `/usr/src/mtgpu-3.0.0`; re-run the same
extract + patch + dkms steps.

## Related repositories

- [gitsang/llama.cpp `musa`](https://github.com/gitsang/llama.cpp/tree/musa) —
  MUSA SDK 4.0.1 compatibility patches for llama.cpp `ggml-musa` on S80.
- [gitsang/moore](https://github.com/gitsang/moore) — full S80 VM setup, base
  image (`Containerfile`), inference services, measured numbers.
