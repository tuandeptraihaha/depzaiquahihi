#import "TVBackupController.h"
#import "../Shared/TVConstants.h"
#import "../Shared/TVKeychainManager.h"
#import <spawn.h>
#import <sys/wait.h>
#import <unistd.h>

extern char **environ;

@implementation TVBackupController

+ (nullable NSString *)executablePathNamed:(NSString *)name {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];

    // Works on Rootful (/Applications), Rootless (/var/jb/Applications), and RootHide (.jbroot-*/Applications)
    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    NSString *appsDir = [bundlePath stringByDeletingLastPathComponent];
    NSString *jbRoot = [appsDir stringByDeletingLastPathComponent];
    if (jbRoot.length > 1) {
        [candidates addObject:[jbRoot stringByAppendingPathComponent:[@"usr/libexec" stringByAppendingPathComponent:name]]];
    }

    [candidates addObjectsFromArray:@[
        [@"/var/jb/usr/libexec" stringByAppendingPathComponent:name],
        [@"/usr/libexec" stringByAppendingPathComponent:name],
        [bundlePath stringByAppendingPathComponent:name]
    ]];

    NSArray<NSString *> *bundleItems = [fm contentsOfDirectoryAtPath:kTVBundleContainerRoot error:nil];
    for (NSString *entry in bundleItems) {
        if ([entry hasPrefix:@".jbroot-"]) {
            NSString *rootHideHelper = [[kTVBundleContainerRoot stringByAppendingPathComponent:entry]
                                        stringByAppendingPathComponent:[@"usr/libexec" stringByAppendingPathComponent:name]];
            [candidates addObject:rootHideHelper];
        }
    }

    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

+ (nullable NSString *)helperExecutablePath {
    return [self executablePathNamed:@"tikvault-helper"];
}

+ (nullable NSDictionary *)runToolNamed:(NSString *)toolName arguments:(NSArray<NSString *> *)arguments error:(NSError **)error {
    NSString *helperPath = [self executablePathNamed:toolName];
    if (!helperPath) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:404
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Không tìm thấy %@. Hãy cài đặt lại gói từ Sileo.", toolName]}];
        }
        return nil;
    }

    int stdoutPipe[2];
    int stderrPipe[2];
    if (pipe(stdoutPipe) != 0 || pipe(stderrPipe) != 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:500
                                     userInfo:@{NSLocalizedDescriptionKey: @"Không thể tạo pipe để gọi helper."}];
        }
        return nil;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, stdoutPipe[0]);
    posix_spawn_file_actions_addclose(&actions, stderrPipe[0]);
    posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, stderrPipe[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, stdoutPipe[1]);
    posix_spawn_file_actions_addclose(&actions, stderrPipe[1]);

    NSUInteger argc = arguments.count + 1;
    char **argv = calloc(argc + 1, sizeof(char *));
    argv[0] = strdup(helperPath.UTF8String);
    for (NSUInteger i = 0; i < arguments.count; i++) {
        argv[i + 1] = strdup(arguments[i].UTF8String);
    }
    argv[argc] = NULL;

    pid_t pid = 0;
    int spawnRes = posix_spawn(&pid, helperPath.UTF8String, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(stdoutPipe[1]);
    close(stderrPipe[1]);
    for (NSUInteger i = 0; i < argc; i++) {
        free(argv[i]);
    }
    free(argv);

    if (spawnRes != 0) {
        close(stdoutPipe[0]);
        close(stderrPipe[0]);
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:spawnRes
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Lỗi khởi chạy %@ (%d): %s", toolName, spawnRes, strerror(spawnRes)]}];
        }
        return nil;
    }

    NSMutableData *outData = [NSMutableData data];
    NSMutableData *errData = [NSMutableData data];
    char buf[4096];
    ssize_t n;
    while ((n = read(stdoutPipe[0], buf, sizeof(buf))) > 0) {
        [outData appendBytes:buf length:(NSUInteger)n];
    }
    while ((n = read(stderrPipe[0], buf, sizeof(buf))) > 0) {
        [errData appendBytes:buf length:(NSUInteger)n];
    }
    close(stdoutPipe[0]);
    close(stderrPipe[0]);

    int status = 0;
    waitpid(pid, &status, 0);

    if (outData.length > 0) {
        id json = [NSJSONSerialization JSONObjectWithData:outData options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]]) {
            if (![json[@"ok"] boolValue] && error) {
                NSString *msg = json[@"error"];
                if (msg.length == 0) msg = [NSString stringWithFormat:@"%@ thất bại", toolName];
                *error = [NSError errorWithDomain:@"TikVault" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}];
            }
            return json;
        }
    }

    if (error) {
        NSString *errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
        NSString *diag = errText.length > 0
            ? errText
            : (WIFSIGNALED(status)
                ? [NSString stringWithFormat:@"%@ bị tín hiệu %d", toolName, WTERMSIG(status)]
                : [NSString stringWithFormat:@"%@ không trả về JSON (rc=%d)", toolName, WEXITSTATUS(status)]);
        *error = [NSError errorWithDomain:@"TikVault"
                                     code:-1
                                 userInfo:@{NSLocalizedDescriptionKey: diag}];
    }
    return nil;
}

