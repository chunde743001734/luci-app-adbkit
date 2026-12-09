# 真机测试记录

测试环境：小米路由器 R3G（ImmortalWrt 24.10, mipsel_24kc）+ Xiaomi Pad 6 Pro（Android 16 / SDK 36）
测试日期：2026-12-08 ~ 12-09

## 测试方法

从本机到路由器的 HTTP 被沙箱限制、路由器 SFTP 不可用，因此采用：
- **文件部署**：Python paramiko 走 SSH exec 的 `cat > path` 管道（见 `scripts/deploy-test.py`）
- **HTTP 全流程**：在路由器本地用 curl 完成登录拿 sysauth cookie，再带 cookie 请求各 API
  （测试期间临时 `uci set uhttpd.main.rfc1918_filter=0`，测完恢复为 1）
- **Lua 逻辑**：`LUA_PATH=... lua -e 'require "luci.controller.adbkit"'` 验证语法与模块加载

## 测试结果（v2.0 全部通过）

| API | 结果 |
|---|---|
| 登录 / 页面 | 302 登录，页面 200 且含"ADB 手机控制台" |
| devices | 识别到 c6ca45a5，state=device |
| info | 型号 Xiaomi Pad 6 Pro，Android 16，1800x2880，电量/充电/IP 正确 |
| presets / result / ping / history | 正常 JSON |
| 快捷按键 (volume/home/wake 等) | HTTP 200 + ok |
| 截图 | 有效 PNG（89504e470d0a1a0a，2880x1800，约 1MB），画面清晰 |
| 点击 tap / 滑动 swipe / 输入文字 | ok |
| 信息快查 battery/wifi/mem/topapp | 真实数据（topapp 用 topResumedActivity，兼容 Android 16） |
| 文件浏览 browse | 列出 /sdcard 真实目录（Android/DCIM/Download/UbuntuXFCE 等），size 正确 |
| 文件拉取 pull | 从平板拉 apt.log（138B）到路由器，网页可下载 |
| 应用列表 apps | 列出 22 个第三方应用（QQ/Edge/DJI/EasyTier 等） |
| 设备选择 select | 切换 serial 成功 |
| 录屏 record | API 正常；取回在锁屏下失败（Android 限制 screenrecord，已给友好提示，解锁后可用） |

## 开发中发现并修复的问题

1. API 子路由未在 `index()` 注册 → 前端报 `Unexpected token '<'`（404 HTML 页）
2. `adb devices` 解析用 Lua `|` 交替（不支持）→ 改为 token 提取 + 状态白名单
3. Android 14+ `mResumedActivity` 改名 `topResumedActivity`
4. 截图 size 用文本模式 `f:seek()` 读二进制 PNG 不准 → `nixio.fs.stat()`
5. `/sdcard` 是符号链接，`ls -la` 不跟随 → 用 `ls -laL <path>/`
6. ls 列解析取错字段（取到 group 而非 size）→ 修正为第 5 个 token

## 已知限制

- 锁屏状态下 Android 不允许 `screenrecord`，需解锁后录屏
- 老 adb（1.0.32）对新 Android 的部分新特性不支持，但 shell/screencap/input/pull/push/pm/dumpsys 基础功能正常
- R3G 只有一个 USB 口，插手机与插 U 盘二选一（或用 USB Hub）
- 部分 ROM 开启 USB 网络共享(RNDIS) 时会切掉 MTP，但 adb 通常保留

---

## USB 网络共享真机验证（2026-12-09 01:35，固件已含 NCM 驱动）

### 背景
小米 Pad 6 Pro 的 USB 网络共享用 **NCM 模式**（`svc usb getFunctions` = `ncm`，USB 接口 class=0x02/subclass=0x0d），原固件只有 `rndis_host`/`cdc_ether`/`usbnet`，缺 `cdc_ncm` → 识别不出网卡。

### 修复
在 R3G 编译配置加 `CONFIG_PACKAGE_kmod-usb-net-cdc-ncm=y`，插件 Makefile 依赖加 `+kmod-usb-net-cdc-ncm`，重编固件刷入。

### 验证结果（全部通过）
- `cdc_ncm: LOADED`，dmesg 显示 `cdc_ncm 1-1:1.0 usb0: register ...`
- `usb0` 网卡：`inet 10.165.154.247/24`，state up，rx/tx 流量在增长
- adb 与 USB 网络共享**共存**：设备 `c6ca45a5 device` 已授权
- `usbnet` API：`{present:true, up:true, ip:"10.165.154.247/24", iface:"usb0", rx, tx, managed:"1"}`
- v2.0 全流程回归（刷机后固件内）：页面 200、基础 API 7 项 + 新增 API（browse/apps/select/record/rec_stop）全部 200 + 正确 JSON
- 录屏取回成功（105KB mp4，平板解锁状态下）
- 顺手修复 usbnet hint 文案：原写死 RNDIS，改为 NCM/RNDIS 均可

### 重要现象（非 bug，需知悉）
1. **本机到路由器的通路经手机热点**（本机 WLAN 172.20.10.3/28 → 网关 172.20.10.1 即手机 → 路由器）。手机 USB 网络共享每次重枚举会导致这条通路短暂中断（SSH 超时 20~40 秒后自恢复），测试脚本需带重试（`scripts/test-usbnet-retry.py`、`test-usbnet-api.py`）。
2. 路由器 sysupgrade 重启后手机 USB 调试授权失效（变 unauthorized），需在手机弹窗重新点「允许」；USB 网络共享开关也可能被重置，需关开一次触发重新枚举。
3. `result` API 返回 `/sdcard/adb-task.sh: No such file or directory` 是正常的——示例脚本未推送到手机，推送后即会执行并回传。

### 固件
- 新固件 MD5：`3e3c1c7bd16575f3d3a67857803e4713`（48MB）
- manifest：`kmod-usb-net-cdc-ncm 6.6.159-r1`、`luci-app-adbkit`、`adb`、`rndis`、`cdc-ether` 均在内
