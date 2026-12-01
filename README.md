# socrates-kernel

**Redmi K60 Pro**（型号 `22127RK46C`，代号 `socrates`）自编译 GKI 5.15 内核：
**SukiSU Nova（内置模式）+ KPM + SUSFS**。内部代号 Hoshiuta（星之歌）。

基于 AOSP `kernel/common` 的 `android13-5.15` 分支构建，直接使用设备原厂 `/proc/config.gz`
作为配置基线，因此 `vendor_dlkm` 与 `vendor_boot` 里全部 622 个厂商模块的 MODVERSIONS CRC
与原厂内核完全一致。

```
Linux version 5.15.194-android13-8-00019-gf4321180a397-ab15212794
(tnxg@hoshiuta) ... #3-TNXG SMP PREEMPT
```

## 设备与环境

| 项 | 值 |
| --- | --- |
| 机型 | Redmi K60 Pro（`22127RK46C` / `socrates`） |
| 平台 | SM8550（`kalama`） |
| 系统 | HyperOS 3 `OS3.0.304.0.WMKCNXM`（Android 16, `BP2A.250605.031.A3`） |
| 原厂内核 | GKI `5.15.194-android13-8-00019-gf4321180a397-ab15212794` |
| KMI | `android13-5.15` |
| 分区 | A/B（virtual A/B），`boot` 只放内核（无 ramdisk），`init_boot` 放 ramdisk |
| Bootloader | 已解锁（`verifiedbootstate=orange`），不校验 AVB |

## 特性

- **SukiSU Nova 内置模式**：`CONFIG_KSU=y`，不再需要把 `kernelsu.ko` 塞进 `init_boot`。
- **SUSFS v2.4.0**：隐藏挂载、伪装 `uname`、open 重定向、kstat/map 等。
- **KPM**：加载运行时 `.kpm` 内核补丁模块（KernelPatch Loader，ABI v2）。
- **ABI 对齐**：所有厂商模块导入符号的 MODVERSIONS CRC 与原厂一致，`module_layout` 相同。
- **伪装友好**：`uname -r` 仍返回原厂版本串，不暴露自编译痕迹。

## 目录结构

```
build.sh                  构建入口：集成驱动、应用配置、编译、重打包 boot
config/stock.config       设备原厂内核配置（/proc/config.gz）
config/deltas.config      相对原厂的增量配置
tools/check_abi.py        对比内核导出符号 CRC 与厂商模块导入 CRC
tools/repack_boot.py      替换 boot.img 中的内核（v3/v4 头，已验证 round-trip）
tools/pull-backup.sh      备份启动分区、vendor 模块、shared storage
tools/flash-boot.sh       刷入指定槽位
tools/on-ota.sh           OTA 后、重启前重新植入内核
tools/rollback.sh         切槽 / 恢复原厂镜像
```

`src/`、`out/`、`toolchain/`、`stock/` 是本地构建目录，不纳入版本管理。

## 构建

### 1. 工具链

```bash
# AOSP 预编译 clang 14.0.7（r450784e，与原厂构建一致）
# 放到 toolchain/ 下，build.sh 会自动搜索 bin/clang
```

另外需要一套 aarch64 GNU 工具链，仅用于编译 KernelPatch 的 `kpimg`（见下文“坑 4”）。

### 2. 源码与补丁

```bash
mkdir -p src && cd src

git clone --depth 1 -b android13-5.15 \
    https://android.googlesource.com/kernel/common common
git clone --depth 1 -b builtin \
    https://github.com/SukiSU-Nova/SukiSU-Nova Nova-builtin
git clone --depth 1 -b gki-android13-5.15 \
    https://gitlab.com/simonpunk/susfs4ksu susfs4ksu
```

### 3. 编译

```bash
./build.sh
```

`build.sh` 会做四件事：把 Nova 驱动挂进 `drivers/kernelsu`、应用 SUSFS 补丁、
用原厂配置 + 增量配置生成 `.config`、编译 `Image modules` 并重打包 `boot.img`。

### 4. 注入 KPM Loader

Nova 的 KPM 支持由两部分组成：内核侧的桥接代码（`CONFIG_KPM=y`）和注入内核镜像的
KernelPatch Loader。用 Nova 官方发布的 `kpimg` + `kptools` 最稳：

```bash
kptools -p -i out/arch/arm64/boot/Image \
        -k kpimg --root-skey-fd 3 \
        -o out/Image.patched 3< <(openssl rand -hex 24)
```

`--root-skey-fd` 的随机值只存在镜像里，不要提交到仓库。

