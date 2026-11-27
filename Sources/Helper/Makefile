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

TOOL_NAME = tikvault-helper

tikvault-helper_FILES = main.m ../Shared/TVAppModel.m ../Shared/TVBackupModel.m ../Shared/TVDeviceProfile.m ../Shared/TVKeychainManager.m
tikvault-helper_CFLAGS = -fobjc-arc -ISources/Shared -I../Shared -Wno-deprecated-declarations
tikvault-helper_FRAMEWORKS = Foundation Security
tikvault-helper_LIBRARIES = sqlite3 z
tikvault-helper_CODESIGN_FLAGS = -S../../Entitlements.plist
tikvault-helper_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk
