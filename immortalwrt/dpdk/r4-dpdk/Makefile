include $(TOPDIR)/rules.mk
PKG_NAME:=r4-dpdk
PKG_VERSION:=24.11.8
PKG_RELEASE:=5
PKG_SOURCE:=dpdk-$(PKG_VERSION).tar.xz
PKG_SOURCE_URL:=https://fast.dpdk.org/rel/
PKG_HASH:=f3dbfac841b2db8e53a97d68a5e14ebc943327a955f0afb97f8c14f544fbc4aa
PKG_BUILD_DIR:=$(BUILD_DIR)/dpdk-stable-$(PKG_VERSION)
PKG_BUILD_PARALLEL:=1
PKG_LICENSE:=BSD-3-Clause
PKG_FILE_DEPENDS:=$(CURDIR)/app

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/meson.mk

define Package/r4-dpdk
  SECTION:=net
  CATEGORY:=Network
  TITLE:=BPI-R4 DPDK interface monitoring and isolated forwarding
  DEPENDS:=@aarch64 +libpthread +librt
endef

define Build/Prepare
	$(call Build/Prepare/Default)
	mkdir -p $(PKG_BUILD_DIR)/app/r4
	$(CP) ./app/* $(PKG_BUILD_DIR)/app/r4/
	sed -i "/^apps = \[/a\        'r4'," $(PKG_BUILD_DIR)/app/meson.build
endef

MESON_ARGS+= -Ddefault_library=static -Denable_libs=ethdev \
	-Denable_drivers=bus/vdev,mempool/ring,net/af_packet \
	-Denable_apps=r4 -Dtests=false -Dmax_numa_nodes=1 -Dmax_lcores=8
TARGET_CFLAGS += -D_GNU_SOURCE

define Build/Configure
	$(call Meson/CreateNativeFile,$(PKG_BUILD_DIR)/openwrt-native.txt)
	$(call Meson/CreateCrossFile,$(PKG_BUILD_DIR)/openwrt-cross.txt)
	echo "platform = 'generic'" >> $(PKG_BUILD_DIR)/openwrt-cross.txt
	$(call Meson,setup --buildtype plain --native-file $(PKG_BUILD_DIR)/openwrt-native.txt \
		--cross-file $(PKG_BUILD_DIR)/openwrt-cross.txt $(MESON_ARGS) \
		$(MESON_BUILD_DIR) $(PKG_BUILD_DIR),$(MESON_VARS))
endef

define Build/Compile
	$(call Build/Compile/Meson,app/dpdk-r4)
endef

define Build/Install
endef

define Package/r4-dpdk/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) $(MESON_BUILD_DIR)/app/dpdk-r4 $(1)/usr/sbin/
endef
$(eval $(call BuildPackage,r4-dpdk))
