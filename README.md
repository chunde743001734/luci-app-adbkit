# luci-app-adbkit

一个用于 OpenWrt / ImmortalWrt 路由器的 **ADB 安卓设备控制台**。把安卓手机/平板插到路由器 USB 口并完成授权后，即可在网页里远程控制设备、查看屏幕、传输文件、管理应用；还支持一键开启 USB 网络共享（NCM / RNDIS）——让手机把移动网络共享给路由器。

纯 LuCI（Lua）实现，插件本体 **架构无关（`all`）**，可运行在任意 OpenWrt/ImmortalWrt 设备上。

---

## 功能

| 模块 | 说明 |
|---|---|
| 设备面板 | 型号 / Android 版本 / SDK / 电量 / 分辨率 / Wi-Fi IP，8 秒自动刷新；多设备列表点击切换；顶部状态条实时显示设备 / 电量 / IP / 刷新率 |
| 屏幕远控 | `adb exec-out screencap -p` 直出（实测约 60ms/张，上限 ~15 FPS），PNG 校验失败自动回退「写文件 + pull」；单击=点击、拖动=滑动；**自动刷新默认打开（最大 15 FPS）**，工具条上只有「打开 / 关闭」两态；**「屏幕预览」标题与工具条同一行**（截取屏幕 · 自动刷新 · 输入文字 · 下载 · 放大），画面右下角显示横竖屏尺寸 / 当前显示尺寸 / 截图耗时；截图可下载；预览卡片与左列等高，**横竖屏自动适配**：横屏（含平板横屏 2560×1600）按卡片宽度铺满，竖屏按可用视口高度铺满（不再写死 520px）；「放大」进入全屏模式（不遮住 LuCI 左侧导航栏），工具条落到底部、快捷按键紧随其下，点击坐标按实际渲染尺寸换算，缩放后不点偏 |
| 快捷按键 | 唤醒、休眠、主屏、返回、多任务、菜单、音量±；紧凑横排在预览画面下方，放大时随工具条一起固定在全屏底部 |
| 输入文字 | 网页输入后经 `adb shell input text` 直接送到手机当前输入框，不唤起软键盘 |
| 交互终端 | **ttyd（xterm.js）网页终端**跑 `adb shell`，支持键盘 / 粘贴 / 输入法 / Ctrl-C / 方向键 / `top` 等全屏交互程序；独立端口 7682，与官方 luci-app-ttyd 的 7681 互不干扰 |
| 快捷命令 / 信息快查 | 位于终端控制按钮与终端窗口之间，**所有输出直接写入终端**，无独立输入框与输出框 |
| 文件传输 | 浏览手机目录（含 `/sdcard`），单文件拉取到路由器并提供网页下载 |
| 应用管理 | 列出第三方应用（支持包名过滤）、启动、文字「卸载」按钮；**安装 APK**（手机本地路径或 http(s) 链接），安装输入区默认收起 |
| 屏幕录制 | 调用手机端 `screenrecord` 录制并取回到路由器下载 |
| 插入任务 | 手机插入自动执行 `/sdcard/adb-task.sh`；脚本缺失时**自动从路由器推送示例脚本**，支持网页一键推送 / 重新执行 |
| ADB 连接管理 | 手动断开（网络 ADB 连接）/ 重新连接；**一键切换到网络 ADB**（自动取 IP → `tcpip` → `connect` → 自动选中网络设备，之后可拔 USB 线）；设备列表 NET 标记 |
| USB 网络共享 | 一键下发 `svc usb setFunctions ncm,adb`（**保留 adb 不被切断**）→ 轮询等待就绪 → 必要时自动配置 `usb0`（DHCP / 默认路由 / DNS）；hotplug 亦会自动 DHCP；网页显示接口、IP、网关、流量与手机当前 USB 功能 |
| 主题自适应 | 不硬编码背景/文字色，继承 LuCI 主题变量，Argon 亮/暗与 Bootstrap 系列均适配；线条 SVG 图标、扁平控件、无 emoji |

## 界面预览

![总览](docs/screenshots/overview.png)

![应用管理](docs/screenshots/app-manager.png)

![横屏适配示意](docs/screenshots/screen-fit.png)

![全屏放大示意](docs/screenshots/screen-zoom.png)

![真机实测](docs/screenshots/real-device.png)

> `app-manager.png` 为 Argon 主题下的实际渲染（LuCI 登录态页面）；`overview.png` / `screen-fit.png` / `screen-zoom.png` 为无头浏览器布局渲染（顶部蓝色 header 为示意，`screen-zoom.png` 中手机画面为模拟画面），用于展示排版、横竖屏适配与全屏放大效果；`real-device.png` 为小米平板 6 Pro（1800×2880 竖屏）真机实测画面加载后的渲染。

## 安全边界

授权即边界：安卓设备未点「允许 USB 调试」时状态为 `unauthorized`，插件**不会执行任何 adb 控制指令**。
自定义命令仅通过 adb 下发到手机，且禁止反引号与 `$()` 替换，避免逃逸到路由器 shell。

