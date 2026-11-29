ARCHS = arm64
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e
else ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
TARGET = iphone:clang:latest:15.0
else
TARGET = iphone:clang:latest:12.0
endif

PACKAGE_VERSION = 1.2.1

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = TikVault

TikVault_FILES = \
	Sources/App/main.m \
	Sources/App/AppDelegate.m \
	Sources/App/TVMainViewController.m \
	Sources/App/TVAppPickerViewController.m \
	Sources/App/TVDeviceEditorViewController.m \
	Sources/App/TVChannelsViewController.m \
	Sources/App/TVAppScanner.m \
	Sources/App/TVBackupController.m \
	Sources/Shared/TVAppModel.m \
	Sources/Shared/TVBackupModel.m \
	Sources/Shared/TVDeviceProfile.m \
	Sources/Shared/TVKeychainManager.m \
	Sources/Shared/TVChannelModel.m \
	Sources/Shared/TVMailTMClient.m

TikVault_CFLAGS = -fobjc-arc -ISources/Shared -Wno-deprecated-declarations
TikVault_FRAMEWORKS = UIKit Foundation Security
TikVault_CODESIGN_FLAGS = -SEntitlements.plist
TikVault_RESOURCE_DIRS = Resources

SUBPROJECTS += Sources/Helper Sources/KeychainHelper Sources/Tweak

include $(THEOS_MAKE_PATH)/application.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
