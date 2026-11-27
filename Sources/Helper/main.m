#import <Foundation/Foundation.h>
#import <spawn.h>
#import <sys/sysctl.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <fts.h>
#import <signal.h>
#import <unistd.h>
#import <sqlite3.h>
#import <mach-o/dyld.h>
#import "../Shared/TVConstants.h"
#import "../Shared/TVAppModel.h"

extern char **environ;

static NSString *detectJBRootPrefix(void) {
    char execBuf[PATH_MAX];
    uint32_t size = sizeof(execBuf);
    if (_NSGetExecutablePath(execBuf, &size) == 0) {
        NSString *execPath = [[NSString stringWithUTF8String:execBuf] stringByResolvingSymlinksInPath];
        NSRange range = [execPath rangeOfString:@"/usr/libexec/"];
        if (range.location != NSNotFound) {
            return [execPath substringToIndex:range.location];
        }
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:@"/var/jb/usr/bin/tar"]) {
        return @"/var/jb";
    }
    NSArray<NSString *> *bundleItems = [fm contentsOfDirectoryAtPath:kTVBundleContainerRoot error:nil];
    for (NSString *entry in bundleItems) {
        if ([entry hasPrefix:@".jbroot-"]) {
            return [kTVBundleContainerRoot stringByAppendingPathComponent:entry];
        }
    }
    return @"";
}

static void printJSON(id obj) {
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:&err];
    if (data) {
        NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        printf("%s\n", str.UTF8String);
    } else {
        fprintf(stderr, "JSON error: %s\n", err.localizedDescription.UTF8String);
    }
}

static NSString *findBinary(NSArray<NSString *> *candidates) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

static NSString *findTarBinary(void) {
    NSString *jbRoot = detectJBRootPrefix();
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (jbRoot.length > 0) {
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"usr/bin/tar"]];
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"bin/tar"]];
    }
    [candidates addObjectsFromArray:@[
        @"/var/jb/usr/bin/tar",
        @"/var/jb/bin/tar",
        @"/usr/bin/tar",
        @"/bin/tar"
    ]];
    return findBinary(candidates);
}

static int runProcess(NSString *execPath, NSArray<NSString *> *args, NSString **stdErrOut) {
    if (!execPath) {
        if (stdErrOut) *stdErrOut = @"Required binary not found";
        return -1;
    }

    int pipefd[2];
    if (pipe(pipefd) != 0) {
        if (stdErrOut) *stdErrOut = @"Failed to create pipe";
        return -1;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, pipefd[0]);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipefd[1]);

    NSUInteger argc = args.count + 1;
    char **argv = calloc(argc + 1, sizeof(char *));
    argv[0] = strdup(execPath.UTF8String);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup(args[i].UTF8String);
    }
    argv[argc] = NULL;

    pid_t pid = 0;
    int spawnRes = posix_spawn(&pid, execPath.UTF8String, &actions, NULL, argv, environ);

    posix_spawn_file_actions_destroy(&actions);
    close(pipefd[1]);
    for (NSUInteger i = 0; i < argc; i++) {
        free(argv[i]);
    }
    free(argv);

    if (spawnRes != 0) {
        close(pipefd[0]);
        if (stdErrOut) *stdErrOut = [NSString stringWithFormat:@"posix_spawn failed (%d): %s", spawnRes, strerror(spawnRes)];
        return spawnRes;
    }

    NSMutableData *errData = [NSMutableData data];
    char buf[4096];
    ssize_t n;
    while ((n = read(pipefd[0], buf, sizeof(buf))) > 0) {
        [errData appendBytes:buf length:(NSUInteger)n];
    }
    close(pipefd[0]);

    int status = 0;
    waitpid(pid, &status, 0);
    if (stdErrOut) {
        *stdErrOut = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
    }
    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    return -1;
}

static void chownRecursive(NSString *rootPath, uid_t uid, gid_t gid) {
    char *paths[] = {(char *)rootPath.fileSystemRepresentation, NULL};
    FTS *fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (!fts) return;

    FTSENT *ent = NULL;
    while ((ent = fts_read(fts)) != NULL) {
        if (ent->fts_info == FTS_DP || ent->fts_info == FTS_DNR || ent->fts_info == FTS_ERR) {
            continue;
        }
        lchown(ent->fts_path, uid, gid);
    }
    fts_close(fts);
}

