include $(TOPDIR)/rules.mk
include $(INCLUDE_DIR)/kernel.mk

PKG_NAME:=r4-dpdk-uio
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only
PKG_FILE_DEPENDS:=$(CURDIR)/src/
include $(INCLUDE_DIR)/package.mk

define KernelPackage/r4-dpdk-uio
  SUBMENU:=Network Devices
  TITLE:=BPI-R4 isolated UIO copy queues (manual load)
  DEPENDS:=@(TARGET_mediatek_filogic||TARGET_mediatek_filogic_a73||TARGET_mediatek_mt7988) @KERNEL_NET_NS
  KCONFIG:=CONFIG_UIO=m
  FILES:=$(LINUX_DIR)/drivers/uio/uio.ko $(PKG_BUILD_DIR)/r4_lab_uio.ko
endef

define Build/Compile
	+$(KERNEL_MAKE) M=$(PKG_BUILD_DIR) modules
endef

$(eval $(call KernelPackage,r4-dpdk-uio))
