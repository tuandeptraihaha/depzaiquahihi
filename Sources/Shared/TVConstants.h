#import <Foundation/Foundation.h>

#ifndef TVConstants_h
#define TVConstants_h

static NSString *const kTVAppName = @"AT - TEAM MASTER CHANGER IOS";
static NSString *const kTVBundleIdentifier = @"com.tikvault.app";

static NSString *const kTVBackupsRootDir = @"/var/mobile/Documents/TikVaultBackups";
static NSString *const kTVTempExportDir = @"/var/mobile/Documents/TikVaultBackups/.tmp_export";

static NSString *const kTVBundleContainerRoot = @"/var/containers/Bundle/Application";
static NSString *const kTVDataContainerRoot = @"/var/mobile/Containers/Data/Application";
static NSString *const kTVAppGroupContainerRoot = @"/var/mobile/Containers/Shared/AppGroup";
static NSString *const kTVMCMMetadataFile = @".com.apple.mobile_container_manager.metadata.plist";
static NSString *const kTVKeychainDBPath = @"/var/Keychains/keychain-2.db";

static NSString *const kTVBackupManifestFile = @"manifest.json";
static NSString *const kTVBackupDataArchive = @"data.tar.gz";
static NSString *const kTVBackupSafariArchive = @"safari.tar.gz";
static NSString *const kTVBackupAppGroupsDir = @"appgroups";
static NSString *const kTVBackupKeychainFile = @"keychain.plist";
static NSString *const kTVBackupDeviceProfileFile = @"device_profile.json";
static NSString *const kTVContainerDeviceProfileRelPath = @"Library/Preferences/com.tikvault.deviceprofile.json";
static NSString *const kTVGlobalDeviceProfileFile = @"/var/mobile/Documents/TikVaultBackups/.global_deviceprofile.json";
static NSString *const kTVUsedDevicesHistoryFile = @"/var/mobile/Documents/TikVaultBackups/.used_devices.json";
static NSString *const kTVAutoChangePrefFile = @"/var/mobile/Documents/TikVaultBackups/.auto_change.json";
static NSString *const kTVSelectedBundlePrefFile = @"/var/mobile/Documents/TikVaultBackups/.selected_app.json";
static NSString *const kTVChannelsFile = @"/var/mobile/Documents/TikVaultBackups/.channels.json";
static NSString *const kTVExportFileExtension = @"tvbak";

#endif /* TVConstants_h */