static NSString *processExecutablePath(pid_t pid) {
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size <= sizeof(int)) {
        return nil;
    }
    char *buf = malloc(size);
    if (!buf) return nil;
    if (sysctl(mib, 3, buf, &size, NULL, 0) != 0) {
        free(buf);
        return nil;
    }
    const char *execPath = buf + sizeof(int);
    NSString *result = nil;
    if (execPath < buf + size && strlen(execPath) > 0) {
        result = [NSString stringWithUTF8String:execPath];
    }
    free(buf);
    return result;
}

static void killProcessesMatchingPrefix(NSString *pathPrefix, NSString *exactCommFallback) {
    if (pathPrefix.length == 0 && exactCommFallback.length == 0) return;

    pid_t selfPid = getpid();
    NSMutableArray<NSNumber *> *targets = [NSMutableArray array];

    // XNU PID_MAX is 99999; probe live PIDs without relying on private kinfo_proc headers
    for (pid_t pid = 2; pid <= 99999; pid++) {
        if (pid == selfPid) continue;
        if (kill(pid, 0) != 0) continue;

        NSString *execPath = processExecutablePath(pid);
        if (execPath.length == 0) continue;

        BOOL match = NO;
        if (pathPrefix.length > 0 && [execPath hasPrefix:pathPrefix]) {
            match = YES;
        } else if (exactCommFallback.length > 0 && [execPath.lastPathComponent isEqualToString:exactCommFallback]) {
            match = YES;
        }
        if (match) {
            [targets addObject:@(pid)];
        }
    }

    for (NSNumber *n in targets) {
        kill(n.intValue, SIGTERM);
    }
    if (targets.count > 0) {
        usleep(250000);
        for (NSNumber *n in targets) {
            if (kill(n.intValue, 0) == 0) {
                kill(n.intValue, SIGKILL);
            }
        }
        usleep(100000);
    }
}

static void refreshPreferencesDaemon(void) {
    NSString *jbRoot = detectJBRootPrefix();
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (jbRoot.length > 0) {
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"usr/bin/killall"]];
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"bin/killall"]];
    }
    [candidates addObjectsFromArray:@[
        @"/var/jb/usr/bin/killall",
        @"/usr/bin/killall",
        @"/bin/killall"
    ]];
    NSString *killallBin = findBinary(candidates);
    if (killallBin) {
        NSString *errOut = nil;
        runProcess(killallBin, @[@"-u", @"mobile", @"-9", @"cfprefsd"], &errOut);
    } else {
        killProcessesMatchingPrefix(nil, @"cfprefsd");
    }
}

static NSDictionary *extractEmbeddedEntitlementsFromExecutable(NSString *execPath) {
    if (execPath.length == 0) return nil;
    NSData *data = [NSData dataWithContentsOfFile:execPath options:NSDataReadingMappedIfSafe error:nil];
    if (!data || data.length < 16) return nil;

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    // Search for CS_MAGIC_EMBEDDED_ENTITLEMENTS (0xfade7171) in code signature blob
    const uint8_t magic[4] = {0xfa, 0xde, 0x71, 0x71};
    for (NSUInteger i = 0; i + 16 < len; i++) {
        if (bytes[i] == magic[0] && bytes[i + 1] == magic[1] && bytes[i + 2] == magic[2] && bytes[i + 3] == magic[3]) {
            uint32_t blobLen = ((uint32_t)bytes[i + 4] << 24) |
                               ((uint32_t)bytes[i + 5] << 16) |
                               ((uint32_t)bytes[i + 6] << 8) |
                               ((uint32_t)bytes[i + 7]);
            if (blobLen > 16 && blobLen < 512 * 1024 && i + blobLen <= len) {
                NSData *plistData = [NSData dataWithBytes:(bytes + i + 8) length:(blobLen - 8)];
                NSString *prefix = [[NSString alloc] initWithData:[plistData subdataWithRange:NSMakeRange(0, MIN(plistData.length, (NSUInteger)32))]
                                                         encoding:NSUTF8StringEncoding];
                if ([prefix containsString:@"<?xml"] || [prefix containsString:@"<plist"]) {
                    id parsed = [NSPropertyListSerialization propertyListWithData:plistData options:NSPropertyListImmutable format:NULL error:nil];
                    if ([parsed isKindOfClass:[NSDictionary class]]) {
                        return parsed;
                    }
                }
            }
        }
    }
    return nil;
}