+ (nullable NSDictionary *)runHelperWithArguments:(NSArray<NSString *> *)arguments error:(NSError **)error {
    return [self runToolNamed:@"tikvault-helper" arguments:arguments error:error];
}

+ (nullable NSDictionary *)runKeychainCommand:(NSString *)command kcRequest:(id)kcRequest error:(NSError **)error {
    if (![kcRequest isKindOfClass:[NSDictionary class]]) {
        return @{@"ok": @YES, @"count": @0};
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:kcRequest options:0 error:error];
    if (!json) return nil;
    NSString *b64 = [json base64EncodedStringWithOptions:0];
    return [self runToolNamed:@"tikvault-kc" arguments:@[command, b64] error:error];
}

+ (unsigned long long)directorySizeAtPath:(NSString *)dirPath {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:dirPath];
    unsigned long long total = 0;
    NSString *file;
    while ((file = [enumerator nextObject])) {
        NSDictionary *attrs = [enumerator fileAttributes];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [attrs fileSize];
        }
    }
    return total;
}

+ (NSArray<NSString *> *)discoverKeychainGroupsForApp:(TVAppModel *)app {
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:@"keychain-groups", app.bundleIdentifier ?: @"", nil];
    for (TVAppGroupInfo *g in app.appGroups) {
        if (g.groupIdentifier.length > 0) {
            [args addObject:g.groupIdentifier];
        }
    }
    NSDictionary *res = [self runHelperWithArguments:args error:nil];
    if ([res[@"ok"] boolValue] && [res[@"groups"] isKindOfClass:[NSArray class]]) {
        return res[@"groups"];
    }
    return @[];
}

+ (NSArray<TVBackupModel *> *)listBackupsForBundleID:(nullable NSString *)bundleIdentifier {
    NSDictionary *res = [self runHelperWithArguments:@[@"list-backups", bundleIdentifier ?: @""] error:nil];
    if ([res[@"ok"] boolValue] && [res[@"backups"] isKindOfClass:[NSArray class]]) {
        NSMutableArray<TVBackupModel *> *list = [NSMutableArray array];
        for (NSDictionary *bd in res[@"backups"]) {
            NSString *bid = bd[@"backupID"] ?: @"";
            TVBackupModel *m = [TVBackupModel fromDictionary:bd directoryPath:[kTVBackupsRootDir stringByAppendingPathComponent:bid]];
            if (m) [list addObject:m];
        }
        return list;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:kTVBackupsRootDir]) {
        return @[];
    }
    NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:kTVBackupsRootDir error:nil];
    NSMutableArray<TVBackupModel *> *result = [NSMutableArray array];

    for (NSString *dirName in dirs) {
        if ([dirName hasPrefix:@"."]) continue;
        NSString *fullDir = [kTVBackupsRootDir stringByAppendingPathComponent:dirName];
        NSString *manifestPath = [fullDir stringByAppendingPathComponent:kTVBackupManifestFile];
        NSData *data = [NSData dataWithContentsOfFile:manifestPath];
        if (!data) continue;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        TVBackupModel *model = [TVBackupModel fromDictionary:json directoryPath:fullDir];
        if (!model) continue;

        if (bundleIdentifier.length == 0 || [model.bundleIdentifier isEqualToString:bundleIdentifier]) {
            if (model.sizeBytes == 0) {
                model.sizeBytes = [self directorySizeAtPath:fullDir];
            }
            [result addObject:model];
        }
    }

    [result sortUsingComparator:^NSComparisonResult(TVBackupModel *a, TVBackupModel *b) {
        if (a.createdTimestamp > b.createdTimestamp) return NSOrderedAscending;
        if (a.createdTimestamp < b.createdTimestamp) return NSOrderedDescending;
        return [a.profileName localizedCaseInsensitiveCompare:b.profileName];
    }];

    return result;
}

+ (nullable TVBackupModel *)createBackupForApp:(TVAppModel *)app
                                   profileName:(NSString *)profileName
                                 includeCaches:(BOOL)includeCaches
                                         error:(NSError **)error {
    if (app.dataContainerPath.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:10
                                     userInfo:@{NSLocalizedDescriptionKey: @"App chưa có Data Container. Hãy mở TikTok ít nhất 1 lần trước khi backup."}];
        }
        return nil;
    }

    NSString *trimmedName = [profileName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmedName.length == 0) {
        trimmedName = @"TikTok Profile";
    }

    NSDictionary *res = [self runHelperWithArguments:@[
        @"quick-backup",
        app.bundleIdentifier,
        trimmedName,
        includeCaches ? @"1" : @"0"
    ] error:error];

    if (!res || ![res[@"ok"] boolValue]) {
        return nil;
    }
    NSDictionary *kcRes = [self runKeychainCommand:@"export" kcRequest:res[@"kcRequest"] error:error];
    if (!kcRes || ![kcRes[@"ok"] boolValue]) {
        return nil;
    }
    NSDictionary *bDict = res[@"backup"];
    if ([bDict isKindOfClass:[NSDictionary class]]) {
        NSString *bid = bDict[@"backupID"] ?: @"";
        TVBackupModel *model = [TVBackupModel fromDictionary:bDict directoryPath:[kTVBackupsRootDir stringByAppendingPathComponent:bid]];
        if (model && [kcRes[@"count"] respondsToSelector:@selector(integerValue)]) {
            model.keychainItemCount = [kcRes[@"count"] integerValue];
        }
        return model;
    }
    return nil;
}

+ (void)saveSelectedBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:kTVBackupsRootDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"bundleIdentifier": bundleID} options:0 error:nil];
    [data writeToFile:kTVSelectedBundlePrefFile atomically:YES];
}

+ (nullable NSString *)loadSelectedBundleID {
    NSData *data = [NSData dataWithContentsOfFile:kTVSelectedBundlePrefFile];
    if (!data) return nil;
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *bid = dict[@"bundleIdentifier"];
    return ([bid isKindOfClass:[NSString class]] && bid.length > 0) ? bid : nil;
}

+ (nullable TVDeviceProfile *)deviceProfileForApp:(TVAppModel *)app {
    if (app.dataContainerPath.length == 0) return nil;
    NSDictionary *res = [self runHelperWithArguments:@[@"get-device", app.dataContainerPath] error:nil];
    if ([res[@"ok"] boolValue] && [res[@"profile"] isKindOfClass:[NSDictionary class]]) {
        return [TVDeviceProfile fromDictionary:res[@"profile"]];
    }
    return nil;
}

+ (TVDeviceProfile *)generateUniqueDeviceAvoidingMachine:(nullable NSString *)prevMachine {
    NSArray<NSString *> *args = prevMachine.length > 0 ? @[@"unique-device", prevMachine] : @[@"unique-device"];
    NSDictionary *res = [self runHelperWithArguments:args error:nil];
    if ([res[@"ok"] boolValue] && [res[@"profile"] isKindOfClass:[NSDictionary class]]) {
        TVDeviceProfile *prof = [TVDeviceProfile fromDictionary:res[@"profile"]];
        if (prof) return prof;
    }
    NSArray<TVBackupModel *> *backups = [self listBackupsForBundleID:nil];
    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    for (TVBackupModel *b in backups) {
        if (b.deviceProfile) {
            [records addObject:[b.deviceProfile toDictionary]];
        }
    }
    return [TVDeviceProfile uniqueRandomProfileAvoidingRecords:records previousMachine:prevMachine];
}

+ (BOOL)applyDeviceProfile:(TVDeviceProfile *)profile toApp:(TVAppModel *)app error:(NSError **)error {
    if (app.dataContainerPath.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:13
                                     userInfo:@{NSLocalizedDescriptionKey: @"App chưa có Data Container. Hãy mở TikTok 1 lần trước khi đổi thiết bị."}];
        }
        return NO;
    }
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:[profile toDictionary] options:NSJSONWritingPrettyPrinted error:error];
    if (!jsonData) return NO;
    NSString *b64 = [jsonData base64EncodedStringWithOptions:0];
    NSDictionary *res = [self runHelperWithArguments:@[@"set-device", app.dataContainerPath, app.bundlePath ?: @"", b64, @"1"] error:error];
    if (!res || ![res[@"ok"] boolValue]) return NO;
    NSError *kcErr = nil;
    NSDictionary *kcRes = [self runKeychainCommand:@"wipe" kcRequest:res[@"kcRequest"] error:&kcErr];
    NSDictionary *dbRes = nil;
    if ([res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
        NSData *kcData = [NSJSONSerialization dataWithJSONObject:res[@"kcRequest"] options:0 error:nil];
        if (kcData) {
            dbRes = [self runHelperWithArguments:@[@"wipe-kc-db", [kcData base64EncodedStringWithOptions:0]] error:nil];
        }
    }
    if (kcRes && [kcRes[@"ok"] boolValue]) return YES;
    if (dbRes && [dbRes[@"ok"] boolValue]) return YES;
    if (error && kcErr) *error = kcErr;
    return NO;
}

+ (BOOL)clearDeviceProfileForApp:(TVAppModel *)app error:(NSError **)error {
    if (app.dataContainerPath.length == 0) return YES;
    NSDictionary *res = [self runHelperWithArguments:@[@"clear-device", app.dataContainerPath, app.bundlePath ?: @""] error:error];
    return [res[@"ok"] boolValue];
}

+ (BOOL)restoreBackup:(TVBackupModel *)backup
                toApp:(TVAppModel *)app
                error:(NSError **)error {
    if (app.dataContainerPath.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:11
                                     userInfo:@{NSLocalizedDescriptionKey: @"App chưa có Data Container. Hãy mở TikTok 1 lần rồi thử Restore lại."}];
        }
        return NO;
    }

    NSDictionary *res = [self runHelperWithArguments:@[
        @"quick-restore",
        backup.backupID,
        app.bundleIdentifier ?: @""
    ] error:error];
    if (!res || ![res[@"ok"] boolValue]) return NO;
    NSDictionary *kcRes = [self runKeychainCommand:@"restore" kcRequest:res[@"kcRequest"] error:error];
    return kcRes && [kcRes[@"ok"] boolValue];
}

