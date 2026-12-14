# SPDX-License-Identifier: GPL-2.0-only
include $(TOPDIR)/rules.mk
PKG_NAME:=luci-app-dpdk
PKG_VERSION:=1.0
PKG_RELEASE:=5
PKG_LICENSE:=GPL-2.0-only
PKG_FILE_DEPENDS:=$(CURDIR)/htdocs $(CURDIR)/root
include $(INCLUDE_DIR)/package.mk

define Package/luci-app-dpdk
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI MTK DPDK
  DEPENDS:=@TARGET_mediatek @aarch64 +luci-base +rpcd +python3-light +r4-dpdk +ip-full
  PKGARCH:=all
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef
define Build/Compile
endef

define Package/luci-app-dpdk/install
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/mtk $(1)/usr/libexec/rpcd $(1)/etc/init.d
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./htdocs/luci-static/resources/view/mtk/dpdk.js $(1)/www/luci-static/resources/view/mtk/
	$(INSTALL_DATA) ./htdocs/luci-static/resources/view/mtk/dpdk.css $(1)/www/luci-static/resources/view/mtk/
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/*.json $(1)/usr/share/luci/menu.d/
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/*.json $(1)/usr/share/rpcd/acl.d/
	$(INSTALL_BIN) ./root/usr/libexec/rpcd/luci.dpdk $(1)/usr/libexec/rpcd/
	$(INSTALL_BIN) ./root/etc/init.d/r4-dpdk $(1)/etc/init.d/
endef

$(eval $(call BuildPackage,luci-app-dpdk))
