include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-vynbox
PKG_VERSION:=1.0.4
PKG_RELEASE:=1
PKG_LICENSE:=GPL-3.0-only
PKG_MAINTAINER:=VynBox Project <https://github.com/Lcy040109/VynBox>

LUCI_TITLE:=LuCI support for VynBox Multi-Core Proxy Platform
LUCI_DEPENDS:=+luci-base +ucode +rpcd-mod-ucode
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