+ (BOOL)wipeAppData:(TVAppModel *)app error:(NSError **)error {
    if (app.dataContainerPath.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault"
                                         code:12
                                     userInfo:@{NSLocalizedDescriptionKey: @"App chưa có Data Container để xóa."}];
        }
        return NO;
    }

    NSDictionary *res = [self runHelperWithArguments:@[@"quick-wipe", app.bundleIdentifier ?: @""] error:error];
    if (!res || ![res[@"ok"] boolValue]) return NO;
    NSError *kcErr = nil;
    NSDictionary *kcRes = [self runKeychainCommand:@"wipe" kcRequest:res[@"kcRequest"] error:&kcErr];
    NSDictionary *dbRes = nil;
    if ([res[@"kcRequest"] isKindOfClass:[NSDictionary class]]) {
        NSData *kcData = [NSJSONSerialization dataWithJSONObject:res[@"kcRequest"] options:0 error:nil];
        if (kcData) {
            dbRes = [self runHelperWithArguments:@[@"wipe-kc-db", [kcData base64EncodedStringWithOptions:0]] error:nil];
        }
    }
    if (kcRes && [kcRes[@"ok"] boolValue]) return YES;
    if (dbRes && [dbRes[@"ok"] boolValue]) return YES;
    if (error && kcErr) *error = kcErr;
    return NO;
}

+ (BOOL)clearSafariData:(NSError **)error {
    NSDictionary *res = [self runHelperWithArguments:@[@"clear-safari"] error:error];
    return [res[@"ok"] boolValue];
}

+ (BOOL)deleteBackup:(TVBackupModel *)backup error:(NSError **)error {
    if (backup.directoryPath.length == 0) return NO;
    return [[NSFileManager defaultManager] removeItemAtPath:backup.directoryPath error:error];
}

+ (BOOL)renameBackup:(TVBackupModel *)backup newName:(NSString *)newName error:(NSError **)error {
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return NO;

    backup.profileName = trimmed;
    NSData *manifestData = [NSJSONSerialization dataWithJSONObject:[backup toDictionary]
                                                           options:NSJSONWritingPrettyPrinted
                                                             error:error];
    if (!manifestData) return NO;
    NSString *manifestPath = [backup.directoryPath stringByAppendingPathComponent:kTVBackupManifestFile];
    return [manifestData writeToFile:manifestPath options:NSDataWritingAtomic error:error];
}

+ (nullable NSURL *)exportBackupToShareableFile:(TVBackupModel *)backup error:(NSError **)error {
    NSString *safeName = [[backup.profileName componentsSeparatedByCharactersInSet:
                           [[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@"_"];
    if (safeName.length == 0) safeName = backup.backupID;

    NSString *fileName = [NSString stringWithFormat:@"%@_%@.%@", safeName, [backup.backupID substringToIndex:MIN((NSUInteger)6, backup.backupID.length)], kTVExportFileExtension];
    NSString *outPath = [kTVTempExportDir stringByAppendingPathComponent:fileName];

    NSDictionary *res = [self runHelperWithArguments:@[@"pack", backup.directoryPath, outPath] error:error];
    if (!res || ![res[@"ok"] boolValue]) {
        return nil;
    }
    return [NSURL fileURLWithPath:outPath];
}

+ (nullable TVBackupModel *)importBackupFromFileURL:(NSURL *)fileURL error:(NSError **)error {
    BOOL accessed = [fileURL startAccessingSecurityScopedResource];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *stagingDir = [kTVTempExportDir stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [fm createDirectoryAtPath:stagingDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *localCopy = [stagingDir stringByAppendingPathComponent:@"import.tvbak"];
    NSError *copyErr = nil;
    if (![fm copyItemAtURL:fileURL toURL:[NSURL fileURLWithPath:localCopy] error:&copyErr]) {
        if (accessed) [fileURL stopAccessingSecurityScopedResource];
        if (error) *error = copyErr;
        return nil;
    }
    if (accessed) [fileURL stopAccessingSecurityScopedResource];

    NSString *extractRoot = [stagingDir stringByAppendingPathComponent:@"extracted"];
    NSDictionary *res = [self runHelperWithArguments:@[@"unpack", localCopy, extractRoot] error:error];
    if (!res || ![res[@"ok"] boolValue]) {
        [fm removeItemAtPath:stagingDir error:nil];
        return nil;
    }

    NSArray<NSString *> *subItems = [fm contentsOfDirectoryAtPath:extractRoot error:nil];
    NSString *foundDir = nil;
    for (NSString *sub in subItems) {
        NSString *candidate = [extractRoot stringByAppendingPathComponent:sub];
        if ([fm fileExistsAtPath:[candidate stringByAppendingPathComponent:kTVBackupManifestFile]]) {
            foundDir = candidate;
            break;
        }
    }

    if (!foundDir) {
        [fm removeItemAtPath:stagingDir error:nil];
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault" code:20 userInfo:@{NSLocalizedDescriptionKey: @"File backup không hợp lệ (thiếu manifest.json)."}];
        }
        return nil;
    }

    NSData *mData = [NSData dataWithContentsOfFile:[foundDir stringByAppendingPathComponent:kTVBackupManifestFile]];
    NSDictionary *mDict = mData ? [NSJSONSerialization JSONObjectWithData:mData options:0 error:nil] : nil;
    TVBackupModel *imported = [TVBackupModel fromDictionary:mDict directoryPath:foundDir];
    if (!imported) {
        [fm removeItemAtPath:stagingDir error:nil];
        if (error) {
            *error = [NSError errorWithDomain:@"TikVault" code:21 userInfo:@{NSLocalizedDescriptionKey: @"Không đọc được thông tin manifest trong file backup."}];
        }
        return nil;
    }

    // Assign fresh backupID if collision exists
    NSString *finalID = imported.backupID;
    NSString *destDir = [kTVBackupsRootDir stringByAppendingPathComponent:finalID];
    if ([fm fileExistsAtPath:destDir]) {
        finalID = [[NSUUID UUID] UUIDString];
        imported.backupID = finalID;
        destDir = [kTVBackupsRootDir stringByAppendingPathComponent:finalID];
    }

    [fm createDirectoryAtPath:kTVBackupsRootDir withIntermediateDirectories:YES attributes:nil error:nil];
    if (![fm moveItemAtPath:foundDir toPath:destDir error:error]) {
        [fm removeItemAtPath:stagingDir error:nil];
        return nil;
    }
    imported.directoryPath = destDir;
    NSData *updatedManifest = [NSJSONSerialization dataWithJSONObject:[imported toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    [updatedManifest writeToFile:[destDir stringByAppendingPathComponent:kTVBackupManifestFile] atomically:YES];
    [self runHelperWithArguments:@[@"fix-perms", destDir] error:nil];

    [fm removeItemAtPath:stagingDir error:nil];
    return imported;
}

+ (NSArray<TVChannelModel *> *)loadChannels {
    NSDictionary *res = [self runHelperWithArguments:@[@"get-channels"] error:nil];
    NSMutableArray<TVChannelModel *> *list = [NSMutableArray array];
    if ([res[@"ok"] boolValue] && [res[@"channels"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *d in res[@"channels"]) {
            TVChannelModel *m = [TVChannelModel fromDictionary:d];
            if (m) [list addObject:m];
        }
        return list;
    }
    NSData *data = [NSData dataWithContentsOfFile:kTVChannelsFile];
    NSArray *arr = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([arr isKindOfClass:[NSArray class]]) {
        for (NSDictionary *d in arr) {
            TVChannelModel *m = [TVChannelModel fromDictionary:d];
            if (m) [list addObject:m];
        }
    }
    return list;
}

+ (BOOL)saveChannels:(NSArray<TVChannelModel *> *)channels error:(NSError **)error {
    NSMutableArray<NSDictionary *> *dicts = [NSMutableArray arrayWithCapacity:channels.count];
    for (TVChannelModel *m in channels) {
        [dicts addObject:[m toDictionary]];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:dicts options:0 error:error];
    if (!json) return NO;
    NSString *b64 = [json base64EncodedStringWithOptions:0];
    NSDictionary *res = [self runHelperWithArguments:@[@"save-channels", b64] error:error];
    return res && [res[@"ok"] boolValue];
}

@end
