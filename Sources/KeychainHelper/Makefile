ARCHS = arm64
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e
else ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
TARGET = iphone:clang:latest:15.0
else
TARGET = iphone:clang:latest:12.0
endif

include $(THEOS)/makefiles/common.mk

TOOL_NAME = tikvault-kc

tikvault-kc_FILES = main.m ../Shared/TVAppModel.m ../Shared/TVKeychainManager.m
tikvault-kc_CFLAGS = -fobjc-arc -ISources/Shared -I../Shared -Wno-deprecated-declarations
tikvault-kc_FRAMEWORKS = Foundation Security
tikvault-kc_CODESIGN_FLAGS = -S../../Entitlements.plist
tikvault-kc_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