### 5. 打包 boot

用 `tools/repack_boot.py` 把打好补丁的内核塞回原厂 `boot.img` 的头部（v4、ramdisk 为 0、
`signature_size` 置 0）。

## 关键实现细节

1. **vermagic 的 release 段不参与校验。** 厂商模块的 `vermagic` 是 `5.15.78`，而内核是
   `5.15.194`：只要 `CONFIG_MODVERSIONS=y`，`same_magic()` 会跳过 release 段，
   只比较 `SMP preempt mod_unload modversions aarch64`。真正决定能否加载的是每个导入符号的 CRC。
2. **不能关 `CONFIG_DEBUG_INFO` / `CONFIG_DEBUG_INFO_BTF`。** 实测关掉后 genksyms 生成的
   CRC 整体改变（例如 `no_llseek` 从 `0x528c8b55` 变成 `0xe8f117a7`），全部厂商模块都会
   `disagrees about version`。LTO full/thin、KASAN、KSU、SUSFS 都不影响 CRC。
3. **`CONFIG_TRIM_UNUSED_KSYMS` 必须关。** 原厂配置里的白名单指向 AOSP 内部构建路径
   （`/mnt/disks/build-disk/.../abi_symbollist.raw`），本地不存在会直接让构建失败。
4. **`kpimg` 必须用 freestanding 交叉编译。** x86 上用 clang 14 编 `kernel/` 会撞上
   `.setup.map` 大小断言和 GOT/PLT 断言；改用 `aarch64-linux-gnu-gcc -fno-pie -fno-pic`，
   并配合 `aarch64-linux-gnu-ld`。`kpimg` 与 `kptools` 版本必须配对，混用会产出无法启动的镜像。
5. **`.kpm` 模块要加 `-fno-unwind-tables -fno-asynchronous-unwind-tables`。**
   否则 `.rela.eh_frame` 里的 `R_AARCH64_PREL32` 会让加载器报
   `overflow in relocation type 261`，最终表现为 `Exec format error`。
6. **不要在空槽位上试机。** 这台设备的 `super` 里只分配了 `_a` 的 `system/vendor/product/...`
   逻辑分区，`_b` 全是空 extent。切到 B 槽必然启动失败，且会被 bootctl 标记为不可启动。
   验证新内核请用 `fastboot boot <img>` 临时启动，失败重启即回原槽。
7. **`scripts/extract-cert.c` 需要兼容 OpenSSL 3+。** 它用的 `ENGINE_*` 在新版 OpenSSL 上
   链接失败；本项目不签名模块，所以把 pkcs11 分支改成直接报错即可（`build.sh` 已包含这段修改）。

## 版本与发布

发布 tag 采用 `socrates-YYYYMMDD`（代号 + 日期），例：`socrates-20261201`。
内核 banner 里的 `#N-TNXG` 是同一份构建的内部编号，可用 `uname -a` 与 release 对应：

```text
#3-TNXG SMP PREEMPT Tue Dec 1 18:03:28 CST 2026
```

## 验证

```bash
python3 tools/check_abi.py --symvers out/Module.symvers \
        --modules stock/vendor_dlkm_modules
# OK: every imported symbol resolves with an identical CRC

adb shell su -c 'ksud -V; ksud susfs version; ksud kpm version'
adb shell su -c 'ksud extension list'
```

`ksud extension list` 里 `kpm`、`susfs` 应为 `supported=1`。

## 刷写与回滚

```bash
adb reboot bootloader
fastboot flash boot_a out/boot.img
fastboot reboot
```

回滚用原厂镜像（`tools/rollback.sh restore`），或切回未改动的槽位。

OTA 之后、重启之前执行 `tools/on-ota.sh`：它会 dump 新槽位的原厂 `boot.img`，
用当前内核重打包后刷入并切槽。

## 许可证

本仓库的脚本与文档以 **GPL-3.0** 发布，见 [LICENSE](LICENSE)。

内核本身来自 AOSP `kernel/common`（GPL-2.0），本项目在其之上应用了第三方补丁：

- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) — GPL-2.0
- [susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) — GPL-2.0
- [SukiSU_KernelPatch_patch](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch)（KernelPatch，GPL-2.0）

分发编译产物时请一并遵守上述项目的许可证。

## 免责声明

修改 `boot` 分区有变砖风险。请先完整备份所有启动分区，并确保能通过 Fastboot 恢复。
本仓库按“现状”提供，不对设备损坏、数据丢失或保修失效承担责任。