static NSDictionary<NSString *, NSDictionary *> *scanMCMContainers(NSString *rootDir) {
    NSMutableDictionary<NSString *, NSDictionary *> *map = [NSMutableDictionary dictionary];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *uuids = [fm contentsOfDirectoryAtPath:rootDir error:nil];
    for (NSString *uuid in uuids) {
        NSString *containerPath = [rootDir stringByAppendingPathComponent:uuid];
        NSString *metaPath = [containerPath stringByAppendingPathComponent:kTVMCMMetadataFile];
        if (![fm fileExistsAtPath:metaPath]) continue;
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        NSString *identifier = meta[@"MCMMetadataIdentifier"];
        if ([identifier isKindOfClass:[NSString class]] && identifier.length > 0) {
            map[identifier] = @{
                @"uuid": uuid,
                @"path": containerPath
            };
        }
    }
    return map;
}

static BOOL looksLikeTikTokApp(NSString *bundleID, NSString *displayName, NSString *execName) {
    NSArray<NSString *> *keywords = @[@"musically", @"tiktok", @"aweme", @"zhiliaoapp", @"bytedance", @"douyin"];
    NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@", bundleID ?: @"", displayName ?: @"", execName ?: @""] lowercaseString];
    for (NSString *kw in keywords) {
        if ([haystack containsString:kw]) return YES;
    }
    return NO;
}

static int cmdScan(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary<NSString *, NSDictionary *> *dataMap = scanMCMContainers(kTVDataContainerRoot);
    NSDictionary<NSString *, NSDictionary *> *groupMap = scanMCMContainers(kTVAppGroupContainerRoot);

    NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
    NSArray<NSString *> *bundleUUIDs = [fm contentsOfDirectoryAtPath:kTVBundleContainerRoot error:nil];

    for (NSString *bUUID in bundleUUIDs) {
        if ([bUUID hasPrefix:@"."]) continue;
        NSString *containerDir = [kTVBundleContainerRoot stringByAppendingPathComponent:bUUID];
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:containerDir error:nil];
        NSString *appBundleDir = nil;
        for (NSString *item in items) {
            if ([item hasSuffix:@".app"]) {
                appBundleDir = [containerDir stringByAppendingPathComponent:item];
                break;
            }
        }
        if (!appBundleDir) continue;

        NSString *infoPath = [appBundleDir stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        if (![info isKindOfClass:[NSDictionary class]]) continue;

        NSString *bundleID = info[@"CFBundleIdentifier"];
        if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) continue;
        if ([bundleID isEqualToString:kTVBundleIdentifier]) continue;

        NSString *displayName = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: bundleID;
        NSString *version = info[@"CFBundleShortVersionString"] ?: info[@"CFBundleVersion"] ?: @"";
        NSString *execName = info[@"CFBundleExecutable"] ?: @"";

        NSDictionary *dataInfo = dataMap[bundleID];
        NSString *execPath = execName.length > 0 ? [appBundleDir stringByAppendingPathComponent:execName] : nil;
        NSDictionary *entitlements = extractEmbeddedEntitlementsFromExecutable(execPath);

        TVAppModel *model = [[TVAppModel alloc] init];
        model.bundleIdentifier = bundleID;
        model.displayName = displayName;
        model.version = version;
        model.executableName = execName;
        model.bundlePath = appBundleDir;
        model.dataUUID = dataInfo[@"uuid"];
        model.dataContainerPath = dataInfo[@"path"];
        model.isTikTokVariant = looksLikeTikTokApp(bundleID, displayName, execName);

        if ([entitlements[@"application-identifier"] isKindOfClass:[NSString class]]) {
            model.applicationIdentifier = entitlements[@"application-identifier"];
        }
        if ([entitlements[@"keychain-access-groups"] isKindOfClass:[NSArray class]]) {
            model.keychainAccessGroups = entitlements[@"keychain-access-groups"];
        }

        NSMutableOrderedSet<NSString *> *claimedGroups = [NSMutableOrderedSet orderedSet];
        NSArray *entGroups = entitlements[@"com.apple.security.application-groups"];
        if ([entGroups isKindOfClass:[NSArray class]]) {
            for (NSString *gid in entGroups) {
                if ([gid isKindOfClass:[NSString class]] && gid.length > 0) {
                    [claimedGroups addObject:gid];
                }
            }
        }
        // Fallback match by bundleID naming convention for cloned/tweaked apps
        NSString *expectedPrefix = [NSString stringWithFormat:@"group.%@", bundleID];
        [groupMap enumerateKeysAndObjectsUsingBlock:^(NSString *gid, NSDictionary *obj, BOOL *stop) {
            if ([gid isEqualToString:expectedPrefix] || [gid hasPrefix:[expectedPrefix stringByAppendingString:@"."]]) {
                [claimedGroups addObject:gid];
            }
        }];

        NSMutableArray<TVAppGroupInfo *> *matchedGroups = [NSMutableArray array];
        for (NSString *gid in claimedGroups) {
            NSDictionary *gInfo = groupMap[gid];
            if (gInfo) {
                TVAppGroupInfo *ag = [[TVAppGroupInfo alloc] init];
                ag.groupIdentifier = gid;
                ag.containerUUID = gInfo[@"uuid"];
                ag.containerPath = gInfo[@"path"];
                [matchedGroups addObject:ag];
            }
        }
        model.appGroups = matchedGroups;
        [apps addObject:[model toDictionary]];
    }

    printJSON(@{@"ok": @YES, @"apps": apps});
    return 0;
}

