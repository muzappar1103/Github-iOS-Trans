#
# GHTrans — GitHub iOS 页面翻译插件（仅注入 com.github.stormbreaker.prod）
#
# 目标环境：roothide（RootHide Bootstrap + ElleKit）
# 构建要求：roothide/theos（支持 THEOS_PACKAGE_SCHEME=roothide）
#
#   make clean && make package FINALPACKAGE=1
#
# 如果只想在本机做语法/链接验证（不使用 roothide 打包器）：
#   make clean && make SCHEME=rootless
#

export TARGET = iphone:clang:latest:15.0
export ARCHS = arm64 arm64e
export DEBUG = 0

SCHEME ?= roothide
ifeq ($(SCHEME),roothide)
export THEOS_PACKAGE_SCHEME = roothide
else ifeq ($(SCHEME),rootless)
export THEOS_PACKAGE_SCHEME = rootless
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = GHTrans
GHTrans_FILES = $(wildcard Sources/*.m)
GHTrans_CFLAGS = -fobjc-arc -ISources -Wno-unused-parameter -Wno-deprecated-declarations
GHTrans_FRAMEWORKS = UIKit Foundation Security QuartzCore NaturalLanguage WebKit
GHTrans_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tweak.mk

# 把菠萝品牌图打进 roothide 路径，运行时通过 jbroot() 读取。
after-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/Application Support/GHTrans"$(ECHO_END)
	$(ECHO_NOTHING)cp "$(CURDIR)/Resources/icon.png" "$(THEOS_STAGING_DIR)/Library/Application Support/GHTrans/icon.png"$(ECHO_END)

after-install::
	install.exec "killall -9 GitHub || true"
