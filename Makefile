#
# luci-app-adbkit - ADB phone control panel for OpenWrt / ImmortalWrt
# Standalone project: https://github.com/xinruoyusixian/luci-app-adbkit
# License: MIT
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-adbkit
PKG_VERSION:=2.2.0
PKG_RELEASE:=1

LUCI_TITLE:=ADB Kit (Phone Control, Screen Mirroring, USB Tethering)
LUCI_DEPENDS:=+adb +ttyd +luci-compat
LUCI_PKGARCH:=all

PKG_LICENSE:=MIT
PKG_MAINTAINER:=R3G Builder

include $(TOPDIR)/feeds/luci/luci.mk

define Package/$(PKG_NAME)/conffiles
/etc/config/adbkit
endef

# call BuildPackage - OpenWrt buildroot signature
$(eval $(call BuildPackage,$(PKG_NAME)))
