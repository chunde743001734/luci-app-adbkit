-- luci-app-adbkit : ADB phone control panel (standalone project)
-- Runs on an OpenWrt/ImmortalWrt router, talks to an attached Android device over adb.
-- Version 2.2.0
module("luci.controller.adbkit", package.seeall)

local http  = require "luci.http"
local sys   = require "luci.sys"
local nixio = require "nixio"
local uci   = (require "luci.model.uci").cursor()

local ADB        = "/usr/bin/adb"
local TASK_DIR   = "/etc/adb-task"
local RESULT     = TASK_DIR .. "/result.txt"
local SCREEN_DIR = "/www/adbkit"
local SCREEN     = SCREEN_DIR .. "/screen.png"
local SERIAL     = TASK_DIR .. "/serial"        -- cached selected device serial
local DOWNLOAD   = SCREEN_DIR .. "/downloads"   -- pulled files / recordings
local HISTORY    = TASK_DIR .. "/cmd-history"
local TERM_DIR   = "/tmp/adbkit-term"           -- legacy (kept for cleanup)
local TTY_PID    = "/tmp/adbkit-ttyd.pid"       -- ttyd (adb shell) master pid
local TTY_PORT   = 7682                         -- 7681 is used by luci-app-ttyd
local TTY_SH     = "/etc/adbkit/ttyd-shell.sh"  -- wrapper: adb -s <cached serial> shell
local TTY_BIN    = "/usr/bin/ttyd"
local TTY_TTY    = "/tmp/adbkit-ttyd-tty"   -- pty slave used by our adb shell
local APK_DIR    = TASK_DIR .. "/apk"           -- locally staged apk files for install

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------

local function q(s)
	s = tostring(s or ""):gsub("'", "'\\''")
	return "'" .. s .. "'"
end

-- Run a shell command, capture combined output. The router's busybox has no
-- `timeout` binary, so adb-side timeouts + short commands are used instead.
local function run(cmd)
	local p = io.popen(cmd .. " 2>&1")
	if not p then return "", 1 end
	local out = p:read("*a") or ""
	local ok, _, rc = p:close()
	return out, rc or 0
end

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function json(tbl)
	http.prepare_content("application/json")
	http.write_json(tbl)
end

