#!/bin/sh
# 全流程 HTTP 测试 v2.0 所有 API（在路由器本地执行）
CK=/tmp/ak-ck.txt
: "${ADBKIT_HOST:=192.168.100.1}"
: "${ADBKIT_PASSWORD:?请设置环境变量 ADBKIT_PASSWORD（路由器 root 密码）}"
BASE=http://$ADBKIT_HOST/cgi-bin/luci/admin/network/adbkit
rm -f $CK

# 临时关闭 rfc1918_filter 以便 curl 登录
uci set uhttpd.main.rfc1918_filter=0; uci commit uhttpd
/etc/init.d/uhttpd restart >/dev/null 2>&1; sleep 2

echo "=== 登录 ==="
curl -s -c $CK -o /dev/null -w "login=%{http_code}\n" -d "luci_username=root&luci_password=$ADBKIT_PASSWORD" http://$ADBKIT_HOST/cgi-bin/luci

echo "=== 页面 ==="
curl -s -b $CK -o /tmp/ak-page.html -w "page=%{http_code}\n" "$BASE"
grep -q "ADB 手机控制台" /tmp/ak-page.html && echo "页面内容OK" || echo "页面内容异常"

echo "=== 基础 API ==="
for api in devices info usbnet presets result ping history; do
  code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" "$BASE/$api")
  printf "%-10s %s  " "$api" "$code"; head -c 100 /tmp/r.txt; echo ""
done

echo "=== 新增 API：文件浏览 ==="
code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" -d "path=/sdcard" "$BASE/browse")
printf "browse     %s  " "$code"; head -c 150 /tmp/r.txt; echo ""

echo "=== 新增 API：应用列表 ==="
code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" "$BASE/apps")
printf "apps       %s  " "$code"; head -c 150 /tmp/r.txt; echo ""

echo "=== 新增 API：设备选择 ==="
code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" -d "serial=${ADBKIT_SERIAL:-c6ca45a5}" "$BASE/select")
printf "select     %s  " "$code"; head -c 100 /tmp/r.txt; echo ""

echo "=== 新增 API：录屏 ==="
code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" -d "secs=5" "$BASE/record")
printf "record     %s  " "$code"; head -c 100 /tmp/r.txt; echo ""

echo "=== 新增 API：取回录像 ==="
sleep 6
code=$(curl -s -b $CK -o /tmp/r.txt -w "%{http_code}" "$BASE/record_stop")
printf "rec_stop   %s  " "$code"; head -c 120 /tmp/r.txt; echo ""

echo "=== 恢复安全设置 ==="
uci set uhttpd.main.rfc1918_filter=1; uci commit uhttpd
/etc/init.d/uhttpd restart >/dev/null 2>&1; echo done
