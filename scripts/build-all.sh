#!/bin/sh
# 多架构一键编译：为所有常见架构产出 adb ipk + 插件 all ipk
# 用法: ./build-all.sh [openwrt_version]
set -e

VERSION=${1:-24.10}
PROJ=$(cd "$(dirname "$0")/.." && pwd)

ARCHS="
aarch64_cortex-a53
aarch64_cortex-a72
arm_cortex-a7_neon-vfpv4
arm_cortex-a9
x86_64
mipsel_24kc
mips_24kc
"

echo "=== 多架构编译 OpenWrt $VERSION ==="
mkdir -p "$PROJ/output"

FAIL=0
for arch in $ARCHS; do
  echo ""
  echo "########## $arch ##########"
  if "$PROJ/scripts/build-for-arch.sh" "$arch" "$VERSION"; then
    echo "[$arch] OK"
  else
    echo "[$arch] FAILED"
    FAIL=$((FAIL+1))
  fi
done

echo ""
echo "=== 汇总 ==="
[ $FAIL -eq 0 ] && echo "全部成功" || echo "$FAIL 个架构失败"
ls -R "$PROJ/output" | head -60
