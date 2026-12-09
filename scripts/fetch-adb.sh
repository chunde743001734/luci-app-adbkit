#!/bin/sh
# 从 OpenWrt 官方软件源下载指定架构的现成 adb ipk（无需本地编译）
# 用法: ./fetch-adb.sh <arch> [version]
#   ./fetch-adb.sh aarch64_cortex-a53 24.10
set -e

ARCH=${1:-}
VERSION=${2:-24.10}
[ -n "$ARCH" ] || { echo "用法: $0 <arch> [version]"; exit 1; }

OUT=./output/$ARCH
mkdir -p "$OUT"

# adb 位于 base 仓库；不同版本目录名不同，逐个尝试
BASES="
https://downloads.openwrt.org/releases/$VERSION/packages-$VERSION/$ARCH/base
https://downloads.openwrt.org/releases/$VERSION/packages-$VERSION/$ARCH/packages
https://archive.openwrt.org/releases/$VERSION/packages-$VERSION/$ARCH/base
https://mirrors.ustc.edu.cn/openwrt/releases/$VERSION/packages-$VERSION/$ARCH/base
"

echo "=== 探测 $ARCH 的 adb ipk (OpenWrt $VERSION) ==="
for b in $BASES; do
  echo "尝试 $b"
  name=$(wget -qO- "$b/" 2>/dev/null | grep -oE 'adb_[0-9][^" ]*\.ipk' | head -1 || true)
  if [ -n "$name" ]; then
    echo "找到: $name"
    wget -q "$b/$name" -O "$OUT/$name"
    echo "下载完成: $OUT/$name"
    ls -lh "$OUT/$name"
    exit 0
  fi
done

echo "所有源都没找到 adb ipk。请改用 build-for-arch.sh 本地编译，或检查架构名。"
exit 1
