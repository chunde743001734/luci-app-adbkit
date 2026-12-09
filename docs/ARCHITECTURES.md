# 架构与 adb 二进制说明

## 1. 插件本体

`luci-app-adbkit` 是纯 Lua + shell，Makefile 里 `LUCI_PKGARCH:=all`，
产出的 `luci-app-adbkit_2.0.0-r1_all.ipk` **不区分架构**，任何 OpenWrt/ImmortalWrt 设备都能装。

## 2. 与架构相关的部分：adb

适配器是 `adb` 二进制，必须匹配目标 CPU 架构。三种策略：

### 策略 A：跟随目标机软件源（默认推荐）

绝大多数 OpenWrt/ImmortalWrt 官方源都带 `adb` 包。`make menuconfig` 勾选
`Utilities → adb` 即可，编译系统会自动从源码构建出匹配架构的二进制。
**本项目不需要内置任何 adb 二进制**。

### 策略 B：用多架构 SDK 编译（本项目提供脚本）

`scripts/build-all.sh` 会为下列常见架构下载官方 SDK，分别编译出 `adb` ipk，
再和 `all` 架构的插件 ipk 打包到 `output/<arch>/`：

| 架构 (OpenWrt ARCH) | 典型设备 |
|---|---|
| `aarch64_cortex-a53` |  ARMv8 路由器（小米 AX3600、Redmi AX6 等） |
| `aarch64_cortex-a72` |  ARMv8 高性能路由器 |
| `aarch64_generic` | 通用 ARM64（ARM CSR1000 等） |
| `arm_cortex-a7_neon-vfpv4` |  ARMv7（斐讯 K3、newifi D2 等） |
| `arm_cortex-a9` |  ARMv7（部分企业级） |
| `x86_64` |  x86 软路由（J1800/N100 等） |
| `mipsel_24kc` |  老款 MT7621/MT7628（小米 R3G、极路由等） |
| `mips_24kc` |  大端 MIPS（部分 AR71xx/ATH79） |

### 策略 C：从官方源直接下载现成 adb ipk（最快）

若目标设备的 OpenWrt 版本与官方源一致，可直接下载对应架构的 `adb` ipk：

```
https://downloads.openwrt.org/releases/<版本>/packages-<版本>/<arch>/base/
https://downloads.openwrt.org/releases/<版本>/targets/<target>/<subtarget>/packages/
```

ImmortalWrt 源：
```
https://mirrors.ustc.edu.cn/immortalwrt/releases/<版本>/packages-<版本>/<arch>/
```

脚本 `scripts/fetch-adb.sh` 会自动从官方源探测并下载当前架构的 adb ipk，
省去本地编译。

## 3. adb 版本说明

OpenWrt 核心树 `package/utils/adb` 使用 Android `platform/system/core` 的
`6fe92d1a3fb1...` 提交，版本号 `5.0.2~6fe92d1a`（adb 自报 `1.0.32`）。
这是目前 OpenWrt 官方维护的稳定版本，兼容 Android 6～16（含本文验证用的 Android 16）。
它对新版 Android 的基础功能（shell / screencap / input / pull / push / pm / dumpsys）都可用。

若需要更新的 adb（如 1.0.41+），可替换 `package/utils/adb/Makefile` 的
`PKG_SOURCE_VERSION` 与 `PKG_MIRROR_HASH` 后重新编译；注意新版 adb 依赖更高版本的
OpenSSL/libcrypto，可能需要在较新的 OpenWrt 分支上使用。

## 4. 架构选择建议

- **不确定架构**：在路由器执行 `opkg print-architecture` 或 `uname -m`。
- **编译固件时**：直接用策略 A，最省事且与系统一致。
- **只装 ipk 不想编译**：策略 C，下载对应架构 adb ipk + 本插件 `all` ipk。
- **做多架构发布包**：策略 B，CI 里跑 `build-all.sh` 产出各架构目录。