static int cmdKeychainGroups(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing bundleID"});
        return 1;
    }
    NSString *bundleID = [NSString stringWithUTF8String:argv[2]].lowercaseString;
    NSMutableArray<NSString *> *extraTerms = [NSMutableArray array];
    for (int i = 3; i < argc; i++) {
        [extraTerms addObject:[NSString stringWithUTF8String:argv[i]].lowercaseString];
    }

    NSMutableOrderedSet<NSString *> *matched = [NSMutableOrderedSet orderedSet];
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(kTVKeychainDBPath.UTF8String, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
        const char *tables[] = {"genp", "inet", "keys", "cert"};
        for (size_t t = 0; t < 4; t++) {
            NSString *sql = [NSString stringWithFormat:@"SELECT DISTINCT agrp FROM %s WHERE agrp IS NOT NULL", tables[t]];
            sqlite3_stmt *stmt = NULL;
            if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *txt = sqlite3_column_text(stmt, 0);
                    if (!txt) continue;
                    NSString *agrp = [NSString stringWithUTF8String:(const char *)txt];
                    NSString *lower = agrp.lowercaseString;
                    BOOL hit = [lower containsString:bundleID];
                    if (!hit) {
                        for (NSString *term in extraTerms) {
                            if (term.length > 0 && [lower containsString:term]) {
                                hit = YES;
                                break;
                            }
                        }
                    }
                    if (hit) {
                        [matched addObject:agrp];
                    }
                }
                sqlite3_finalize(stmt);
            }
        }
        sqlite3_close(db);
    }

    printJSON(@{@"ok": @YES, @"groups": matched.array});
    return 0;
}

static BOOL wipeContainerPreservingMetadata(NSString *containerPath, NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:containerPath]) {
        return YES;
    }
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:containerPath error:error];
    if (!entries) return NO;

    for (NSString *entry in entries) {
        if ([entry isEqualToString:kTVMCMMetadataFile]) continue;
        NSString *full = [containerPath stringByAppendingPathComponent:entry];
        if (![fm removeItemAtPath:full error:error]) {
            return NO;
        }
    }
    return YES;
}