---

## 目录结构

```
luci-app-adbkit/
├── Makefile                                   # OpenWrt 包定义（PKGARCH:=all）
├── luasrc/controller/adbkit.lua               # 全部 JSON API
├── luasrc/view/adbkit/index.htm               # 响应式界面（内联 CSS/JS）
├── root/etc/config/adbkit                     # UCI 配置
├── root/etc/uci-defaults/99-adbkit            # 首次安装初始化
├── root/etc/hotplug.d/usb/30-adb-runner       # 插入触发：USB 网络共享 + 任务脚本
├── root/etc/adbkit/adb-task.sh                # 手机侧示例任务脚本
├── scripts/build-all.sh                       # 多架构一键编译
├── scripts/build-for-arch.sh                  # 单架构编译
├── .github/workflows/build.yml                # GitHub Actions 多架构编译
├── docs/ARCHITECTURES.md                      # 架构与 adb 二进制说明
├── docs/screenshots/                          # 界面实例截图
└── CHANGELOG.md
```

---

## 安装

### 方式 A：加入固件编译（推荐）

1. 把本项目放到 OpenWrt 源码的 `package/` 下，或用 `src-link`：
   ```
   echo "src-link adbkit /path/to/luci-app-adbkit" >> feeds.conf.default
   ./scripts/feeds update -a && ./scripts/feeds install -a
   ```
2. `make menuconfig` 勾选：
   - `LuCI → Applications → luci-app-adbkit`
   - `Utilities → adb`（若目标源里没有，见下方「架构与 adb」）
   - 内核：`Kernel modules → USB Support → kmod-usb-net-rndis`、`kmod-usb-net-cdc-ether`、`kmod-usb-net-cdc-ncm`（新机型 NCM 必需）
3. 编译并刷机。

### 方式 B：直接安装 ipk

```sh
opkg install adb_*.ipk
opkg install luci-app-adbkit_2.2.0-r1_all.ipk
/etc/init.d/uhttpd restart
```

---

## 架构与 adb

插件本身是纯 Lua，`PKGARCH:=all`，**一份 ipk 通吃所有架构**。
真正与架构相关的是 `adb` 二进制。三种获取方式（可组合）：

1. **跟随目标机源**：多数 OpenWrt/ImmortalWrt 源自带 `adb` 包，`menuconfig` 勾选即可，本项目不内置二进制。
2. **多架构编译脚本**：`scripts/build-all.sh` 用官方 SDK 为常见架构分别编译出 adb + 插件 ipk。
3. **源码内置**：adb 源码包（system/core）由 OpenWrt 核心树 `package/utils/adb` 提供，任意架构能源码编译，无需预置平台二进制。

详见 [docs/ARCHITECTURES.md](docs/ARCHITECTURES.md)。

---

## 使用

1. 手机开启「开发者选项 → USB 调试」，插到路由器 USB 口，首次在手机点「允许 USB 调试」。
2. 浏览器打开路由器管理页 → **LuCI → 网络 → ADB Kit**。
3. 设备面板出现后即可使用各功能。
4. USB 网络共享：点「一键开启」即可（下发 `ncm,adb` 并自动配置 `usb0`），手机重新枚举约 5~15 秒后状态自动变为已连接；也可点「配置接口」单独配置，或「关闭共享」回到仅 adb。手动在手机开启 USB 网络共享同样可用，hotplug 会自动 DHCP。
   > 已开启时再点「一键开启」不会重复下发，避免不必要的 USB 重枚举。

> R3G 只有一个 USB 口，插手机时 U 盘需拔掉或用 USB Hub。

## 自定义插入任务

把 `root/etc/adbkit/adb-task.sh` 推到手机：
```sh
adb push adb-task.sh /sdcard/adb-task.sh
```
手机每次插入会自动执行它，stdout 回传并在「插入任务」标签显示。改这个脚本即可定制任务，无需改路由器。

---

## 开发与验证

- 编译：`./scripts/build-for-arch.sh <arch>`（见 scripts/README）
- 一键部署（开发机，配套 R3G 项目）：`python ../Xiaomi-R3G-Immortalwrt/deploy-adbkit.py` —— 推送源码到路由器、清 LuCI 缓存并做 Lua 语法自检。**代码源以本项目为唯一真源**，不要从旧的 `adbkit-feed/` 副本部署。
- HTTP 接口回归：`python ../Xiaomi-R3G-Immortalwrt/test-adbkit-http.py` —— 登录 LuCI 遍历全部 JSON API、校验截图 PNG 与交互终端全流程；`--skip-term` 可跳过终端测试。
- 项目起源于小米 R3G（ImmortalWrt 24.10, mipsel_24kc）真机开发，已在 Xiaomi Pad 6 Pro / Android 16 上完成全流程验证，详见 [docs/TESTING.md](docs/TESTING.md)。

## License

MIT
