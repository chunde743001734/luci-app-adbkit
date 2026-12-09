#!/system/bin/sh
# 手机侧示例任务：插入路由器后由 adb 自动执行，stdout 回传路由器。
# 用 adb push 把它放到 /sdcard/adb-task.sh
echo "===== 手机任务报告 $(date) ====="
echo "型号     : $(getprop ro.product.model)"
echo "品牌     : $(getprop ro.product.brand) $(getprop ro.product.manufacturer)"
echo "Android  : $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk))"
echo "序列号   : $(getprop ro.serialno)"
echo "分辨率   : $(wm size 2>/dev/null | head -1)"
echo "电量     : $(cat /sys/class/power_supply/battery/capacity 2>/dev/null)%"
echo "充电     : $(cat /sys/class/power_supply/battery/status 2>/dev/null)"
echo "Wi-Fi IP : $(ip -f inet addr show wlan0 2>/dev/null | grep -o 'inet [0-9.]*' | head -1)"
if [ -d /data/data/com.termux ]; then
  echo "Termux   : 已安装"
else
  echo "Termux   : 未安装"
fi
echo "================================"