static void ensureDefaultContainerDirs(NSString *containerPath) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *subdirs = @[@"Documents", @"Library", @"Library/Preferences", @"Library/Caches", @"tmp"];
    for (NSString *sub in subdirs) {
        NSString *p = [containerPath stringByAppendingPathComponent:sub];
        if (![fm fileExistsAtPath:p]) {
            [fm createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil];
        }
        lchown(p.fileSystemRepresentation, 501, 501);
        chmod(p.fileSystemRepresentation, 0755);
    }
}

static NSString *sanitizeGroupFilename(NSString *groupID) {
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    NSMutableString *out = [NSMutableString stringWithCapacity:groupID.length];
    for (NSUInteger i = 0; i < groupID.length; i++) {
        unichar c = [groupID characterAtIndex:i];
        if ([allowed characterIsMember:c]) {
            [out appendFormat:@"%C", c];
        } else {
            [out appendString:@"_"];
        }
    }
    return out;
}

static int cmdBackup(int argc, const char *argv[]) {
    // Args: backup <dataPath> <outDir> <includeCaches:0|1> <bundlePath> [groupID=groupPath ...]
    if (argc < 6) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: backup <dataPath> <outDir> <includeCaches> <bundlePath> [groupID=groupPath ...]"});
        return 1;
    }

    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found on device"});
        return 1;
    }

    NSString *dataPath = [NSString stringWithUTF8String:argv[2]];
    NSString *outDir = [NSString stringWithUTF8String:argv[3]];
    BOOL includeCaches = atoi(argv[4]) != 0;
    NSString *bundlePath = [NSString stringWithUTF8String:argv[5]];

    killProcessesMatchingPrefix(bundlePath, nil);

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *groupsOutDir = [outDir stringByAppendingPathComponent:kTVBackupAppGroupsDir];
    NSError *err = nil;
    if (![fm createDirectoryAtPath:groupsOutDir withIntermediateDirectories:YES attributes:nil error:&err]) {
        printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Cannot create backup dir"});
        return 1;
    }

    if (dataPath.length > 0 && [fm fileExistsAtPath:dataPath]) {
        NSString *dataArchive = [outDir stringByAppendingPathComponent:kTVBackupDataArchive];
        NSMutableArray<NSString *> *tarArgs = [NSMutableArray arrayWithObjects:
                                               @"--exclude=./" @".com.apple.mobile_container_manager.metadata.plist",
                                               @"--exclude=./tmp",
                                               nil];
        if (!includeCaches) {
            [tarArgs addObject:@"--exclude=./Library/Caches"];
        }
        [tarArgs addObjectsFromArray:@[@"-czpf", dataArchive, @"-C", dataPath, @"."]];

        NSString *tarErr = nil;
        int rc = runProcess(tarBin, tarArgs, &tarErr);
        if (rc != 0) {
            printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Failed archiving app data (%d): %@", rc, tarErr ?: @""]});
            return 1;
        }
    }

    NSMutableArray<NSString *> *archivedGroups = [NSMutableArray array];
    for (int i = 6; i < argc; i++) {
        NSString *pair = [NSString stringWithUTF8String:argv[i]];
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *groupID = [pair substringToIndex:eq.location];
        NSString *groupPath = [pair substringFromIndex:eq.location + 1];
        if (groupID.length == 0 || groupPath.length == 0 || ![fm fileExistsAtPath:groupPath]) continue;

        NSString *archiveName = [NSString stringWithFormat:@"%@.tar.gz", sanitizeGroupFilename(groupID)];
        NSString *groupArchive = [groupsOutDir stringByAppendingPathComponent:archiveName];
        NSMutableArray<NSString *> *tarArgs = [NSMutableArray arrayWithObjects:
                                               @"--exclude=./" @".com.apple.mobile_container_manager.metadata.plist",
                                               @"--exclude=./tmp",
                                               nil];
        if (!includeCaches) {
            [tarArgs addObject:@"--exclude=./Library/Caches"];
        }
        [tarArgs addObjectsFromArray:@[@"-czpf", groupArchive, @"-C", groupPath, @"."]];

        NSString *tarErr = nil;
        int rc = runProcess(tarBin, tarArgs, &tarErr);
        if (rc == 0) {
            [archivedGroups addObject:groupID];
        }
    }

    chownRecursive(outDir, 501, 501);
    printJSON(@{@"ok": @YES, @"archivedGroups": archivedGroups});
    return 0;
}