-- Parse `adb devices` into {serial, state}. Lua patterns have no `|`
-- alternation, so we take two tokens and validate the state against a table.
local function devices()
	local out = run(ADB .. " devices")
	local list = {}
	local valid = { device = true, unauthorized = true, offline = true,
	                recovery = true, sideload = true, no_permissions = true }
	for line in out:gmatch("[^\r\n]+") do
		local serial, state = line:match("^(%S+)%s+(%S+)")
		if serial and state and valid[state] then
			list[#list + 1] = { serial = serial, state = state }
		end
	end
	return list
end

-- The selected device: explicit serial from form, then cached serial if still
-- present, then first authorised device.
local function target()
	local ds = devices()
	local want = trim(http.formvalue("serial"))
	local cached = trim(sys.exec("cat " .. q(SERIAL) .. " 2>/dev/null"))
	local pick = (want ~= "" and want) or cached
	for _, d in ipairs(ds) do
		if d.state == "device" and d.serial == pick then
			sys.call("mkdir -p " .. q(TASK_DIR) .. "; echo " .. q(d.serial) .. " > " .. q(SERIAL))
			return d.serial, ds
		end
	end
	for _, d in ipairs(ds) do
		if d.state == "device" then
			sys.call("mkdir -p " .. q(TASK_DIR) .. "; echo " .. q(d.serial) .. " > " .. q(SERIAL))
			return d.serial, ds
		end
	end
	return nil, ds
end

local function adb_cmd(serial, sub)
	return run(ADB .. (serial and (" -s " .. q(serial)) or "") .. " " .. sub)
end

-- Append a command to history (bounded to 50 lines).
local function add_history(cmd)
	sys.call("mkdir -p " .. q(TASK_DIR))
	local line = os.date("%Y-%m-%d %H:%M:%S") .. " " .. tostring(cmd):gsub("[\r\n]", " ")
	sys.call("echo " .. q(line) .. " >> " .. q(HISTORY))
	sys.call("tail -n 50 " .. q(HISTORY) .. " > " .. q(HISTORY) .. ".tmp 2>/dev/null && mv " .. q(HISTORY) .. ".tmp " .. q(HISTORY) .. " 2>/dev/null")
end

local function file_size(path)
	local st = nixio.fs.stat(path)
	return st and st.size or 0
end

local function is_png(path)
	local f = io.open(path, "rb")
	if not f then return false end
	local head = f:read(8)
	f:close()
	return head == "\137PNG\r\n\26\n"
end

-- ---------------------------------------------------------------------------
-- menu
-- ---------------------------------------------------------------------------
function index()
	entry({ "admin", "network", "adbkit" }, template("adbkit/index"), "ADB Kit", 85)
	-- JSON API routes (each must be registered or requests fall to a 404 HTML page)
	local routes = {
		"devices", "info", "command", "action", "tap", "swipe", "text",
		"screenshot", "result", "task_push", "task_run",
		"usbnet", "usbnet_toggle", "usb_share", "usb_setup",
		"presets", "select", "browse", "pull", "apps", "launch", "uninstall",
		"record", "record_stop", "history", "clear_history", "ping",
		"term_start", "term_poll", "term_send", "term_stop", "term_status", "term_write",
		"install", "install_url",
		"net_connect", "net_disconnect", "net_tcpip", "net_switch", "adb_link",
	}
	for _, name in ipairs(routes) do
		entry({ "admin", "network", "adbkit", name }, call("api_" .. name)).leaf = true
	end
end

-- ---------------------------------------------------------------------------
-- API: device list / selection / status
-- ---------------------------------------------------------------------------
function api_devices()
	local serial, ds = target()
	local any_unauth = false
	for _, d in ipairs(ds) do
		if d.state == "unauthorized" or d.state == "no_permissions" then any_unauth = true end
	end
	json({
		connected    = serial and true or false,
		serial       = serial or "",
		devices      = ds,
		unauthorized = any_unauth,
		adb_version  = trim(adb_cmd(nil, "version")):match("[^\r\n]+") or "",
	})
end

function api_select()
	local serial = trim(http.formvalue("serial"))
	if serial == "" then json({ ok = false, msg = "serial 为空" }); return end
	sys.call("mkdir -p " .. q(TASK_DIR) .. "; echo " .. q(serial) .. " > " .. q(SERIAL))
	json({ ok = true, serial = serial })
end

function api_ping()
	json({ ok = true, t = os.time() })
end

-- ---------------------------------------------------------------------------
-- API: network ADB (adb connect / disconnect, and enable TCP mode on the phone)
-- ---------------------------------------------------------------------------
-- Only allow safe address characters; q() already quotes it, but a whitelist
-- keeps the input from ever becoming a surprising shell word.
local function net_host(raw)
	local h = trim(raw or "")
	if h == "" or #h > 96 then return nil end
	if h:find("[^%w%.%-:%[%]_]") then return nil end
	if not h:find(":") then h = h .. ":5555" end
	return h
end

function api_net_connect()
	local h = net_host(http.formvalue("host"))
	if not h then
		json({ ok = false, msg = "地址不合法（示例 192.168.1.5 或 192.168.1.5:5555）" }); return
	end
	local out = trim(run(ADB .. " connect " .. q(h)))
	local lower = out:lower()
	local ok = (lower:find("connected to", 1, true) ~= nil)
	         or (lower:find("already connected", 1, true) ~= nil)
	add_history("[net] connect " .. h)
	json({ ok = ok, host = h, out = out,
	       msg = ok and ("已连接 " .. h) or ("连接失败：" .. (out ~= "" and out or "无响应")) })
end

function api_net_disconnect()
	local raw = trim(http.formvalue("host") or "")
	local h = raw ~= "" and net_host(raw) or nil
	local out
	if h then out = trim(run(ADB .. " disconnect " .. q(h)))
	else      out = trim(run(ADB .. " disconnect")) end
	add_history("[net] disconnect " .. (h or "all"))
	json({ ok = true, host = h or "", out = out,
	       msg = "已断开" .. (h and (" " .. h) or "全部网络设备") })
end

-- Tell the attached USB device to listen on TCP/IP so it can be reached over
-- the network. adbd restarts and the USB link drops for a few seconds; grab the
-- phone's IP first, then let the caller use net_connect with that address.
function api_net_tcpip()
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备" }); return end
	local ip = trim(adb_cmd(s, "shell ip -f inet addr show wlan0 2>/dev/null | awk '/inet /{print $2}' | head -1")):match("([%d%.]+)") or ""
	if ip == "" then
		ip = trim(adb_cmd(s, "shell ip -f inet addr show ncm0 2>/dev/null | awk '/inet /{print $2}' | head -1")):match("([%d%.]+)") or ""
	end
	local port = math.floor(tonumber(http.formvalue("port") or 5555))
	if port < 1024 or port > 65535 then port = 5555 end
	local out = adb_cmd(s, "tcpip " .. port)
	add_history("[net] tcpip " .. port .. " on " .. s)
	json({ ok = true, serial = s, ip = ip, port = port, out = out,
	       msg = ip ~= "" and ("已让手机在 " .. ip .. ":" .. port .. " 监听；USB adb 会短暂中断，稍后把 " .. ip .. ":" .. port .. " 填入「连接」")
	                      or ("已下发 tcpip " .. port .. "；请在手机查看 IP 后填入「连接」") })
end

-- ---------------------------------------------------------------------------
-- API: ADB link control (manual disconnect / reconnect) and one-click switch
-- ---------------------------------------------------------------------------
-- IMPORTANT: never use `adb kill-server` here. On many phones restarting the
-- adb server presents the USB-debug authorisation prompt again; the router
-- cannot click it, so the device stays `unauthorized` until a human touches
-- the phone. `disconnect` therefore only drops TCP/IP (network) links via
-- `adb disconnect` — USB is a physical link the router cannot sever. The UI
-- explains this clearly instead of offering a button that locks us out.
function api_adb_link()
	local action = trim(http.formvalue("action") or "status")
	local serial, ds = target()
	if action == "disconnect" then
		local out = trim(run(ADB .. " disconnect"))
		add_history("[adb] disconnect")
		local net = 0
		for _, d in ipairs(ds) do if d.serial:find(":", 1, true) then net = net + 1 end end
		json({ ok = true, action = action, out = out, usb = serial and serial:find(":", 1, true) == nil,
		       msg = "已断开所有网络 ADB 连接。USB 为物理连接，请在手机端关闭 USB 调试或拔线才能断开。" })
		return
	elseif action == "reconnect" then
		-- Re-enumerate; if a cached network serial exists, try to reconnect it.
		local cached = trim(sys.exec("cat " .. q(SERIAL) .. " 2>/dev/null"))
		local out = ""
		if cached:find(":", 1, true) then out = trim(run(ADB .. " connect " .. q(cached))) end
		local s2, ds2 = target()
		add_history("[adb] reconnect")
		json({ ok = true, action = action, out = out, serial = s2 or "", count = #ds2,
		       msg = s2 and ("已连接 " .. s2) or "未发现已授权设备，请在手机确认 USB 调试授权" })
		return
	end
	-- status
	json({ ok = true, action = "status", serial = serial or "", count = #ds,
	       devices = ds })
end

-- One-click: take the current USB device, read its IP, enable TCP mode (adbd
-- restarts), then connect to it over the network and select that serial so all
-- later API calls and the ttyd terminal follow the network device.
function api_net_switch()
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备，无法切换" }); return end
	if s:find(":", 1, true) then
		json({ ok = true, already = true, serial = s,
		       msg = "当前已是网络 ADB 模式：" .. s }); return
	end
	local ip = ""
	for _, ifname in ipairs({ "wlan0", "ncm0", "rndis0", "eth0" }) do
		ip = trim(adb_cmd(s, "shell ip -f inet addr show " .. ifname ..
		                  " 2>/dev/null | awk '/inet /{print $2}' | head -1")):match("([%d%.]+)") or ""
		if ip ~= "" then break end
	end
	if ip == "" then
		json({ ok = false, msg = "未读到手机 IP：请确认手机已连 Wi-Fi 或已开启 USB 网络共享" }); return
	end
	local port = math.floor(tonumber(http.formvalue("port") or 5555))
	if port < 1024 or port > 65535 then port = 5555 end
	local tcpout = adb_cmd(s, "tcpip " .. port)
	add_history("[net] switch tcpip " .. port .. " on " .. s)
	-- adbd restarts on tcpip; give it a moment, then connect. Retry a few times
	-- because the first connect right after restart often races the listener.
	sys.call("sleep 2")
	local host = ip .. ":" .. port
	local conn = ""
	for _ = 1, 4 do
		conn = trim(run(ADB .. " connect " .. q(host)))
		local l = conn:lower()
		if l:find("connected to", 1, true) or l:find("already connected", 1, true) then break end
		sys.call("sleep 1")
	end
	local l = conn:lower()
	local ok = l:find("connected to", 1, true) ~= nil or l:find("already connected", 1, true) ~= nil
	if ok then
		sys.call("mkdir -p " .. q(TASK_DIR) .. "; echo " .. q(host) .. " > " .. q(SERIAL))
		add_history("[net] switched to " .. host)
	end
	json({ ok = ok, ip = ip, port = port, host = host, serial = ok and host or s,
	       out = (tcpout or "") .. "\n" .. conn,
	       msg = ok and ("已切换到网络 ADB " .. host .. "，后续操作走网络，可拔掉 USB 线")
	                 or ("手机已开启 TCP 监听，但自动连接失败：" .. (conn ~= "" and conn or "无响应")
	                     .. "；可稍后手动点「连接」") })
end

function api_info()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local function prop(p) return trim(adb_cmd(s, "shell getprop " .. p)) end
	local sdk  = prop("ro.build.version.sdk")
	local rel  = prop("ro.build.version.release")
	local model = prop("ro.product.model")
	local bat  = trim(adb_cmd(s, "shell dumpsys battery 2>/dev/null | grep -i '^  level:' | head -1"):match("(%d+)") or "")
	local res  = trim(adb_cmd(s, "shell wm size"):match("(%d+x%d+)") or "")
	local ip   = trim(adb_cmd(s, "shell ip -f inet addr show wlan0 2>/dev/null | awk '/inet /{print $2}' | head -1"):match("([0-9%.]+)") or "")
	json({ ok = true, model = model, sdk = sdk, release = rel, battery = bat,
	       resolution = res, ip = ip, serial = s })
end

-- API: one-shot command (non-interactive, capped output)
function api_command()
	local s = target()
	if not s then json({ ok = false, out = "没有已授权设备，无法执行命令。" }); return end
	local cmd = http.formvalue("cmd") or ""
	if trim(cmd) == "" then json({ ok = false, out = "命令为空。" }); return end
	if cmd:find("`") or cmd:find("%$%(") then
		json({ ok = false, out = "出于安全考虑，命令中不允许反引号或 $() 替换。" }); return
	end
	add_history(cmd)
	local started = os.time()
	local out = adb_cmd(s, cmd)
	json({ ok = true, serial = s, cmd = cmd, out = out, elapsed = os.time() - started })
end

-- API: one-shot preset actions
function api_action()
	local s = target()
	if not s then json({ ok = false, out = "没有已授权设备。" }); return end
	local act = http.formvalue("act") or ""
	local map = {
		wake      = "shell input keyevent KEYCODE_WAKEUP",
		sleep     = "shell input keyevent KEYCODE_SLEEP",
		home      = "shell input keyevent KEYCODE_HOME",
		back      = "shell input keyevent KEYCODE_BACK",
		recent    = "shell input keyevent KEYCODE_APP_SWITCH",
		menu      = "shell input keyevent KEYCODE_MENU",
		volume_up = "shell input keyevent KEYCODE_VOLUME_UP",
		volume_dn = "shell input keyevent KEYCODE_VOLUME_DOWN",
		battery   = "shell dumpsys battery",
		apps      = "shell pm list packages -3",
		topapp    = "shell dumpsys activity activities 2>/dev/null | grep -m1 -E 'topResumedActivity|mResumedActivity' | grep -v 'Broken pipe'",
		wifi      = "shell dumpsys wifi 2>/dev/null | grep -m1 -E 'SSID|Wi-Fi is' | grep -v 'Broken pipe'",
		mem       = "shell cat /proc/meminfo | head -n 5",
		cpu       = "shell cat /proc/cpuinfo | grep -m1 -E 'Hardware|Processor'",
		ip        = "shell ip -f inet addr 2>/dev/null | grep -v 'Broken pipe'",
		uptime    = "shell uptime",
	}
	local sub = map[act]
	if not sub then json({ ok = false, out = "未知动作: " .. tostring(act) }); return end
	local out = adb_cmd(s, sub)
	json({ ok = true, act = act, out = out })
end

function api_tap()
	local s = target()
	if not s then json({ ok = false, out = "无设备" }); return end
	local x = math.floor(tonumber(http.formvalue("x")) or 0)
	local y = math.floor(tonumber(http.formvalue("y")) or 0)
	local out = adb_cmd(s, "shell input tap " .. x .. " " .. y)
	json({ ok = true, out = out, x = x, y = y })
end

function api_swipe()
	local s = target()
	if not s then json({ ok = false, out = "无设备" }); return end
	local x1 = math.floor(tonumber(http.formvalue("x1")) or 0)
	local y1 = math.floor(tonumber(http.formvalue("y1")) or 0)
	local x2 = math.floor(tonumber(http.formvalue("x2")) or 0)
	local y2 = math.floor(tonumber(http.formvalue("y2")) or 0)
	local dur = math.floor(tonumber(http.formvalue("dur")) or 300)
	if dur < 50 or dur > 5000 then dur = 300 end
	adb_cmd(s, "shell input swipe " .. x1 .. " " .. y1 .. " " .. x2 .. " " .. y2 .. " " .. dur)
	json({ ok = true })
end

function api_text()
	local s = target()
	if not s then json({ ok = false, out = "无设备" }); return end
	local text = tostring(http.formvalue("text") or "")
	text = text:gsub(" ", "%%s"):gsub("'", ""):gsub('"', ""):gsub("[\r\n]", "")
	adb_cmd(s, "shell input text " .. text)
	json({ ok = true })
end

-- ---------------------------------------------------------------------------
-- API: screenshot
--   primary : adb exec-out screencap -p  -> file  (~60ms, ~16fps)
--   fallback: screencap to phone file + adb pull (~500ms)
-- ---------------------------------------------------------------------------
function api_screenshot()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	sys.call("mkdir -p " .. q(SCREEN_DIR))
	local tmp = SCREEN .. ".tmp"
	local method = "exec-out"
	-- Primary: stream PNG bytes straight from adb to a local file.
	-- Do NOT use adb_cmd()/run() here: run() appends "2>&1", which would mix
	-- adb's stderr into the binary PNG stream and corrupt the file header.
	sys.call(ADB .. " -s " .. q(s) .. " exec-out screencap -p > " .. q(tmp) .. " 2>/dev/null")
	if not is_png(tmp) or file_size(tmp) < 1000 then
		-- Fallback for ROMs/adb builds whose exec-out mangles byte streams.
		method = "pull"
		local devtmp = "/sdcard/.adbkit_screen.png"
		adb_cmd(s, "shell screencap -p " .. devtmp)
		adb_cmd(s, "pull " .. devtmp .. " " .. q(tmp))
		adb_cmd(s, "shell rm -f " .. devtmp)
	end
	if is_png(tmp) and file_size(tmp) >= 1000 then
		os.rename(tmp, SCREEN)
		json({ ok = true, url = "/adbkit/screen.png", ts = os.time(),
		       size = file_size(SCREEN), method = method })
	else
		os.remove(tmp)
		json({ ok = false, msg = "截图失败（exec-out 与 pull 均无效），请重试" })
	end
end

function api_result()
	local f = io.open(RESULT, "r")
	local content = f and f:read("*a") or "(暂无结果，插入手机后自动生成)"
	if f then f:close() end
	json({ ok = true, result = content })
end

-- Push the bundled example script to the phone so the insert-task feature
-- works out of the box (no manual adb push needed).
function api_task_push()
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备" }); return end
	local script = uci:get("adbkit", "runner", "phone_script") or "/sdcard/adb-task.sh"
	local src = "/etc/adbkit/adb-task.sh"
	if not nixio.fs.stat(src) then
		json({ ok = false, msg = "路由器缺少示例脚本 " .. src }); return
	end
	local out = adb_cmd(s, "push " .. q(src) .. " " .. q(script))
	local ok = not out:lower():match("error")
	json({ ok = ok, msg = ok and "示例脚本已推送到手机" or "推送失败",
	       out = out, script = script })
end

-- Run the phone-side script on demand and refresh the stored result.
function api_task_run()
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备" }); return end
	local script = uci:get("adbkit", "runner", "phone_script") or "/sdcard/adb-task.sh"
	local out = adb_cmd(s, "shell sh " .. q(script) .. " 2>&1"):gsub("\r", "")
	sys.call("mkdir -p " .. q(TASK_DIR))
	local f = io.open(RESULT, "w")
	if f then f:write(out); f:close() end
	json({ ok = true, result = out, msg = "任务已执行" })
end

-- ---------------------------------------------------------------------------
-- API: interactive web terminal via ttyd (upstream xterm.js)
--   ttyd runs a wrapper that execs `adb -s <cached serial> shell`, so switching
--   the selected device only requires reconnecting the browser tab.
--   Kept term_* route names for backwards compatibility with old bookmarks.
-- ---------------------------------------------------------------------------
local function ttyd_alive()
	local p = io.open(TTY_PID, "r")
	if not p then return false, nil end
	local pid = trim(p:read("*a")); p:close()
	if pid == "" or not tonumber(pid) then return false, nil end
	-- Identity check: the pid must still be OUR ttyd (port 7682 + wrapper).
	-- A recycled pid belonging to luci-app-ttyd (7681) must never be touched.
	local cmd = trim(sys.exec("tr '\\0' ' ' < /proc/" .. q(pid) .. "/cmdline 2>/dev/null"))
	if cmd == "" or not cmd:find("ttyd", 1, true) or
	   not cmd:find("-p " .. TTY_PORT, 1, true) or
	   not cmd:find(TTY_SH, 1, true) then
		return false, nil
	end
	local alive = trim(sys.exec("kill -0 " .. q(pid) .. " 2>/dev/null && echo 1 || echo 0")) == "1"
	return alive, alive and pid or nil
end

local function lan_iface()
	-- @lan is init-script syntax; ttyd -i needs an actual device name.
	local d = trim(sys.exec(". /lib/functions/network.sh; network_get_device d lan 2>/dev/null; echo $d"))
	return d ~= "" and d or "br-lan"
end

local function write_tty_wrapper(serial)
	sys.call("mkdir -p " .. q(TASK_DIR) .. " /etc/adbkit")
	local body = "#!/bin/sh\n" ..
	             "# generated by luci-app-adbkit: interactive adb shell for ttyd\n" ..
	             "TTY=$(readlink /proc/$$/fd/0 2>/dev/null)\n" ..
	             "case \"$TTY\" in /dev/pts/*) echo \"$TTY\" > " .. q(TTY_TTY) .. " ;; esac\n" ..
	             "S=$(cat " .. q(SERIAL) .. " 2>/dev/null)\n" ..
	             "[ -n \"$S\" ] && exec " .. ADB .. " -s \"$S\" shell\n" ..
	             "exec " .. ADB .. " shell\n"
	local f = io.open(TTY_SH, "w")
	if f then f:write(body); f:close(); sys.call("chmod +x " .. q(TTY_SH)) end
end

function api_term_status()
	local alive, pid = ttyd_alive()
	local available = nixio.fs.access(TTY_BIN, "x") or false
	local inf = io.open(SERIAL, "r")
	local serial = inf and trim(inf:read("*a")) or ""
	if inf then inf:close() end
	json({ ok = true, active = alive, pid = pid or "", serial = serial,
	       available = available, port = TTY_PORT })
end

-- Write plugin output into the ttyd terminal so there is no separate
-- output box in the UI. Escape decoding matches term_send's convention.
function api_term_write()
	if not ttyd_alive() then json({ ok = false, msg = "终端未运行" }); return end
	local text = tostring(http.formvalue("text") or "")
	text = text:gsub("\\x(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
	text = text:gsub("\\(%d%d%d)", function(o) return string.char(tonumber(o, 8)) end)
	text = text:gsub("\\n", "\n"):gsub("\\r", "\r"):gsub("\\t", "\t")
	if text == "" then json({ ok = true }); return end
	local f = io.open(TTY_TTY, "r")
	local tty = f and trim(f:read("*a")) or ""
	if f then f:close() end
	if not tty:match("^/dev/pts/%d+$") then
		json({ ok = false, msg = "终端通道未就绪，请重启终端" }); return
	end
	local o = io.open(tty, "w")
	if not o then json({ ok = false, msg = "无法写入终端" }); return end
	o:write(text); o:close()
	json({ ok = true })
end

function api_term_start()
	if not (nixio.fs.access(TTY_BIN, "x") or false) then
		json({ ok = false, msg = "未找到 ttyd，请安装 luci-app-adbkit 依赖 ttyd 后重试" }); return
	end
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备" }); return end
	sys.call("echo " .. q(s) .. " > " .. q(SERIAL))
	write_tty_wrapper(s)
	local alive, pid = ttyd_alive()
	if alive then
		json({ ok = true, already = true, pid = pid, port = TTY_PORT, msg = "网页终端已在运行" }); return
	end
	-- Never silently start a second ttyd on a port someone else already owns.
	local occupied = trim(sys.exec("netstat -ltnp 2>/dev/null | grep ':" .. TTY_PORT .. "' | head -1"))
	if occupied ~= "" and not (pid and occupied:find(pid .. "/", 1, true)) then
		json({ ok = false, msg = "端口 " .. TTY_PORT .. " 已被占用: " .. occupied }); return
	end
	-- Clean up any legacy FIFO session so ports/pids never collide.
	sys.call("rm -f " .. q(TERM_DIR .. "/in") .. " " .. q(TERM_DIR .. "/out") ..
	         " " .. q(TERM_DIR .. "/pid") .. " " .. q(TERM_DIR .. "/holder"))
	-- -s 15: SIGTERM on exit (not SIGHUP) so our adb shell child dies cleanly.
	-- Identity tag in cmdline (TTY_SH) lets ttyd_alive() tell us apart from
	-- luci-app-ttyd on 7681; port 7682 guarantees no socket conflict.
	sys.call("( " .. TTY_BIN .. " -s 15 -p " .. TTY_PORT .. " -i " .. q(lan_iface()) ..
	         " " .. q(TTY_SH) .. " >/tmp/adbkit-ttyd.log 2>&1 & echo $! > " .. q(TTY_PID) .. " )")
	sys.call("sleep 1")
	local alive2, pid2 = ttyd_alive()
	json({ ok = alive2, pid = pid2 or "", port = TTY_PORT, serial = s,
	       msg = alive2 and "网页终端已启动" or "ttyd 启动失败，查看 /tmp/adbkit-ttyd.log" })
end

function api_term_stop()
	local alive, pid = ttyd_alive()
	if alive and pid then sys.call("kill " .. q(pid) .. " 2>/dev/null") end
	sys.call("rm -f " .. q(TTY_PID) .. " " .. q(TTY_TTY))
	json({ ok = true, msg = "网页终端已停止" })
end

-- Legacy routes: kept so any old client still gets a valid JSON response.
function api_term_poll()
	json({ ok = true, active = ttyd_alive(), data = "", off = 0, size = 0, reset = false })
end

function api_term_send()
	json({ ok = false, msg = "终端已切换为 ttyd 网页终端，请直接在终端窗口输入" })
end

-- ---------------------------------------------------------------------------
-- API: USB tethering (phone shares mobile network with router)
-- ---------------------------------------------------------------------------
local function usb_iface()
	return trim(run("ls /sys/class/net 2>/dev/null | grep -E '^usb[0-9]+$' | head -1"))
end

local function has_ncm()
	return trim(run("grep -q '^cdc_ncm' /proc/modules 2>/dev/null && echo 1 || echo 0")) == "1"
end

function api_usbnet()
	local iface = usb_iface()
	local ipaddr, rx, tx, gw, dns = "", "0", "0", "", ""
	if iface ~= "" then
		ipaddr = trim(run("ip -4 addr show dev " .. q(iface) .. " 2>/dev/null | awk '/inet /{print $2}' | head -1"))
		rx = trim(run("cat /sys/class/net/" .. q(iface) .. "/statistics/rx_bytes 2>/dev/null"))
		tx = trim(run("cat /sys/class/net/" .. q(iface) .. "/statistics/tx_bytes 2>/dev/null"))
		gw = trim(run("ip route 2>/dev/null | awk '$1==\"default\" && $4==\"dev\" && $5==\"" .. iface .. "\"{print $3;exit}'"))
		dns = trim(run("grep -m1 '^nameserver' /etc/resolv.conf 2>/dev/null | awk '{print $2}'"))
	end
	-- Query the phone-side USB gadget functions (read-only) so the UI can
	-- show the current mode and avoid redundant re-enumeration.
	local s = target()
	local functions = ""
	if s then
		functions = trim(adb_cmd(s, "shell svc usb getFunctions 2>/dev/null")):match("[^\r\n]+") or ""
	end
	json({
		iface = iface, present = iface ~= "", ip = ipaddr, up = ipaddr ~= "",
		gw = gw, dns = dns, ncm = has_ncm(),
		rx = tonumber(rx) or 0, tx = tonumber(tx) or 0,
		managed = uci:get("adbkit", "usbnet", "enabled") or "1",
		functions = functions,
		hint = "在下方点「一键开启 USB 共享」自动配置手机与路由器；也可手动在手机设置里打开 USB 网络共享（NCM/RNDIS 均可）",
	})
end

-- One-click: tell the phone to enable USB tethering (prefer NCM, fallback RNDIS).
-- The phone will re-enumerate; hotplug picks up usbN and runs auto-setup.
function api_usb_share()
	local s = target()
	if not s then json({ ok = false, msg = "无已授权设备，无法下发 USB 共享命令" }); return end
	local enable = (http.formvalue("enable") ~= "0")
	local mode = trim(http.formvalue("mode") or "")
	if mode ~= "ncm" and mode ~= "rndis" then mode = has_ncm() and "ncm" or "rndis" end
	-- IMPORTANT: always keep `adb` in the function list. Setting only ncm/rndis
	-- (or an empty list = charging) drops adb and we lose the control channel.
	local out
	if enable then
		out = adb_cmd(s, "shell svc usb setFunctions " .. mode .. ",adb")
		uci:set("adbkit", "usbnet", "enabled", "1")
	else
		out = adb_cmd(s, "shell svc usb setFunctions adb")
		uci:set("adbkit", "usbnet", "enabled", "0")
	end
	uci:commit("adbkit")
	json({ ok = true, enable = enable, mode = mode, out = out,
	       msg = enable and ("已下发开启 " .. mode .. "（保留 adb），手机正在重新枚举，请稍候 5~15 秒")
	                     or "已下发关闭 USB 网络共享（回到仅 adb）" })
end

-- One-click: configure the OpenWrt side usbN interface (DHCP + default route
-- + DNS). Shared by the two HTTP entry points below.
local function do_usb_setup(action)
	local iface = usb_iface()
	if iface == "" then
		json({ ok = false, msg = "没有检测到 USB 网卡，请先在手机开启 USB 网络共享" }); return
	end
	if action == "apply" then
		-- Bring the interface up and obtain an address via DHCP.
		run("ip link set " .. q(iface) .. " up 2>/dev/null")
		-- udhcpc runs in the background; sys.call does not append "2>&1" and
		-- does not hold a captured pipe open, so the HTTP request returns at once.
		sys.call("udhcpc -i " .. q(iface) .. " -n -q -s /usr/share/udhcpc/default.script >/dev/null 2>&1 &")
		-- Wait up to ~3s for the lease; reading immediately usually returns "".
		local ip = ""
		for _ = 1, 3 do
			ip = trim(run("ip -4 addr show dev " .. q(iface) .. " 2>/dev/null | awk '/inet /{print $2}' | head -1"))
			if ip ~= "" then break end
			sys.call("sleep 1")
		end
		-- Only add a fallback default route if the router has none yet; never
		-- steal an existing WAN default route. Gateway is the phone (.1 /24).
		local hasdef = trim(run("ip route 2>/dev/null | awk '$1==\"default\"{print 1;exit}'"))
		if ip ~= "" and hasdef ~= "1" then
			local gw = ip:match("^(%d+%.%d+%.%d+)%.") or ""
			if gw ~= "" then run("ip route add default via " .. q(gw .. ".1") .. " dev " .. q(iface) .. " 2>/dev/null") end
		end
		-- Add a DNS server only if resolv.conf has none.
		local dnsn = trim(run("grep -c '^nameserver' /etc/resolv.conf 2>/dev/null"))
		if (dnsn == "" or tonumber(dnsn) == 0) and ip ~= "" then
			local gw = ip:match("^(%d+%.%d+%.%d+)%.") or ""
			if gw ~= "" then run("echo 'nameserver " .. gw .. ".1' >> /etc/resolv.conf") end
		end
		uci:set("adbkit", "usbnet", "enabled", "1")
		uci:commit("adbkit")
		json({ ok = true, iface = iface, ip = ip, action = action,
		       msg = ip ~= "" and ("已配置 " .. iface .. "：地址 " .. ip .. "，路由与 DNS 就绪")
		                      or ("已为 " .. iface .. " 启动 DHCP，请稍候几秒再刷新") })
	else
		run("ip link set " .. q(iface) .. " down 2>/dev/null")
		uci:set("adbkit", "usbnet", "enabled", "0")
		uci:commit("adbkit")
		json({ ok = true, iface = iface, action = action, msg = "已停用 " .. iface })
	end
end

function api_usb_setup()
	do_usb_setup(trim(http.formvalue("action") or "apply"))
end

function api_usbnet_toggle()
	-- Backwards-compatible switch. NOTE: http.formvalue() is a *reader*, it
	-- cannot be used to inject an "action" parameter into another handler.
	do_usb_setup(http.formvalue("enable") == "1" and "apply" or "stop")
end

-- ---------------------------------------------------------------------------
-- API: file browser + pull (from phone to router)
-- ---------------------------------------------------------------------------
function api_browse()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local path = trim(http.formvalue("path") or "/sdcard")
	if path == "" then path = "/sdcard" end
	if not path:match("^/") then path = "/sdcard/" .. path end
	local out = adb_cmd(s, "shell ls -laL " .. q(path) .. "/ 2>/dev/null")
	local entries = {}
	for line in out:gmatch("[^\r\n]+") do
		local first = line:sub(1, 1)
		if first == "d" or first == "-" or first == "l" then
			local name = line:match("%s([^%s]+)%s*$")
			local size = line:match("^%S+%s+%S+%s+%S+%s+%S+%s+(%S+)")
			if name and name ~= "." and name ~= ".." then
				entries[#entries + 1] = { name = name, dir = (first == "d"),
				                          size = size or "", link = (first == "l") }
			end
		end
	end
	json({ ok = true, path = path, entries = entries })
end

function api_pull()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local path = trim(http.formvalue("path") or "")
	local name = trim(http.formvalue("name") or "")
	if path == "" or name == "" then json({ ok = false, msg = "路径或文件名缺失" }); return end
	name = name:gsub("[/\\]", "_")
	sys.call("mkdir -p " .. q(DOWNLOAD))
	local dest = DOWNLOAD .. "/" .. name
	local out = adb_cmd(s, "pull " .. q(path) .. " " .. q(dest))
	json({ ok = file_size(dest) > 0, url = "/adbkit/downloads/" .. name,
	       size = file_size(dest), out = out })
end

function api_apps()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	-- The web UI passes an optional substring filter in `q`.
	local filter = trim(http.formvalue("q") or ""):lower()
	local out = adb_cmd(s, "shell pm list packages -3")
	local apps = {}
	for pkg in out:gmatch("package:([^\r\n]+)") do
		pkg = trim(pkg)
		if filter == "" or pkg:lower():find(filter, 1, true) then
			apps[#apps + 1] = pkg
		end
	end
	json({ ok = true, count = #apps, apps = apps })
end

function api_launch()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local pkg = trim(http.formvalue("pkg") or "")
	if pkg == "" then json({ ok = false, msg = "包名为空" }); return end
	local out = adb_cmd(s, "shell monkey -p " .. q(pkg) .. " -c android.intent.category.LAUNCHER 1")
	json({ ok = true, out = out })
end

function api_uninstall()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local pkg = trim(http.formvalue("pkg") or "")
	if pkg == "" then json({ ok = false, msg = "包名为空" }); return end
	local out = adb_cmd(s, "shell pm uninstall " .. q(pkg))
	json({ ok = true, out = out })
end

-- Install an APK already present on the phone (e.g. pulled/ downloaded there).
-- `adb install -r` pushes the local path to the device and installs it.
function api_install()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local path = trim(http.formvalue("path") or "")
	if path == "" then json({ ok = false, msg = "请填写 APK 路径" }); return end
	if not path:match("%.apk$") then json({ ok = false, msg = "路径需以 .apk 结尾" }); return end
	local out = adb_cmd(s, "install -r " .. q(path))
	local ok = out:lower():find("success") ~= nil
	json({ ok = ok, out = out, msg = ok and "安装成功" or "安装失败", path = path })
end

-- Download an APK URL on the router, then push+install it to the phone.
function api_install_url()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local url = trim(http.formvalue("url") or "")
	if not url:match("^https?://") then json({ ok = false, msg = "请输入 http(s) 下载链接" }); return end
	sys.call("mkdir -p " .. q(APK_DIR))
	local dest = APK_DIR .. "/dl.apk"
	-- BusyBox wget; drop stderr so a failure cannot be mistaken for APK bytes.
	sys.call("rm -f " .. q(dest))
	sys.call("wget -q -O " .. q(dest) .. " " .. q(url) .. " 2>/dev/null")
	if file_size(dest) < 1024 then
		os.remove(dest)
		json({ ok = false, msg = "下载失败或文件过小，请检查链接" }); return
	end
	local out = adb_cmd(s, "install -r " .. q(dest))
	local ok = out:lower():find("success") ~= nil
	os.remove(dest)
	json({ ok = ok, out = out, msg = ok and "安装成功" or "安装失败" })
end

function api_record()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	local secs = math.floor(tonumber(http.formvalue("secs") or 5))
	if secs < 1 or secs > 180 then secs = 5 end
	-- Run screenrecord with a hard time limit so it exits on its own.
	adb_cmd(s, "shell rm -f /sdcard/.adbkit_rec.mp4")
	sys.call("( " .. ADB .. " -s " .. q(s) .. " shell screenrecord --time-limit " .. secs ..
	         " /sdcard/.adbkit_rec.mp4 >/dev/null 2>&1 & )")
	json({ ok = true, secs = secs, msg = "开始录制 " .. secs .. " 秒，稍后点「取回录像」" })
end

function api_record_stop()
	local s = target()
	if not s then json({ ok = false, msg = "无设备" }); return end
	sys.call("mkdir -p " .. q(DOWNLOAD))
	local dest = DOWNLOAD .. "/recording.mp4"
	adb_cmd(s, "pull /sdcard/.adbkit_rec.mp4 " .. q(dest))
	adb_cmd(s, "shell rm -f /sdcard/.adbkit_rec.mp4")
	local sz = file_size(dest)
	if sz < 1000 then json({ ok = false, msg = "未找到录像文件（确认屏幕已解锁且录制完成）" }); return end
	json({ ok = true, url = "/adbkit/downloads/recording.mp4", size = sz })
end

function api_history()
	local f = io.open(HISTORY, "r")
	local lines = {}
	if f then
		for line in f:lines() do lines[#lines + 1] = line end
		f:close()
	end
	json({ ok = true, history = lines })
end

function api_clear_history()
	sys.call("rm -f " .. q(HISTORY))
	json({ ok = true })
end

function api_presets()
	json({ ok = true, info = {
		{ id = "battery", name = "电量状态" }, { id = "apps", name = "已装应用" },
		{ id = "topapp", name = "当前应用" }, { id = "wifi", name = "Wi-Fi 信息" },
		{ id = "mem", name = "内存信息" }, { id = "cpu", name = "CPU 信息" },
		{ id = "ip", name = "网络地址" }, { id = "uptime", name = "运行时长" },
	} })
end
