#!/usr/bin/env python3
"""把项目文件热部署到 R3G 路由器用于真机验证（不走编译）。

用法: python scripts/deploy-test.py
"""
import os, paramiko, sys

HOST = os.environ.get("ADBKIT_HOST", "192.168.100.1")
PORT = int(os.environ.get("ADBKIT_SSH_PORT", "22"))
USER = os.environ.get("ADBKIT_USER", "root")
PWD  = os.environ.get("ADBKIT_PASSWORD")
if not PWD:
    sys.exit("请先设置环境变量 ADBKIT_PASSWORD（路由器 root 密码）")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FILES = [
    ("luasrc/controller/adbkit.lua", "/usr/lib/lua/luci/controller/adbkit.lua"),
    ("luasrc/view/adbkit/index.htm", "/usr/lib/lua/luci/view/adbkit/index.htm"),
    ("root/etc/config/adbkit", "/etc/config/adbkit"),
    ("root/etc/hotplug.d/usb/30-adb-runner", "/etc/hotplug.d/usb/30-adb-runner"),
    ("root/etc/uci-defaults/99-adbkit", "/etc/uci-defaults/99-adbkit"),
    ("root/etc/adbkit/adb-task.sh", "/etc/adbkit/adb-task.sh"),
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, port=PORT, username=USER, password=PWD, timeout=15,
          allow_agent=False, look_for_keys=False)
print("已连接", HOST)
for rel, remote in FILES:
    data = open(os.path.join(ROOT, rel), "rb").read().replace(b"\r\n", b"\n")
    parent = os.path.dirname(remote)
    c.exec_command("mkdir -p '%s'" % parent)[1].channel.recv_exit_status()
    chan = c.get_transport().open_session()
    chan.exec_command("cat > '%s' && chmod 644 '%s'" % (remote, remote))
    chan.sendall(data); chan.shutdown_write(); chan.recv_exit_status()
    print("  ->", remote)
for r in ["/etc/hotplug.d/usb/30-adb-runner", "/etc/uci-defaults/99-adbkit", "/etc/adbkit/adb-task.sh"]:
    c.exec_command("chmod +x '%s'" % r)[1].channel.recv_exit_status()
c.exec_command("mkdir -p /etc/adb-task /www/adbkit /www/adbkit/downloads; rm -f /tmp/luci-indexcache*; /etc/init.d/uhttpd restart >/dev/null 2>&1")
print("部署完成，uhttpd 已重启")
c.close()