static int cmdRestore(int argc, const char *argv[]) {
    // Args: restore <dataPath> <backupDir> <bundlePath> [groupID=groupPath ...]
    if (argc < 5) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: restore <dataPath> <backupDir> <bundlePath> [groupID=groupPath ...]"});
        return 1;
    }

    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found on device"});
        return 1;
    }

    NSString *dataPath = [NSString stringWithUTF8String:argv[2]];
    NSString *backupDir = [NSString stringWithUTF8String:argv[3]];
    NSString *bundlePath = [NSString stringWithUTF8String:argv[4]];

    killProcessesMatchingPrefix(bundlePath, nil);

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataArchive = [backupDir stringByAppendingPathComponent:kTVBackupDataArchive];

    if (dataPath.length > 0 && [fm fileExistsAtPath:dataArchive]) {
        NSError *err = nil;
        if (![fm fileExistsAtPath:dataPath]) {
            [fm createDirectoryAtPath:dataPath withIntermediateDirectories:YES attributes:nil error:nil];
        }
        if (!wipeContainerPreservingMetadata(dataPath, &err)) {
            printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Failed cleaning app container"});
            return 1;
        }

        NSString *tarErr = nil;
        int rc = runProcess(tarBin, @[@"-xzpf", dataArchive, @"-C", dataPath], &tarErr);
        if (rc != 0) {
            printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Failed extracting app data (%d): %@", rc, tarErr ?: @""]});
            return 1;
        }
        ensureDefaultContainerDirs(dataPath);
        chownRecursive(dataPath, 501, 501);
    }

    NSString *groupsDir = [backupDir stringByAppendingPathComponent:kTVBackupAppGroupsDir];
    NSInteger restoredGroups = 0;
    for (int i = 5; i < argc; i++) {
        NSString *pair = [NSString stringWithUTF8String:argv[i]];
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *groupID = [pair substringToIndex:eq.location];
        NSString *groupPath = [pair substringFromIndex:eq.location + 1];
        if (groupID.length == 0 || groupPath.length == 0) continue;

        NSString *archiveName = [NSString stringWithFormat:@"%@.tar.gz", sanitizeGroupFilename(groupID)];
        NSString *groupArchive = [groupsDir stringByAppendingPathComponent:archiveName];
        if (![fm fileExistsAtPath:groupArchive]) continue;

        NSError *err = nil;
        if (![fm fileExistsAtPath:groupPath]) {
            [fm createDirectoryAtPath:groupPath withIntermediateDirectories:YES attributes:nil error:nil];
        }
        if (!wipeContainerPreservingMetadata(groupPath, &err)) {
            printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Failed cleaning group container"});
            return 1;
        }

        NSString *tarErr = nil;
        int rc = runProcess(tarBin, @[@"-xzpf", groupArchive, @"-C", groupPath], &tarErr);
        if (rc != 0) {
            printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Failed extracting group %@ (%d): %@", groupID, rc, tarErr ?: @""]});
            return 1;
        }
        chownRecursive(groupPath, 501, 501);
        restoredGroups++;
    }

    refreshPreferencesDaemon();
    printJSON(@{@"ok": @YES, @"restoredGroups": @(restoredGroups)});
    return 0;
}

static int cmdWipe(int argc, const char *argv[]) {
    // Args: wipe <bundlePath> <dataPath> [groupPath ...]
    if (argc < 4) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: wipe <bundlePath> <dataPath> [groupPath ...]"});
        return 1;
    }

    NSString *bundlePath = [NSString stringWithUTF8String:argv[2]];
    NSString *dataPath = [NSString stringWithUTF8String:argv[3]];

    killProcessesMatchingPrefix(bundlePath, nil);

    NSError *err = nil;
    if (dataPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:dataPath]) {
        if (!wipeContainerPreservingMetadata(dataPath, &err)) {
            printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Failed wiping data container"});
            return 1;
        }
        ensureDefaultContainerDirs(dataPath);
        chownRecursive(dataPath, 501, 501);
    }

    for (int i = 4; i < argc; i++) {
        NSString *groupPath = [NSString stringWithUTF8String:argv[i]];
        if (groupPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:groupPath]) {
            if (!wipeContainerPreservingMetadata(groupPath, &err)) {
                printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Failed wiping group container"});
                return 1;
            }
            chownRecursive(groupPath, 501, 501);
        }
    }

    refreshPreferencesDaemon();
    printJSON(@{@"ok": @YES});
    return 0;
}

