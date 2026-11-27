ARCHS = arm64 arm64e
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
TARGET = iphone:clang:latest:15.0
else ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
TARGET = iphone:clang:latest:15.0
else
TARGET = iphone:clang:latest:12.0
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TikVaultTweak

TikVaultTweak_FILES = \
	Tweak.xm \
	TVFloatingManager.m \
	../Shared/TVAppModel.m \
	../Shared/TVBackupModel.m \
	../Shared/TVDeviceProfile.m

TikVaultTweak_CFLAGS = -fobjc-arc -I../Shared -ISources/Shared -Wno-deprecated-declarations
TikVaultTweak_FRAMEWORKS = UIKit Foundation AdSupport WebKit CoreTelephony

include $(THEOS_MAKE_PATH)/tweak.mk
