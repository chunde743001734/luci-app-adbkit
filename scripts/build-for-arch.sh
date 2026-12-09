#!/bin/sh
# 为单个架构编译 adb ipk + luci-app-adbkit(all) ipk
#
# 用法:
#   ./build-for-arch.sh <arch> [openwrt_version]
#   ./build-for-arch.sh aarch64_cortex-a53 24.10
#
# 原理：下载对应架构的官方 OpenWrt SDK，把 adb 源码包与本项目插件放进 SDK，
#       用 SDK 的交叉编译工具链产出 ipk。插件本体是 all 架构，一份即可。
set -e

ARCH=${1:-}
VERSION=${2:-24.10}
[ -n "$ARCH" ] || { echo "用法: $0 <arch> [version]"; echo "常见: aarch64_cortex-a53 arm_cortex-a7_neon-vfpv4 x86_64 mipsel_24kc mips_24kc"; exit 1; }

WORK=${WORKDIR:-/tmp/adbkit-sdk-$ARCH}
OUT=${OUTDIR:-./output/$ARCH}
SDK_BASE="https://downloads.openwrt.org/releases/$VERSION/targets"
PROJ=$(cd "$(dirname "$0")/.." && pwd)

echo "=== 架构: $ARCH | OpenWrt $VERSION | 工作目录: $WORK ==="
mkdir -p "$WORK" "$OUT"

# 1. 探测 SDK：不同架构属于不同 target/subtarget，这里用一个映射表 + 自动探测兜底
sdk_url=""
case "$ARCH" in
  aarch64_cortex-a53)        T=armsr/armv8 ;;
  aarch64_cortex-a72)        T=bcm27xx/bcm2710 ;;
  aarch64_generic)           T=armsr/armv8 ;;
  arm_cortex-a7_neon-vfpv4)  T=ipq40xx/generic ;;
  arm_cortex-a9)             T=ipq806x/generic ;;
  x86_64)                    T=x86/64 ;;
  mipsel_24kc)               T=ramips/mt7621 ;;
  mips_24kc)                 T=ath79/generic ;;
  *) echo "未知架构 $ARCH，请手动指定 SDK URL"; exit 1 ;;
esac

echo "尝试 target: $T"
sdk_url=$(wget -qO- "$SDK_BASE/$T/" 2>/dev/null | grep -oE 'https?://[^" ]+openwrt-sdk-[^" ]+\.tar\.xz' | head -1 || true)
if [ -z "$sdk_url" ]; then
  sdk_url="$SDK_BASE/$T/$(wget -qO- "$SDK_BASE/$T/" 2>/dev/null | grep -oE 'openwrt-sdk-[^" ]+\.tar\.xz' | head -1)"
fi
[ -n "$sdk_url" ] || { echo "未找到 $ARCH 的 SDK，请检查网络或版本"; exit 1; }
echo "SDK: $sdk_url"

# 2. 下载解压 SDK
SDKDIR="$WORK/sdk"
if [ ! -d "$SDKDIR/Makefile" ]; then
  rm -rf "$SDKDIR"
  echo "下载 SDK..."
  wget -q "$sdk_url" -O "$WORK/sdk.tar.xz"
  mkdir -p "$SDKDIR"
  tar -xJf "$WORK/sdk.tar.xz" -C "$SDKDIR" --strip-components=1
fi

# 3. 准备 adb 源码包（从 ImmortalWrt 核心树）
if [ ! -d "$SDKDIR/package/utils/adb" ]; then
  echo "准备 adb package..."
  mkdir -p "$SDKDIR/package/utils/adb"
  cp "$PROJ/package/adb/Makefile" "$SDKDIR/package/utils/adb/Makefile" 2>/dev/null || {
    echo "缺少 package/adb/Makefile，请用 fetch-adb.sh 拉取"; exit 1;
  }
fi

# 4. 准备插件（src-link 到项目根，插件是 all 架构）
mkdir -p "$SDKDIR/package/adbkit"
cp -a "$PROJ/luasrc" "$SDKDIR/package/adbkit/"
cp -a "$PROJ/root" "$SDKDIR/package/adbkit/"
cp "$PROJ/Makefile" "$SDKDIR/package/adbkit/Makefile"

# 5. 配置并编译
cd "$SDKDIR"
./scripts/feeds update -a >/dev/null 2>&1 || true
./scripts/feeds install -a >/dev/null 2>&1 || true
cat > .config <<'EOF'
CONFIG_PACKAGE_adb=y
CONFIG_PACKAGE_luci-app-adbkit=y
CONFIG_PACKAGE_luci-compat=y
CONFIG_TARGET_DEVICE_armsr_devices_generic=y
EOF
make defconfig >/dev/null 2>&1 || true
make -j$(nproc) package/adb/compile package/adbkit/compile V=s

# 6. 收集 ipk
find bin -name 'adb_*.ipk' -exec cp {} "$OUT/" \;
find bin -name 'luci-app-adbkit_*.ipk' -exec cp {} "$OUT/" \;
echo "=== 完成，产物在 $OUT ==="
ls -lh "$OUT"