static int cmdKill(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing bundlePath"});
        return 1;
    }
    NSString *bundlePath = [NSString stringWithUTF8String:argv[2]];
    killProcessesMatchingPrefix(bundlePath, nil);
    printJSON(@{@"ok": @YES});
    return 0;
}

static int cmdFixPerms(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing path"});
        return 1;
    }
    NSString *path = [NSString stringWithUTF8String:argv[2]];
    chownRecursive(path, 501, 501);
    printJSON(@{@"ok": @YES});
    return 0;
}

static int cmdPack(int argc, const char *argv[]) {
    // Args: pack <backupDir> <outFile>
    if (argc < 4) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: pack <backupDir> <outFile>"});
        return 1;
    }
    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found"});
        return 1;
    }
    NSString *backupDir = [NSString stringWithUTF8String:argv[2]];
    NSString *outFile = [NSString stringWithUTF8String:argv[3]];
    NSString *parentDir = [backupDir stringByDeletingLastPathComponent];
    NSString *folderName = [backupDir lastPathComponent];

    [[NSFileManager defaultManager] createDirectoryAtPath:[outFile stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    NSString *tarErr = nil;
    int rc = runProcess(tarBin, @[@"-czf", outFile, @"-C", parentDir, folderName], &tarErr);
    if (rc != 0) {
        printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Pack failed (%d): %@", rc, tarErr ?: @""]});
        return 1;
    }
    lchown(outFile.fileSystemRepresentation, 501, 501);
    printJSON(@{@"ok": @YES, @"file": outFile});
    return 0;
}

static int cmdUnpack(int argc, const char *argv[]) {
    // Args: unpack <inFile> <destParentDir>
    if (argc < 4) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: unpack <inFile> <destParentDir>"});
        return 1;
    }
    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found"});
        return 1;
    }
    NSString *inFile = [NSString stringWithUTF8String:argv[2]];
    NSString *destParent = [NSString stringWithUTF8String:argv[3]];
    [[NSFileManager defaultManager] createDirectoryAtPath:destParent
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    NSString *tarErr = nil;
    int rc = runProcess(tarBin, @[@"-xzf", inFile, @"-C", destParent], &tarErr);
    if (rc != 0) {
        printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Unpack failed (%d): %@", rc, tarErr ?: @""]});
        return 1;
    }
    chownRecursive(destParent, 501, 501);
    printJSON(@{@"ok": @YES});
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        setuid(0);
        setgid(0);

        if (argc < 2) {
            printJSON(@{@"ok": @NO, @"error": @"No command specified"});
            return 1;
        }

        NSString *cmd = [NSString stringWithUTF8String:argv[1]];
        if ([cmd isEqualToString:@"scan"]) {
            return cmdScan();
        } else if ([cmd isEqualToString:@"keychain-groups"]) {
            return cmdKeychainGroups(argc, argv);
        } else if ([cmd isEqualToString:@"backup"]) {
            return cmdBackup(argc, argv);
        } else if ([cmd isEqualToString:@"restore"]) {
            return cmdRestore(argc, argv);
        } else if ([cmd isEqualToString:@"wipe"]) {
            return cmdWipe(argc, argv);
        } else if ([cmd isEqualToString:@"kill"]) {
            return cmdKill(argc, argv);
        } else if ([cmd isEqualToString:@"fix-perms"]) {
            return cmdFixPerms(argc, argv);
        } else if ([cmd isEqualToString:@"pack"]) {
            return cmdPack(argc, argv);
        } else if ([cmd isEqualToString:@"unpack"]) {
            return cmdUnpack(argc, argv);
        } else {
            printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Unknown command: %@", cmd]});
            return 1;
        }
    }
}
