#import <Foundation/Foundation.h>
#import <spawn.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <fts.h>
#import <signal.h>
#import <unistd.h>
#import <sqlite3.h>
#import <zlib.h>
#import <poll.h>
#import <fcntl.h>
#import <errno.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import "../Shared/TVConstants.h"
#import "../Shared/TVAppModel.h"
#import "../Shared/TVBackupModel.h"
#import "../Shared/TVDeviceProfile.h"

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

static NSString *findRmBinary(void) {
    NSString *jbRoot = detectJBRootPrefix();
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (jbRoot.length > 0) {
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"bin/rm"]];
        [candidates addObject:[jbRoot stringByAppendingPathComponent:@"usr/bin/rm"]];
    }
    [candidates addObjectsFromArray:@[
        @"/var/jb/bin/rm",
        @"/var/jb/usr/bin/rm",
        @"/bin/rm",
        @"/usr/bin/rm"
    ]];
    return findBinary(candidates);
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

static NSArray<NSString *> *buildCleanEnvironment(void) {
    NSString *jbRoot = detectJBRootPrefix();
    NSMutableArray<NSString *> *pathParts = [NSMutableArray array];
    if (jbRoot.length > 0) {
        [pathParts addObject:[jbRoot stringByAppendingPathComponent:@"usr/bin"]];
        [pathParts addObject:[jbRoot stringByAppendingPathComponent:@"bin"]];
    }
    [pathParts addObjectsFromArray:@[@"/var/jb/usr/bin", @"/var/jb/bin", @"/usr/bin", @"/bin", @"/usr/sbin", @"/sbin"]];
    NSString *pathEnv = [NSString stringWithFormat:@"PATH=%@", [pathParts componentsJoinedByString:@":"]];
    return @[pathEnv, @"HOME=/var/mobile", @"TMPDIR=/tmp"];
}

static char **allocEnvArray(NSArray<NSString *> *envList) {
    char **envp = calloc(envList.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < envList.count; i++) {
        envp[i] = strdup(envList[i].UTF8String);
    }
    envp[envList.count] = NULL;
    return envp;
}

static void freeStringArray(char **arr) {
    if (!arr) return;
    for (size_t i = 0; arr[i] != NULL; i++) {
        free(arr[i]);
    }
    free(arr);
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

    char **envp = allocEnvArray(buildCleanEnvironment());

    pid_t pid = 0;
    int spawnRes = posix_spawn(&pid, execPath.UTF8String, &actions, NULL, argv, envp);

    posix_spawn_file_actions_destroy(&actions);
    close(pipefd[1]);
    freeStringArray(argv);
    freeStringArray(envp);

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

static BOOL ensureDirRecursive(NSString *dirPath, NSString **errOut) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    if (![fm createDirectoryAtPath:dirPath withIntermediateDirectories:YES attributes:nil error:&err]) {
        if (errOut) {
            *errOut = [NSString stringWithFormat:@"mkdir(%@) uid=%u euid=%u failed: %@",
                       dirPath, getuid(), geteuid(), err.localizedDescription ?: @"unknown"];
        }
        return NO;
    }
    return YES;
}

static const char *gHelperStage = "init";

static void crashSignalHandler(int sig) {
    char msg[128];
    int len = snprintf(msg, sizeof(msg), "tikvault-helper crashed with signal %d at stage: %s\n", sig, gHelperStage ?: "unknown");
    if (len > 0) {
        write(STDERR_FILENO, msg, (size_t)len);
    }
    _exit(128 + sig);
}

static BOOL extractArchiveReliable(NSString *tarBin, NSString *inArchive, NSString *destDir, NSString **errOut) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (inArchive.length == 0 || ![fm fileExistsAtPath:inArchive]) {
        if (errOut) *errOut = [NSString stringWithFormat:@"Archive missing: %@", inArchive ?: @"(null)"];
        return NO;
    }
    if (destDir.length == 0) {
        if (errOut) *errOut = @"Destination container path empty";
        return NO;
    }
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];

    gzFile gz = gzopen(inArchive.fileSystemRepresentation, "rb");
    if (!gz) {
        if (errOut) *errOut = [NSString stringWithFormat:@"gzopen(%@) failed: %s", inArchive, strerror(errno)];
        return NO;
    }

    int inPipe[2], errPipe[2];
    if (pipe(inPipe) != 0 || pipe(errPipe) != 0) {
        gzclose(gz);
        if (errOut) *errOut = @"pipe failed";
        return NO;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, inPipe[1]);
    posix_spawn_file_actions_addclose(&actions, errPipe[0]);
    posix_spawn_file_actions_adddup2(&actions, inPipe[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, inPipe[0]);
    posix_spawn_file_actions_addclose(&actions, errPipe[1]);

    char **argv = calloc(6, sizeof(char *));
    argv[0] = strdup(tarBin.UTF8String);
    argv[1] = strdup("-xpf");
    argv[2] = strdup("-");
    argv[3] = strdup("-C");
    argv[4] = strdup(destDir.UTF8String);
    argv[5] = NULL;
    char **envp = allocEnvArray(buildCleanEnvironment());

    pid_t pid = 0;
    int spawnRes = posix_spawn(&pid, tarBin.UTF8String, &actions, NULL, argv, envp);
    posix_spawn_file_actions_destroy(&actions);
    close(inPipe[0]);
    close(errPipe[1]);
    freeStringArray(argv);
    freeStringArray(envp);

    if (spawnRes != 0) {
        close(inPipe[1]);
        close(errPipe[0]);
        gzclose(gz);
        if (errOut) *errOut = [NSString stringWithFormat:@"posix_spawn extract failed (%d): %s", spawnRes, strerror(spawnRes)];
        return NO;
    }

    char inBuf[32768];
    int inLen = 0;
    int inOff = 0;
    BOOL writeOpen = YES;
    BOOL errOpen = YES;
    NSMutableData *errData = [NSMutableData data];
    char errBuf[4096];

    while (writeOpen || errOpen) {
        struct pollfd fds[2];
        fds[0].fd = writeOpen ? inPipe[1] : -1;
        fds[0].events = POLLOUT;
        fds[0].revents = 0;
        fds[1].fd = errOpen ? errPipe[0] : -1;
        fds[1].events = POLLIN;
        fds[1].revents = 0;

        if (poll(fds, 2, -1) < 0) {
            if (errno == EINTR) continue;
            break;
        }

        if (writeOpen && (fds[0].revents & (POLLERR | POLLHUP | POLLNVAL))) {
            close(inPipe[1]);
            writeOpen = NO;
        } else if (writeOpen && (fds[0].revents & POLLOUT)) {
            if (inOff >= inLen) {
                inLen = gzread(gz, inBuf, sizeof(inBuf));
                inOff = 0;
                if (inLen <= 0) {
                    close(inPipe[1]);
                    writeOpen = NO;
                }
            }
            if (writeOpen && inOff < inLen) {
                ssize_t w = write(inPipe[1], inBuf + inOff, (size_t)(inLen - inOff));
                if (w > 0) {
                    inOff += (int)w;
                } else if (w < 0 && errno != EINTR) {
                    close(inPipe[1]);
                    writeOpen = NO;
                }
            }
        }

        if (errOpen && (fds[1].revents & (POLLIN | POLLHUP))) {
            ssize_t en = read(errPipe[0], errBuf, sizeof(errBuf));
            if (en > 0) {
                [errData appendBytes:errBuf length:(NSUInteger)en];
            } else {
                close(errPipe[0]);
                errOpen = NO;
            }
        }
    }

    if (writeOpen) close(inPipe[1]);
    if (errOpen) close(errPipe[0]);
    gzclose(gz);

    int status = 0;
    waitpid(pid, &status, 0);
    int rc = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    if (rc == 0 || rc == 1) {
        return YES;
    }
    NSString *errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
    if (errOut) *errOut = [NSString stringWithFormat:@"tar extract rc=%d: %@", rc, errText];
    return NO;
}

static BOOL archiveDirectoryReliable(NSString *tarBin, NSString *srcDir, NSString *outArchive, BOOL includeCaches, NSString **errOut);

static void chownRecursive(NSString *rootPath, uid_t uid, gid_t gid) {
    if (rootPath.length == 0) return;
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

static NSString *normalizeVarPath(NSString *path) {
    if ([path hasPrefix:@"/private/var/"]) {
        return [path substringFromIndex:8]; // strip "/private" -> "/var/..."
    }
    return path;
}

static void killProcessesMatchingPrefix(NSString *pathPrefix, NSString *exactCommFallback) {
    if (pathPrefix.length == 0 && exactCommFallback.length == 0) return;

    NSString *normPrefix = normalizeVarPath(pathPrefix);
    while ([normPrefix hasSuffix:@"/"]) {
        normPrefix = [normPrefix substringToIndex:normPrefix.length - 1];
    }
    NSString *containerMarker = nil;
    NSRange bundleRange = [normPrefix rangeOfString:@"/var/containers/Bundle/Application/"];
    if (bundleRange.location == 0) {
        NSString *rest = [normPrefix substringFromIndex:bundleRange.length];
        NSRange slash = [rest rangeOfString:@"/"];
        NSString *uuid = (slash.location != NSNotFound) ? [rest substringToIndex:slash.location] : rest;
        if (uuid.length > 0) {
            containerMarker = [NSString stringWithFormat:@"/var/containers/Bundle/Application/%@/", uuid];
        }
    }

    pid_t selfPid = getpid();
    NSMutableArray<NSNumber *> *targets = [NSMutableArray array];

    // XNU PID_MAX is 99999; probe live PIDs without relying on private kinfo_proc headers
    for (pid_t pid = 2; pid <= 99999; pid++) {
        if (pid == selfPid) continue;
        if (kill(pid, 0) != 0) continue;

        NSString *execPath = processExecutablePath(pid);
        if (execPath.length == 0) continue;
        NSString *normExec = normalizeVarPath(execPath);

        BOOL match = NO;
        if (normPrefix.length > 0 && [normExec hasPrefix:normPrefix]) {
            match = YES;
        } else if (containerMarker.length > 0 && [normExec hasPrefix:containerMarker]) {
            match = YES;
        } else if (exactCommFallback.length > 0 && [normExec.lastPathComponent isEqualToString:exactCommFallback]) {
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

static NSDictionary *parseEntitlementsFromBlobData(NSData *sigData) {
    if (!sigData || sigData.length < 16) return nil;
    const uint8_t *bytes = (const uint8_t *)sigData.bytes;
    NSUInteger len = sigData.length;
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

static NSDictionary *extractEmbeddedEntitlementsFromExecutable(NSString *execPath) {
    if (execPath.length == 0) return nil;
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:execPath];
    if (!fh) return nil;

    @try {
        NSData *hdrData = [fh readDataOfLength:4096];
        if (hdrData.length < sizeof(struct mach_header)) {
            [fh closeFile];
            return nil;
        }

        const uint8_t *raw = (const uint8_t *)hdrData.bytes;
        uint32_t magic = *(const uint32_t *)raw;
        uint64_t sliceOffset = 0;

        if (magic == FAT_CIGAM || magic == FAT_MAGIC) {
            const struct fat_header *fat = (const struct fat_header *)raw;
            uint32_t nfat = OSSwapBigToHostInt32(fat->nfat_arch);
            if (nfat > 0 && hdrData.length >= sizeof(struct fat_header) + sizeof(struct fat_arch)) {
                const struct fat_arch *arch = (const struct fat_arch *)(raw + sizeof(struct fat_header));
                sliceOffset = OSSwapBigToHostInt32(arch->offset);
                [fh seekToFileOffset:sliceOffset];
                hdrData = [fh readDataOfLength:16384];
                if (hdrData.length < sizeof(struct mach_header_64)) {
                    [fh closeFile];
                    return nil;
                }
                raw = (const uint8_t *)hdrData.bytes;
                magic = *(const uint32_t *)raw;
            }
        }

        uint32_t ncmds = 0;
        uint32_t sizeofcmds = 0;
        NSUInteger cmdOffset = 0;

        if (magic == MH_MAGIC_64) {
            const struct mach_header_64 *mh = (const struct mach_header_64 *)raw;
            ncmds = mh->ncmds;
            sizeofcmds = mh->sizeofcmds;
            cmdOffset = sizeof(struct mach_header_64);
        } else if (magic == MH_MAGIC) {
            const struct mach_header *mh = (const struct mach_header *)raw;
            ncmds = mh->ncmds;
            sizeofcmds = mh->sizeofcmds;
            cmdOffset = sizeof(struct mach_header);
        } else {
            [fh closeFile];
            return nil;
        }

        if (cmdOffset + sizeofcmds > hdrData.length && sizeofcmds < 256 * 1024) {
            [fh seekToFileOffset:sliceOffset];
            hdrData = [fh readDataOfLength:(cmdOffset + sizeofcmds)];
            raw = (const uint8_t *)hdrData.bytes;
        }

        NSUInteger cursor = cmdOffset;
        for (uint32_t i = 0; i < ncmds && cursor + sizeof(struct load_command) <= hdrData.length; i++) {
            const struct load_command *lc = (const struct load_command *)(raw + cursor);
            if (lc->cmdsize < sizeof(struct load_command)) break;
            if (lc->cmd == LC_CODE_SIGNATURE && cursor + sizeof(struct linkedit_data_command) <= hdrData.length) {
                const struct linkedit_data_command *sigCmd = (const struct linkedit_data_command *)lc;
                if (sigCmd->datasize > 0 && sigCmd->datasize < 4 * 1024 * 1024) {
                    [fh seekToFileOffset:(sliceOffset + sigCmd->dataoff)];
                    NSData *sigBlob = [fh readDataOfLength:sigCmd->datasize];
                    [fh closeFile];
                    return parseEntitlementsFromBlobData(sigBlob);
                }
            }
            cursor += lc->cmdsize;
        }
        [fh closeFile];
    } @catch (NSException *ex) {
        [fh closeFile];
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
    NSArray<NSString *> *keywords = @[@"musically", @"tiktok", @"aweme", @"zhiliaoapp", @"bytedance", @"douyin", @"com.ss.", @"pangle"];
    NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@", bundleID ?: @"", displayName ?: @"", execName ?: @""] lowercaseString];
    for (NSString *kw in keywords) {
        if ([haystack containsString:kw]) return YES;
    }
    return NO;
}

static NSArray<TVAppModel *> *buildScannedApps(BOOL onlyTikTok) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary<NSString *, NSDictionary *> *dataMap = scanMCMContainers(kTVDataContainerRoot);
    NSDictionary<NSString *, NSDictionary *> *groupMap = scanMCMContainers(kTVAppGroupContainerRoot);

    NSMutableArray<TVAppModel *> *apps = [NSMutableArray array];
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
        BOOL isTikTok = looksLikeTikTokApp(bundleID, displayName, execName);
        if (onlyTikTok && !isTikTok) continue;

        NSDictionary *dataInfo = dataMap[bundleID];
        NSDictionary *entitlements = nil;
        if (isTikTok && execName.length > 0) {
            entitlements = extractEmbeddedEntitlementsFromExecutable([appBundleDir stringByAppendingPathComponent:execName]);
        }

        TVAppModel *model = [[TVAppModel alloc] init];
        model.bundleIdentifier = bundleID;
        model.displayName = displayName;
        model.version = version;
        model.executableName = execName;
        model.bundlePath = appBundleDir;
        model.dataUUID = dataInfo[@"uuid"];
        model.dataContainerPath = dataInfo[@"path"];
        model.isTikTokVariant = isTikTok;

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
        NSString *expectedPrefix = [NSString stringWithFormat:@"group.%@", bundleID];
        [groupMap enumerateKeysAndObjectsUsingBlock:^(NSString *gid, NSDictionary *obj, BOOL *stop) {
            if ([gid isEqualToString:expectedPrefix] || [gid hasPrefix:[expectedPrefix stringByAppendingString:@"."]]) {
                [claimedGroups addObject:gid];
            } else if (isTikTok && looksLikeTikTokApp(gid, nil, nil)) {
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
        [apps addObject:model];
    }
    return apps;
}

static int cmdScan(int argc, const char *argv[]) {
    BOOL includeAll = (argc >= 3 && atoi(argv[2]) != 0);
    NSArray<TVAppModel *> *models = buildScannedApps(!includeAll);
    NSMutableArray<NSDictionary *> *apps = [NSMutableArray arrayWithCapacity:models.count];
    for (TVAppModel *m in models) {
        [apps addObject:[m toDictionary]];
    }
    printJSON(@{@"ok": @YES, @"apps": apps});
    return 0;
}

static NSArray<NSString *> *queryKeychainGroups(NSString *bundleID, NSArray<NSString *> *extraTerms) {
    NSString *lowerBundle = bundleID.lowercaseString ?: @"";
    BOOL isTikTok = looksLikeTikTokApp(bundleID, nil, nil);
    NSMutableOrderedSet<NSString *> *terms = [NSMutableOrderedSet orderedSet];
    if (lowerBundle.length > 0) [terms addObject:lowerBundle];
    for (NSString *term in extraTerms) {
        NSString *lt = [term stringByReplacingOccurrencesOfString:@"$(AppIdentifierPrefix)" withString:@""].lowercaseString;
        if (lt.length > 0 && ![lt isEqualToString:@"*"]) [terms addObject:lt];
    }

    NSMutableOrderedSet<NSString *> *matched = [NSMutableOrderedSet orderedSet];
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(kTVKeychainDBPath.UTF8String, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
        const char *tables[] = {"genp", "inet", "keys", "cert"};
        for (size_t t = 0; t < 4; t++) {
            NSString *sql = (t == 0)
                ? @"SELECT DISTINCT agrp, svce, acct FROM genp WHERE agrp IS NOT NULL"
                : [NSString stringWithFormat:@"SELECT DISTINCT agrp, NULL, NULL FROM %s WHERE agrp IS NOT NULL", tables[t]];
            sqlite3_stmt *stmt = NULL;
            if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *txt = sqlite3_column_text(stmt, 0);
                    if (!txt) continue;
                    NSString *agrp = [NSString stringWithUTF8String:(const char *)txt];
                    NSString *lower = agrp.lowercaseString;
                    const unsigned char *svceTxt = sqlite3_column_text(stmt, 1);
                    const unsigned char *acctTxt = sqlite3_column_text(stmt, 2);
                    NSString *svceLower = svceTxt ? [NSString stringWithUTF8String:(const char *)svceTxt].lowercaseString : @"";
                    NSString *acctLower = acctTxt ? [NSString stringWithUTF8String:(const char *)acctTxt].lowercaseString : @"";

                    BOOL hit = NO;
                    for (NSString *lt in terms) {
                        if ([lower containsString:lt] || [svceLower containsString:lt] || [acctLower containsString:lt]) {
                            hit = YES;
                            break;
                        }
                    }
                    if (!hit && isTikTok) {
                        if (looksLikeTikTokApp(agrp, svceLower, acctLower)) {
                            hit = YES;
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
    return matched.array;
}

static NSArray<NSString *> *extraKeychainTermsForApp(TVAppModel *app) {
    NSMutableOrderedSet<NSString *> *terms = [NSMutableOrderedSet orderedSet];
    if (app.applicationIdentifier.length > 0) [terms addObject:app.applicationIdentifier];
    for (TVAppGroupInfo *g in app.appGroups) {
        if (g.groupIdentifier.length > 0) [terms addObject:g.groupIdentifier];
    }
    for (NSString *kag in app.keychainAccessGroups) {
        if ([kag isKindOfClass:[NSString class]] && kag.length > 0 && ![kag isEqualToString:@"*"]) {
            [terms addObject:kag];
        }
    }
    return terms.array;
}

static NSInteger wipeKeychainDBForApp(TVAppModel *app, NSArray<NSString *> *groups) {
    NSMutableOrderedSet<NSString *> *allGroups = [NSMutableOrderedSet orderedSetWithArray:groups ?: @[]];
    if (app) {
        for (NSString *g in queryKeychainGroups(app.bundleIdentifier, extraKeychainTermsForApp(app))) {
            [allGroups addObject:g];
        }
        if (app.bundleIdentifier.length > 0) [allGroups addObject:app.bundleIdentifier];
        if (app.applicationIdentifier.length > 0) [allGroups addObject:app.applicationIdentifier];
    }
    if (allGroups.count == 0) return 0;

    sqlite3 *db = NULL;
    if (sqlite3_open_v2(kTVKeychainDBPath.UTF8String, &db, SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return 0;
    }
    sqlite3_busy_timeout(db, 3000);

    NSInteger totalDeleted = 0;
    const char *tables[] = {"genp", "inet", "keys", "cert"};
    for (size_t t = 0; t < 4; t++) {
        NSString *sql = [NSString stringWithFormat:@"DELETE FROM %s WHERE agrp = ?", tables[t]];
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
            for (NSString *agrp in allGroups) {
                sqlite3_reset(stmt);
                sqlite3_clear_bindings(stmt);
                sqlite3_bind_text(stmt, 1, agrp.UTF8String, -1, SQLITE_TRANSIENT);
                if (sqlite3_step(stmt) == SQLITE_DONE) {
                    totalDeleted += sqlite3_changes(db);
                }
            }
            sqlite3_finalize(stmt);
        }
    }

    if (app && app.isTikTokVariant) {
        const char *kwSql = "DELETE FROM genp WHERE LOWER(svce) LIKE ? OR LOWER(acct) LIKE ?";
        NSArray<NSString *> *patterns = @[@"%tiktok%", @"%musically%", @"%aweme%", @"%zhiliaoapp%", @"%bytedance%", @"%com.ss.%", @"%openudid%", @"%ttinstall%", @"%bdaccount%", @"%pangle%"];
        if (app.bundleIdentifier.length > 0) {
            patterns = [patterns arrayByAddingObject:[NSString stringWithFormat:@"%%%@%%", app.bundleIdentifier.lowercaseString]];
        }
        sqlite3_stmt *kwStmt = NULL;
        if (sqlite3_prepare_v2(db, kwSql, -1, &kwStmt, NULL) == SQLITE_OK) {
            for (NSString *pat in patterns) {
                sqlite3_reset(kwStmt);
                sqlite3_clear_bindings(kwStmt);
                sqlite3_bind_text(kwStmt, 1, pat.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(kwStmt, 2, pat.UTF8String, -1, SQLITE_TRANSIENT);
                if (sqlite3_step(kwStmt) == SQLITE_DONE) {
                    totalDeleted += sqlite3_changes(db);
                }
            }
            sqlite3_finalize(kwStmt);
        }
    }

    sqlite3_wal_checkpoint_v2(db, NULL, SQLITE_CHECKPOINT_TRUNCATE, NULL, NULL);
    sqlite3_close(db);

    if (totalDeleted > 0) {
        killProcessesMatchingPrefix(nil, @"securityd");
    }
    return totalDeleted;
}

static int cmdKeychainGroups(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing bundleID"});
        return 1;
    }
    NSString *bundleID = [NSString stringWithUTF8String:argv[2]];
    NSMutableArray<NSString *> *extraTerms = [NSMutableArray array];
    for (int i = 3; i < argc; i++) {
        [extraTerms addObject:[NSString stringWithUTF8String:argv[i]]];
    }
    printJSON(@{@"ok": @YES, @"groups": queryKeychainGroups(bundleID, extraTerms)});
    return 0;
}

static BOOL wipeContainerPreservingMetadata(NSString *containerPath, NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (containerPath.length == 0 || ![fm fileExistsAtPath:containerPath]) {
        return YES;
    }
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:containerPath error:error];
    if (!entries) return NO;

    NSString *rmBin = findRmBinary();
    NSError *lastErr = nil;
    BOOL allCleaned = YES;
    for (NSString *entry in entries) {
        if ([entry isEqualToString:kTVMCMMetadataFile]) continue;
        NSString *full = [containerPath stringByAppendingPathComponent:entry];
        NSError *itemErr = nil;
        if (![fm removeItemAtPath:full error:&itemErr]) {
            if (rmBin) {
                runProcess(rmBin, @[@"-rf", full], nil);
            }
            if ([fm fileExistsAtPath:full]) {
                allCleaned = NO;
                lastErr = itemErr;
            }
        }
    }
    if (!allCleaned && error && lastErr) {
        *error = lastErr;
    }
    return allCleaned;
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
    NSString *dirErr = nil;
    if (!ensureDirRecursive(groupsOutDir, &dirErr)) {
        printJSON(@{@"ok": @NO, @"error": dirErr ?: @"Cannot create backup dir"});
        return 1;
    }

    if (dataPath.length > 0 && [fm fileExistsAtPath:dataPath]) {
        NSString *dataArchive = [outDir stringByAppendingPathComponent:kTVBackupDataArchive];
        NSString *tarErr = nil;
        if (!archiveDirectoryReliable(tarBin, dataPath, dataArchive, includeCaches, &tarErr)) {
            printJSON(@{@"ok": @NO, @"error": tarErr ?: @"Failed archiving app data"});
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
        if (archiveDirectoryReliable(tarBin, groupPath, groupArchive, includeCaches, nil)) {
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
        if (!extractArchiveReliable(tarBin, dataArchive, dataPath, &tarErr)) {
            printJSON(@{@"ok": @NO, @"error": tarErr ?: @"Failed extracting app data"});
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
        if (!extractArchiveReliable(tarBin, groupArchive, groupPath, &tarErr)) {
            printJSON(@{@"ok": @NO, @"error": tarErr ?: @"Failed extracting group container"});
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
    if (!extractArchiveReliable(tarBin, inFile, destParent, &tarErr)) {
        printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Unpack failed: %@", tarErr ?: @""]});
        return 1;
    }
    chownRecursive(destParent, 501, 501);
    printJSON(@{@"ok": @YES});
    return 0;
}

static unsigned long long directorySizeBytes(NSString *dirPath) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:dirPath];
    unsigned long long total = 0;
    NSString *f;
    while ((f = [en nextObject])) {
        NSDictionary *attrs = [en fileAttributes];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [attrs fileSize];
        }
    }
    return total;
}

static BOOL archiveDirectoryReliable(NSString *tarBin, NSString *srcDir, NSString *outArchive, BOOL includeCaches, NSString **errOut) {
    if (srcDir.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:srcDir]) {
        if (errOut) *errOut = @"Source container not found";
        return NO;
    }

    NSString *parentDir = [outArchive stringByDeletingLastPathComponent];
    if (!ensureDirRecursive(parentDir, errOut)) {
        return NO;
    }

    int outFd = open(outArchive.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (outFd < 0) {
        if (errOut) {
            *errOut = [NSString stringWithFormat:@"open(%@) uid=%u euid=%u failed: %s",
                       outArchive, getuid(), geteuid(), strerror(errno)];
        }
        return NO;
    }

    gzFile gz = gzdopen(outFd, "wb6");
    if (!gz) {
        close(outFd);
        if (errOut) *errOut = @"gzdopen failed";
        return NO;
    }

    int outPipe[2], errPipe[2];
    if (pipe(outPipe) != 0 || pipe(errPipe) != 0) {
        gzclose(gz);
        if (errOut) *errOut = @"pipe failed";
        return NO;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, outPipe[0]);
    posix_spawn_file_actions_addclose(&actions, errPipe[0]);
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, outPipe[1]);
    posix_spawn_file_actions_addclose(&actions, errPipe[1]);

    NSMutableArray<NSString *> *tarArgs = [NSMutableArray arrayWithObjects:
                                           @"--exclude=./" @".com.apple.mobile_container_manager.metadata.plist",
                                           @"--exclude=./tmp",
                                           @"--exclude=*.sock",
                                           @"--exclude=*.lock",
                                           nil];
    if (!includeCaches) {
        [tarArgs addObject:@"--exclude=./Library/Caches"];
    }
    [tarArgs addObjectsFromArray:@[@"-cpf", @"-", @"-C", srcDir, @"."]];

    NSUInteger argc = tarArgs.count + 1;
    char **argv = calloc(argc + 1, sizeof(char *));
    argv[0] = strdup(tarBin.UTF8String);
    for (NSUInteger i = 0; i < tarArgs.count; i++) {
        argv[i + 1] = strdup(tarArgs[i].UTF8String);
    }
    argv[argc] = NULL;
    char **envp = allocEnvArray(buildCleanEnvironment());

    pid_t pid = 0;
    int spawnRes = posix_spawn(&pid, tarBin.UTF8String, &actions, NULL, argv, envp);
    posix_spawn_file_actions_destroy(&actions);
    close(outPipe[1]);
    close(errPipe[1]);
    freeStringArray(argv);
    freeStringArray(envp);

    if (spawnRes != 0) {
        close(outPipe[0]);
        close(errPipe[0]);
        gzclose(gz);
        if (errOut) *errOut = [NSString stringWithFormat:@"posix_spawn tar failed (%d): %s", spawnRes, strerror(spawnRes)];
        return NO;
    }

    struct pollfd fds[2];
    fds[0].fd = outPipe[0];
    fds[0].events = POLLIN;
    fds[1].fd = errPipe[0];
    fds[1].events = POLLIN;
    BOOL outOpen = YES, errOpen = YES;
    NSMutableData *errData = [NSMutableData data];
    char buf[32768];

    while (outOpen || errOpen) {
        fds[0].fd = outOpen ? outPipe[0] : -1;
        fds[1].fd = errOpen ? errPipe[0] : -1;
        if (poll(fds, 2, -1) < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (outOpen && (fds[0].revents & (POLLIN | POLLHUP))) {
            ssize_t n = read(outPipe[0], buf, sizeof(buf));
            if (n > 0) {
                gzwrite(gz, buf, (unsigned int)n);
            } else {
                outOpen = NO;
            }
        }
        if (errOpen && (fds[1].revents & (POLLIN | POLLHUP))) {
            ssize_t n = read(errPipe[0], buf, sizeof(buf));
            if (n > 0) {
                [errData appendBytes:buf length:(NSUInteger)n];
            } else {
                errOpen = NO;
            }
        }
    }

    close(outPipe[0]);
    close(errPipe[0]);
    gzclose(gz);

    int status = 0;
    waitpid(pid, &status, 0);
    int rc = WIFEXITED(status) ? WEXITSTATUS(status) : -1;

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:outArchive error:nil];
    unsigned long long fsize = [attrs fileSize];

    if ((rc == 0 || rc == 1) && fsize > 0) {
        lchown(outArchive.fileSystemRepresentation, 501, 501);
        return YES;
    }
    NSString *tarErr = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
    if (errOut) {
        *errOut = [NSString stringWithFormat:@"tar (%@) rc=%d size=%llu: %@", tarBin, rc, fsize, tarErr];
    }
    return NO;
}

static TVAppModel *findAppByBundleID(NSString *bundleID) {
    NSArray<TVAppModel *> *apps = buildScannedApps(NO);
    for (TVAppModel *app in apps) {
        if ([app.bundleIdentifier isEqualToString:bundleID]) {
            if (app.appGroups.count == 0 && app.executableName.length > 0 && !app.isTikTokVariant) {
                NSDictionary *ent = extractEmbeddedEntitlementsFromExecutable([app.bundlePath stringByAppendingPathComponent:app.executableName]);
                if ([ent[@"application-identifier"] isKindOfClass:[NSString class]]) {
                    app.applicationIdentifier = ent[@"application-identifier"];
                }
                if ([ent[@"keychain-access-groups"] isKindOfClass:[NSArray class]]) {
                    app.keychainAccessGroups = ent[@"keychain-access-groups"];
                }
                NSDictionary<NSString *, NSDictionary *> *groupMap = scanMCMContainers(kTVAppGroupContainerRoot);
                NSMutableArray<TVAppGroupInfo *> *matched = [NSMutableArray array];
                NSArray *entGroups = ent[@"com.apple.security.application-groups"];
                if ([entGroups isKindOfClass:[NSArray class]]) {
                    for (NSString *gid in entGroups) {
                        NSDictionary *gInfo = groupMap[gid];
                        if (gInfo) {
                            TVAppGroupInfo *ag = [[TVAppGroupInfo alloc] init];
                            ag.groupIdentifier = gid;
                            ag.containerUUID = gInfo[@"uuid"];
                            ag.containerPath = gInfo[@"path"];
                            [matched addObject:ag];
                        }
                    }
                    app.appGroups = matched;
                }
            }
            return app;
        }
    }
    return nil;
}

static void syncGlobalAndSafariProfile(NSData *rawJson, BOOL applyToGlobal) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kTVBackupsRootDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSDictionary<NSString *, NSDictionary *> *dataMap = scanMCMContainers(kTVDataContainerRoot);
    NSString *safariData = dataMap[@"com.apple.mobilesafari"][@"path"];
    NSString *safariProfilePath = safariData ? [safariData stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath] : nil;

    if (applyToGlobal && rawJson.length > 0) {
        [rawJson writeToFile:kTVGlobalDeviceProfileFile options:NSDataWritingAtomic error:nil];
        lchown(kTVGlobalDeviceProfileFile.fileSystemRepresentation, 501, 501);
        chmod(kTVGlobalDeviceProfileFile.fileSystemRepresentation, 0644);

        if (safariProfilePath) {
            NSString *safariPrefs = [safariProfilePath stringByDeletingLastPathComponent];
            [fm createDirectoryAtPath:safariPrefs withIntermediateDirectories:YES attributes:nil error:nil];
            [rawJson writeToFile:safariProfilePath options:NSDataWritingAtomic error:nil];
            lchown(safariPrefs.fileSystemRepresentation, 501, 501);
            lchown(safariProfilePath.fileSystemRepresentation, 501, 501);
            chmod(safariProfilePath.fileSystemRepresentation, 0644);
        }
    } else {
        [fm removeItemAtPath:kTVGlobalDeviceProfileFile error:nil];
        if (safariProfilePath) {
            [fm removeItemAtPath:safariProfilePath error:nil];
        }
    }

    killProcessesMatchingPrefix(nil, @"MobileSafari");
    killProcessesMatchingPrefix(nil, @"SafariViewService");
    killProcessesMatchingPrefix(nil, @"Preferences");
}

static NSString *findSafariDataPath(void) {
    NSDictionary<NSString *, NSDictionary *> *dataMap = scanMCMContainers(kTVDataContainerRoot);
    return dataMap[@"com.apple.mobilesafari"][@"path"];
}

static void wipeMobileLibraryPathsForBundleID(NSString *bundleID) {
    if (bundleID.length == 0) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *rmBin = findRmBinary();
    NSArray<NSString *> *paths = @[
        [NSString stringWithFormat:@"/var/mobile/Library/HTTPStorages/%@", bundleID],
        [NSString stringWithFormat:@"/var/mobile/Library/WebKit/%@", bundleID],
        [NSString stringWithFormat:@"/var/mobile/Library/Caches/%@", bundleID],
        [NSString stringWithFormat:@"/var/mobile/Library/Saved Application State/%@.savedState", bundleID],
        [NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", bundleID]
    ];
    for (NSString *p in paths) {
        if ([fm fileExistsAtPath:p]) {
            if (![fm removeItemAtPath:p error:nil] && rmBin) {
                runProcess(rmBin, @[@"-rf", p], nil);
            }
        }
    }
}

static void wipeSafariDataInternal(BOOL preserveProfile) {
    killProcessesMatchingPrefix(nil, @"MobileSafari");
    killProcessesMatchingPrefix(nil, @"SafariViewService");
    killProcessesMatchingPrefix(nil, @"com.apple.WebKit.WebContent");
    killProcessesMatchingPrefix(nil, @"com.apple.WebKit.Networking");
    killProcessesMatchingPrefix(nil, @"nsurlstoraged");

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *rmBin = findRmBinary();
    NSDictionary<NSString *, NSDictionary *> *dataMap = scanMCMContainers(kTVDataContainerRoot);
    NSString *safariData = dataMap[@"com.apple.mobilesafari"][@"path"];
    if (safariData.length > 0 && [fm fileExistsAtPath:safariData]) {
        NSData *savedProfile = nil;
        NSString *safariProfilePath = [safariData stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
        if (preserveProfile) {
            savedProfile = [NSData dataWithContentsOfFile:safariProfilePath];
        }

        // Full wipe of Safari container (preserving only MCM metadata)
        wipeContainerPreservingMetadata(safariData, nil);
        ensureDefaultContainerDirs(safariData);
        NSString *safariLib = [safariData stringByAppendingPathComponent:@"Library/Safari"];
        [fm createDirectoryAtPath:safariLib withIntermediateDirectories:YES attributes:nil error:nil];
        chownRecursive(safariData, 501, 501);

        if (savedProfile) {
            NSString *prefsDir = [safariProfilePath stringByDeletingLastPathComponent];
            [fm createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
            [savedProfile writeToFile:safariProfilePath atomically:YES];
            lchown(prefsDir.fileSystemRepresentation, 501, 501);
            lchown(safariProfilePath.fileSystemRepresentation, 501, 501);
            chmod(safariProfilePath.fileSystemRepresentation, 0644);
        }
    }

    for (NSString *sysBid in @[@"com.apple.SafariViewService", @"com.apple.webapp"]) {
        NSString *sysData = dataMap[sysBid][@"path"];
        if (sysData.length > 0 && [fm fileExistsAtPath:sysData]) {
            wipeContainerPreservingMetadata(sysData, nil);
            ensureDefaultContainerDirs(sysData);
            chownRecursive(sysData, 501, 501);
        }
    }

    NSDictionary<NSString *, NSDictionary *> *groupMap = scanMCMContainers(kTVAppGroupContainerRoot);
    [groupMap enumerateKeysAndObjectsUsingBlock:^(NSString *gid, NSDictionary *info, BOOL *stop) {
        NSString *lower = gid.lowercaseString;
        if ([lower containsString:@"mobilesafari"] ||
            [lower containsString:@"safariviewservice"] ||
            [lower containsString:@"com.apple.webkit"]) {
            NSString *gp = info[@"path"];
            if (gp.length > 0 && [fm fileExistsAtPath:gp]) {
                wipeContainerPreservingMetadata(gp, nil);
                chownRecursive(gp, 501, 501);
            }
        }
    }];

    wipeMobileLibraryPathsForBundleID(@"com.apple.mobilesafari");
    wipeMobileLibraryPathsForBundleID(@"com.apple.SafariViewService");
    wipeMobileLibraryPathsForBundleID(@"com.apple.WebKit");

    NSString *cookiesDir = @"/var/mobile/Library/Cookies";
    for (NSString *entry in [fm contentsOfDirectoryAtPath:cookiesDir error:nil]) {
        NSString *full = [cookiesDir stringByAppendingPathComponent:entry];
        if (![fm removeItemAtPath:full error:nil] && rmBin) {
            runProcess(rmBin, @[@"-rf", full], nil);
        }
    }

    NSString *mobileSafariLib = @"/var/mobile/Library/Safari";
    for (NSString *entry in [fm contentsOfDirectoryAtPath:mobileSafariLib error:nil]) {
        NSString *lower = entry.lowercaseString;
        if ([lower hasPrefix:@"history"] ||
            [lower hasPrefix:@"lastsession"] ||
            [lower hasPrefix:@"recentlyclosed"] ||
            [lower hasPrefix:@"suspendstate"] ||
            [lower hasPrefix:@"persitepreferences"] ||
            [lower hasPrefix:@"websitedata"]) {
            NSString *full = [mobileSafariLib stringByAppendingPathComponent:entry];
            if (![fm removeItemAtPath:full error:nil] && rmBin) {
                runProcess(rmBin, @[@"-rf", full], nil);
            }
        }
    }
}

static int cmdClearSafari(void) {
    wipeSafariDataInternal(YES);
    printJSON(@{@"ok": @YES});
    return 0;
}

static NSArray<NSDictionary *> *loadAllUsedDeviceRecords(void) {
    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSData *histData = [NSData dataWithContentsOfFile:kTVUsedDevicesHistoryFile];
    id histParsed = histData ? [NSJSONSerialization JSONObjectWithData:histData options:0 error:nil] : nil;
    if ([histParsed isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)histParsed) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [records addObject:item];
            }
        }
    }

    NSData *globalData = [NSData dataWithContentsOfFile:kTVGlobalDeviceProfileFile];
    id globalParsed = globalData ? [NSJSONSerialization JSONObjectWithData:globalData options:0 error:nil] : nil;
    if ([globalParsed isKindOfClass:[NSDictionary class]]) {
        [records addObject:globalParsed];
    }

    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:kTVBackupsRootDir error:nil];
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *dir = [kTVBackupsRootDir stringByAppendingPathComponent:entry];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;

        NSData *dpData = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:kTVBackupDeviceProfileFile]];
        id dpParsed = dpData ? [NSJSONSerialization JSONObjectWithData:dpData options:0 error:nil] : nil;
        if ([dpParsed isKindOfClass:[NSDictionary class]]) {
            [records addObject:dpParsed];
        }

        NSData *mData = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:kTVBackupManifestFile]];
        id mParsed = mData ? [NSJSONSerialization JSONObjectWithData:mData options:0 error:nil] : nil;
        if ([mParsed isKindOfClass:[NSDictionary class]] && [mParsed[@"deviceProfile"] isKindOfClass:[NSDictionary class]]) {
            [records addObject:mParsed[@"deviceProfile"]];
        }
    }
    return records;
}

static void recordUsedDeviceProfile(TVDeviceProfile *profile) {
    if (!profile) return;
    if (profile.serialNumber.length == 0 && profile.imei.length == 0) return;

    ensureDirRecursive(kTVBackupsRootDir, nil);
    lchown(kTVBackupsRootDir.fileSystemRepresentation, 501, 501);

    NSMutableArray<NSDictionary *> *history = [NSMutableArray array];
    NSData *histData = [NSData dataWithContentsOfFile:kTVUsedDevicesHistoryFile];
    id parsed = histData ? [NSJSONSerialization JSONObjectWithData:histData options:0 error:nil] : nil;
    if ([parsed isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)parsed) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [history addObject:item];
            }
        }
    }

    NSDictionary *entry = [profile toDictionary];
    NSDictionary *last = history.lastObject;
    if (last &&
        [last[@"serialNumber"] isEqual:entry[@"serialNumber"]] &&
        [last[@"imei"] isEqual:entry[@"imei"]] &&
        [last[@"idfv"] isEqual:entry[@"idfv"]]) {
        return;
    }

    [history addObject:entry];
    if (history.count > 500) {
        [history removeObjectsInRange:NSMakeRange(0, history.count - 500)];
    }

    NSData *outData = [NSJSONSerialization dataWithJSONObject:history options:0 error:nil];
    if (outData && [outData writeToFile:kTVUsedDevicesHistoryFile atomically:YES]) {
        lchown(kTVUsedDevicesHistoryFile.fileSystemRepresentation, 501, 501);
        chmod(kTVUsedDevicesHistoryFile.fileSystemRepresentation, 0644);
    }
}

static int cmdUniqueDevice(int argc, const char *argv[]) {
    NSString *prevMachine = (argc >= 3 && strlen(argv[2]) > 0)
        ? [NSString stringWithUTF8String:argv[2]]
        : nil;
    NSArray<NSDictionary *> *records = loadAllUsedDeviceRecords();
    if (prevMachine.length == 0) {
        NSData *globalData = [NSData dataWithContentsOfFile:kTVGlobalDeviceProfileFile];
        id gParsed = globalData ? [NSJSONSerialization JSONObjectWithData:globalData options:0 error:nil] : nil;
        if ([gParsed isKindOfClass:[NSDictionary class]] && [gParsed[@"hardwareMachine"] isKindOfClass:[NSString class]]) {
            prevMachine = gParsed[@"hardwareMachine"];
        } else if (records.lastObject && [records.lastObject[@"hardwareMachine"] isKindOfClass:[NSString class]]) {
            prevMachine = records.lastObject[@"hardwareMachine"];
        }
    }
    TVDeviceProfile *nextProfile = [TVDeviceProfile uniqueRandomProfileAvoidingRecords:records
                                                                       previousMachine:prevMachine];
    printJSON(@{
        @"ok": @YES,
        @"profile": [nextProfile toDictionary]
    });
    return 0;
}

static int cmdGetDevice(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing dataPath"});
        return 1;
    }
    NSString *dataPath = [NSString stringWithUTF8String:argv[2]];
    NSString *profilePath = [dataPath stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
    NSData *data = [NSData dataWithContentsOfFile:profilePath];
    if (!data && [[NSFileManager defaultManager] fileExistsAtPath:kTVGlobalDeviceProfileFile]) {
        NSData *globalData = [NSData dataWithContentsOfFile:kTVGlobalDeviceProfileFile];
        id gParsed = globalData ? [NSJSONSerialization JSONObjectWithData:globalData options:0 error:nil] : nil;
        TVDeviceProfile *gProf = [TVDeviceProfile fromDictionary:gParsed];
        if (gProf && gProf.spoofEnabled && gProf.applyToGlobalSystem) {
            NSString *prefsDir = [profilePath stringByDeletingLastPathComponent];
            [[NSFileManager defaultManager] createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
            [globalData writeToFile:profilePath atomically:YES];
            lchown(prefsDir.fileSystemRepresentation, 501, 501);
            lchown(profilePath.fileSystemRepresentation, 501, 501);
            chmod(profilePath.fileSystemRepresentation, 0644);
            data = globalData;
        }
    }
    id profileJson = [NSNull null];
    if (data) {
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            profileJson = parsed;
        }
    }

    NSString *markerPath = [dataPath stringByAppendingPathComponent:@"Library/Preferences/com.tikvault.tweak_active.json"];
    NSData *markerData = [NSData dataWithContentsOfFile:markerPath];
    id markerJson = [NSNull null];
    if (markerData) {
        id parsedMarker = [NSJSONSerialization JSONObjectWithData:markerData options:0 error:nil];
        if ([parsedMarker isKindOfClass:[NSDictionary class]]) {
            markerJson = parsedMarker;
        }
    }

    printJSON(@{
        @"ok": @YES,
        @"profile": profileJson,
        @"tweakActive": markerJson
    });
    return 0;
}

static int cmdSetDevice(int argc, const char *argv[]) {
    // Args: set-device <dataPath> <bundlePath> <base64Json> [wipeData=1|0]
    if (argc < 5) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: set-device <dataPath> <bundlePath> <base64Json> [wipeData]"});
        return 1;
    }
    NSString *dataPath = [NSString stringWithUTF8String:argv[2]];
    NSString *bundlePath = [NSString stringWithUTF8String:argv[3]];
    NSString *b64 = [NSString stringWithUTF8String:argv[4]];
    BOOL shouldWipe = (argc >= 6) ? (atoi(argv[5]) != 0) : YES;

    NSData *rawJson = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (!rawJson) {
        printJSON(@{@"ok": @NO, @"error": @"Invalid base64 device profile"});
        return 1;
    }

    gHelperStage = "set-device:find-app";
    NSString *normDataPath = normalizeVarPath(dataPath);
    NSString *normBundlePath = normalizeVarPath(bundlePath);
    TVAppModel *matchedApp = nil;
    NSArray<TVAppModel *> *apps = buildScannedApps(NO);
    for (TVAppModel *a in apps) {
        if ((normDataPath.length > 0 && [normalizeVarPath(a.dataContainerPath) isEqualToString:normDataPath]) ||
            (normBundlePath.length > 0 && [normalizeVarPath(a.bundlePath) isEqualToString:normBundlePath])) {
            matchedApp = a;
            break;
        }
    }
    NSString *execFallback = matchedApp.executableName;
    if (execFallback.length == 0 && bundlePath.length > 0) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"Info.plist"]];
        if ([info[@"CFBundleExecutable"] isKindOfClass:[NSString class]]) {
            execFallback = info[@"CFBundleExecutable"];
        }
    }

    gHelperStage = "set-device:kill-target";
    killProcessesMatchingPrefix(matchedApp.bundlePath ?: bundlePath, execFallback);

    if (shouldWipe) {
        gHelperStage = "set-device:wipe-target";
        if (dataPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:dataPath]) {
            wipeContainerPreservingMetadata(dataPath, nil);
            ensureDefaultContainerDirs(dataPath);
            chownRecursive(dataPath, 501, 501);
        }
        for (TVAppGroupInfo *g in matchedApp.appGroups) {
            if (g.containerPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:g.containerPath]) {
                wipeContainerPreservingMetadata(g.containerPath, nil);
                chownRecursive(g.containerPath, 501, 501);
            }
        }
        if (matchedApp.bundleIdentifier.length > 0) {
            wipeMobileLibraryPathsForBundleID(matchedApp.bundleIdentifier);
        }
        wipeSafariDataInternal(NO);
        refreshPreferencesDaemon();
    }

    gHelperStage = "set-device:write-profile";
    NSString *prefsDir = [dataPath stringByAppendingPathComponent:@"Library/Preferences"];
    [[NSFileManager defaultManager] createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dest = [dataPath stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
    NSError *err = nil;
    if (![rawJson writeToFile:dest options:NSDataWritingAtomic error:&err]) {
        printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Cannot write device profile"});
        return 1;
    }
    lchown(prefsDir.fileSystemRepresentation, 501, 501);
    lchown(dest.fileSystemRepresentation, 501, 501);
    chmod(dest.fileSystemRepresentation, 0644);

    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:rawJson options:0 error:nil];
    TVDeviceProfile *profile = [TVDeviceProfile fromDictionary:parsed];
    syncGlobalAndSafariProfile(rawJson, profile ? profile.applyToGlobalSystem : YES);
    if (profile && profile.spoofEnabled) {
        recordUsedDeviceProfile(profile);
    }

    NSMutableDictionary *outDict = [NSMutableDictionary dictionaryWithDictionary:@{
        @"ok": @YES,
        @"wiped": @(shouldWipe)
    }];
    if (shouldWipe && matchedApp) {
        gHelperStage = "set-device:keychain-query";
        NSArray<NSString *> *discoveredGroups = queryKeychainGroups(matchedApp.bundleIdentifier, extraKeychainTermsForApp(matchedApp));
        outDict[@"kcRequest"] = @{
            @"app": [matchedApp toDictionary],
            @"discoveredGroups": discoveredGroups
        };
    }

    printJSON(outDict);
    return 0;
}

static int cmdClearDevice(int argc, const char *argv[]) {
    if (argc < 4) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: clear-device <dataPath> <bundlePath>"});
        return 1;
    }
    NSString *dataPath = [NSString stringWithUTF8String:argv[2]];
    NSString *bundlePath = [NSString stringWithUTF8String:argv[3]];
    NSString *dest = [dataPath stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
    [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
    if (bundlePath.length > 0) {
        killProcessesMatchingPrefix(bundlePath, nil);
    }
    syncGlobalAndSafariProfile(nil, NO);
    printJSON(@{@"ok": @YES});
    return 0;
}

static int cmdListBackups(int argc, const char *argv[]) {
    NSString *filterBundle = (argc >= 3) ? [NSString stringWithUTF8String:argv[2]] : @"";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<TVBackupModel *> *list = [NSMutableArray array];

    if ([fm fileExistsAtPath:kTVBackupsRootDir]) {
        NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:kTVBackupsRootDir error:nil];
        for (NSString *dirName in dirs) {
            if ([dirName hasPrefix:@"."]) continue;
            NSString *fullDir = [kTVBackupsRootDir stringByAppendingPathComponent:dirName];
            NSData *data = [NSData dataWithContentsOfFile:[fullDir stringByAppendingPathComponent:kTVBackupManifestFile]];
            if (!data) continue;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            TVBackupModel *m = [TVBackupModel fromDictionary:json directoryPath:fullDir];
            if (!m) continue;
            if (filterBundle.length == 0 || [m.bundleIdentifier isEqualToString:filterBundle]) {
                if (m.sizeBytes == 0) m.sizeBytes = directorySizeBytes(fullDir);
                [list addObject:m];
            }
        }
    }

    [list sortUsingComparator:^NSComparisonResult(TVBackupModel *a, TVBackupModel *b) {
        if (a.createdTimestamp > b.createdTimestamp) return NSOrderedAscending;
        if (a.createdTimestamp < b.createdTimestamp) return NSOrderedDescending;
        return [a.profileName localizedCaseInsensitiveCompare:b.profileName];
    }];

    NSMutableArray<NSDictionary *> *dicts = [NSMutableArray arrayWithCapacity:list.count];
    for (TVBackupModel *m in list) {
        [dicts addObject:[m toDictionary]];
    }
    printJSON(@{@"ok": @YES, @"backups": dicts});
    return 0;
}

static TVDeviceProfile *realHardwareProfileSnapshot(void) {
    TVDeviceProfile *p = [[TVDeviceProfile alloc] init];
    p.spoofEnabled = NO;
    p.applyToGlobalSystem = NO;

    struct utsname u;
    memset(&u, 0, sizeof(u));
    NSString *machine = @"iPhone";
    NSString *nodeName = @"iPhone";
    if (uname(&u) == 0) {
        if (strlen(u.machine) > 0) machine = [NSString stringWithUTF8String:u.machine];
        if (strlen(u.nodename) > 0) nodeName = [NSString stringWithUTF8String:u.nodename];
    }
    p.hardwareMachine = machine;
    p.deviceName = nodeName;
    p.marketingName = machine;
    for (TVDevicePreset *preset in [TVDeviceProfile allDevicePresets]) {
        if ([preset.hardwareMachine isEqualToString:machine]) {
            p.marketingName = preset.marketingName;
            p.hardwareModel = preset.hardwareModel;
            break;
        }
    }

    NSDictionary *sysVerDict = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"];
    if ([sysVerDict isKindOfClass:[NSDictionary class]]) {
        if ([sysVerDict[@"ProductVersion"] isKindOfClass:[NSString class]]) {
            p.systemVersion = sysVerDict[@"ProductVersion"];
        }
        if ([sysVerDict[@"ProductBuildVersion"] isKindOfClass:[NSString class]]) {
            p.buildVersion = sysVerDict[@"ProductBuildVersion"];
        }
    }
    return p;
}

static int cmdQuickBackup(int argc, const char *argv[]) {
    // Args: quick-backup <bundleID> <profileName> <includeCaches:0|1> [optionalDeviceB64]
    if (argc < 5) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: quick-backup <bundleID> <profileName> <includeCaches>"});
        return 1;
    }
    NSString *bundleID = [NSString stringWithUTF8String:argv[2]];
    NSString *profileName = [[NSString stringWithUTF8String:argv[3]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (profileName.length == 0) profileName = @"TikTok Profile";
    BOOL includeCaches = atoi(argv[4]) != 0;

    TVAppModel *app = findAppByBundleID(bundleID);
    if (!app || app.dataContainerPath.length == 0) {
        printJSON(@{@"ok": @NO, @"error": @"Không tìm thấy app hoặc app chưa mở lần đầu."});
        return 1;
    }

    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found"});
        return 1;
    }

    gHelperStage = "quick-backup:kill";
    killProcessesMatchingPrefix(app.bundlePath, app.executableName);

    NSString *backupID = [[NSUUID UUID] UUIDString];
    NSString *outDir = [kTVBackupsRootDir stringByAppendingPathComponent:backupID];
    NSString *groupsOutDir = [outDir stringByAppendingPathComponent:kTVBackupAppGroupsDir];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dirErr = nil;
    if (!ensureDirRecursive(groupsOutDir, &dirErr)) {
        printJSON(@{@"ok": @NO, @"error": dirErr ?: @"Cannot create backup dir"});
        return 1;
    }

    // 1) Archive App Data
    NSString *dataArchive = [outDir stringByAppendingPathComponent:kTVBackupDataArchive];
    NSString *tarErr = nil;
    if (!archiveDirectoryReliable(tarBin, app.dataContainerPath, dataArchive, includeCaches, &tarErr)) {
        printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Backup data lỗi: %@", tarErr ?: @"Không xác định"]});
        return 1;
    }

    // 2) Archive App Groups
    NSMutableArray<NSString *> *groupIDs = [NSMutableArray array];
    for (TVAppGroupInfo *g in app.appGroups) {
        if (g.groupIdentifier.length == 0 || g.containerPath.length == 0 || ![fm fileExistsAtPath:g.containerPath]) continue;
        NSString *gArchive = [groupsOutDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.tar.gz", sanitizeGroupFilename(g.groupIdentifier)]];
        if (archiveDirectoryReliable(tarBin, g.containerPath, gArchive, includeCaches, nil)) {
            [groupIDs addObject:g.groupIdentifier];
        }
    }

    // 2.5) Archive Safari Data Container alongside TikTok
    killProcessesMatchingPrefix(nil, @"MobileSafari");
    killProcessesMatchingPrefix(nil, @"SafariViewService");
    NSString *safariData = findSafariDataPath();
    if (safariData.length > 0 && [fm fileExistsAtPath:safariData]) {
        NSString *safariArchive = [outDir stringByAppendingPathComponent:kTVBackupSafariArchive];
        archiveDirectoryReliable(tarBin, safariData, safariArchive, includeCaches, nil);
    }

    // 3) Snapshot Device Profile attached to this app (container -> global -> optional UI -> real hardware)
    TVDeviceProfile *devProfile = nil;
    NSString *devSrc = [app.dataContainerPath stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
    NSData *devData = [NSData dataWithContentsOfFile:devSrc];
    if (!devData && [fm fileExistsAtPath:kTVGlobalDeviceProfileFile]) {
        devData = [NSData dataWithContentsOfFile:kTVGlobalDeviceProfileFile];
    }
    if (devData) {
        NSDictionary *devDict = [NSJSONSerialization JSONObjectWithData:devData options:0 error:nil];
        devProfile = [TVDeviceProfile fromDictionary:devDict];
    }
    if (!devProfile && argc >= 6 && strlen(argv[5]) > 0) {
        NSString *optB64 = [NSString stringWithUTF8String:argv[5]];
        NSData *optRaw = [[NSData alloc] initWithBase64EncodedString:optB64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
        NSDictionary *optDict = optRaw ? [NSJSONSerialization JSONObjectWithData:optRaw options:0 error:nil] : nil;
        TVDeviceProfile *optProf = [TVDeviceProfile fromDictionary:optDict];
        if (optProf && optProf.spoofEnabled) {
            devProfile = optProf;
            devData = optRaw;
        }
    }
    if (!devProfile) {
        devProfile = realHardwareProfileSnapshot();
        devData = [NSJSONSerialization dataWithJSONObject:[devProfile toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    }
    if (devData.length > 0) {
        [devData writeToFile:[outDir stringByAppendingPathComponent:kTVBackupDeviceProfileFile] atomically:YES];
        if (devProfile.spoofEnabled && ![fm fileExistsAtPath:devSrc]) {
            NSString *prefsDir = [devSrc stringByDeletingLastPathComponent];
            [fm createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
            [devData writeToFile:devSrc atomically:YES];
            lchown(prefsDir.fileSystemRepresentation, 501, 501);
            lchown(devSrc.fileSystemRepresentation, 501, 501);
            chmod(devSrc.fileSystemRepresentation, 0644);
        }
    }

    // 4) Discover keychain groups as root and prepare request for non-setuid tikvault-kc
    NSMutableArray<NSString *> *extraTerms = [NSMutableArray arrayWithArray:extraKeychainTermsForApp(app)];
    [extraTerms addObjectsFromArray:groupIDs];
    NSArray<NSString *> *discoveredGroups = queryKeychainGroups(app.bundleIdentifier, extraTerms);

    NSDate *now = [NSDate date];
    NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
    TVBackupModel *model = [[TVBackupModel alloc] init];
    model.backupID = backupID;
    model.profileName = profileName;
    model.bundleIdentifier = app.bundleIdentifier;
    model.appName = app.displayName;
    model.appVersion = app.version;
    model.createdAtISO = [iso stringFromDate:now];
    model.createdTimestamp = [now timeIntervalSince1970];
    model.includeCaches = includeCaches;
    model.appGroupCount = groupIDs.count;
    model.keychainItemCount = 0;
    model.appGroupIdentifiers = groupIDs;
    model.deviceProfile = devProfile;
    model.directoryPath = outDir;
    model.sizeBytes = directorySizeBytes(outDir);

    NSString *manifestPath = [outDir stringByAppendingPathComponent:kTVBackupManifestFile];
    NSData *mData = [NSJSONSerialization dataWithJSONObject:[model toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    [mData writeToFile:manifestPath atomically:YES];
    recordUsedDeviceProfile(devProfile);

    lchown(kTVBackupsRootDir.fileSystemRepresentation, 501, 501);
    chownRecursive(outDir, 501, 501);

    printJSON(@{
        @"ok": @YES,
        @"backup": [model toDictionary],
        @"kcRequest": @{
            @"app": [app toDictionary],
            @"discoveredGroups": discoveredGroups,
            @"keychainFile": [outDir stringByAppendingPathComponent:kTVBackupKeychainFile],
            @"manifestFile": manifestPath
        }
    });
    return 0;
}

static int cmdQuickRestore(int argc, const char *argv[]) {
    // Args: quick-restore <backupID> [targetBundleID]
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Usage: quick-restore <backupID> [targetBundleID]"});
        return 1;
    }
    NSString *backupID = [NSString stringWithUTF8String:argv[2]];
    NSString *backupDir = [kTVBackupsRootDir stringByAppendingPathComponent:backupID];
    NSData *mData = [NSData dataWithContentsOfFile:[backupDir stringByAppendingPathComponent:kTVBackupManifestFile]];
    if (!mData) {
        printJSON(@{@"ok": @NO, @"error": @"Không tìm thấy manifest bản backup."});
        return 1;
    }
    NSDictionary *mJson = [NSJSONSerialization JSONObjectWithData:mData options:0 error:nil];
    TVBackupModel *backup = [TVBackupModel fromDictionary:mJson directoryPath:backupDir];
    if (!backup) {
        printJSON(@{@"ok": @NO, @"error": @"Dữ liệu backup không hợp lệ."});
        return 1;
    }

    NSString *targetBundleID = (argc >= 4 && strlen(argv[3]) > 0)
        ? [NSString stringWithUTF8String:argv[3]]
        : backup.bundleIdentifier;

    TVAppModel *app = findAppByBundleID(targetBundleID);
    if (!app || app.dataContainerPath.length == 0) {
        printJSON(@{@"ok": @NO, @"error": @"Không tìm thấy app đích hoặc app chưa mở lần đầu."});
        return 1;
    }

    NSString *tarBin = findTarBinary();
    if (!tarBin) {
        printJSON(@{@"ok": @NO, @"error": @"tar binary not found"});
        return 1;
    }

    gHelperStage = "quick-restore:kill";
    killProcessesMatchingPrefix(app.bundlePath, app.executableName);

    gHelperStage = "quick-restore:extract-data:wipe";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataArchive = [backupDir stringByAppendingPathComponent:kTVBackupDataArchive];
    if ([fm fileExistsAtPath:dataArchive]) {
        wipeContainerPreservingMetadata(app.dataContainerPath, nil);
        gHelperStage = "quick-restore:extract-data:tar";
        NSString *tarErr = nil;
        if (!extractArchiveReliable(tarBin, dataArchive, app.dataContainerPath, &tarErr)) {
            printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Restore data lỗi: %@", tarErr ?: @""]});
            return 1;
        }
        gHelperStage = "quick-restore:extract-data:dirs";
        ensureDefaultContainerDirs(app.dataContainerPath);
        gHelperStage = "quick-restore:extract-data:chown";
        chownRecursive(app.dataContainerPath, 501, 501);
    }

    gHelperStage = "quick-restore:extract-groups";
    NSString *groupsDir = [backupDir stringByAppendingPathComponent:kTVBackupAppGroupsDir];
    for (TVAppGroupInfo *g in app.appGroups) {
        if (g.containerPath.length == 0 || ![fm fileExistsAtPath:g.containerPath]) continue;
        NSString *gArchive = [groupsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.tar.gz", sanitizeGroupFilename(g.groupIdentifier)]];
        if (![fm fileExistsAtPath:gArchive]) continue;
        wipeContainerPreservingMetadata(g.containerPath, nil);
        if (extractArchiveReliable(tarBin, gArchive, g.containerPath, nil)) {
            chownRecursive(g.containerPath, 501, 501);
        }
    }

    gHelperStage = "quick-restore:extract-safari";
    NSString *safariArchive = [backupDir stringByAppendingPathComponent:kTVBackupSafariArchive];
    NSString *safariData = findSafariDataPath();
    if (safariData.length > 0 && [fm fileExistsAtPath:safariArchive]) {
        killProcessesMatchingPrefix(nil, @"MobileSafari");
        killProcessesMatchingPrefix(nil, @"SafariViewService");
        wipeContainerPreservingMetadata(safariData, nil);
        if (extractArchiveReliable(tarBin, safariArchive, safariData, nil)) {
            ensureDefaultContainerDirs(safariData);
            chownRecursive(safariData, 501, 501);
        }
    }

    gHelperStage = "quick-restore:device-profile";
    // Restore device profile associated with this backup (or clear if backup was from unspoofed device)
    NSString *targetDevPath = [app.dataContainerPath stringByAppendingPathComponent:kTVContainerDeviceProfileRelPath];
    NSString *bakDevPath = [backupDir stringByAppendingPathComponent:kTVBackupDeviceProfileFile];
    [fm removeItemAtPath:[app.dataContainerPath stringByAppendingPathComponent:@"Library/Preferences/com.tikvault.tweak_active.json"] error:nil];

    TVDeviceProfile *restoredProfile = nil;
    NSData *restoredDevData = nil;
    if ([fm fileExistsAtPath:bakDevPath]) {
        NSData *devData = [NSData dataWithContentsOfFile:bakDevPath];
        NSDictionary *devDict = devData ? [NSJSONSerialization JSONObjectWithData:devData options:0 error:nil] : nil;
        restoredProfile = [TVDeviceProfile fromDictionary:devDict];
        restoredDevData = devData;
    } else if (backup.deviceProfile) {
        restoredProfile = backup.deviceProfile;
        restoredDevData = [NSJSONSerialization dataWithJSONObject:[restoredProfile toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    }

    if (restoredProfile && restoredProfile.spoofEnabled && restoredDevData.length > 0) {
        NSString *prefsDir = [targetDevPath stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
        [restoredDevData writeToFile:targetDevPath atomically:YES];
        lchown(prefsDir.fileSystemRepresentation, 501, 501);
        lchown(targetDevPath.fileSystemRepresentation, 501, 501);
        chmod(targetDevPath.fileSystemRepresentation, 0644);
        syncGlobalAndSafariProfile(restoredDevData, restoredProfile.applyToGlobalSystem);
    } else {
        [fm removeItemAtPath:targetDevPath error:nil];
        syncGlobalAndSafariProfile(nil, NO);
    }

    gHelperStage = "quick-restore:keychain-query";
    NSArray<NSString *> *discoveredGroups = queryKeychainGroups(app.bundleIdentifier, extraKeychainTermsForApp(app));

    refreshPreferencesDaemon();

    gHelperStage = "quick-restore:update-manifest";
    NSDate *now = [NSDate date];
    NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
    backup.restoreCount += 1;
    backup.lastRestoredTimestamp = [now timeIntervalSince1970];
    backup.lastRestoredAtISO = [iso stringFromDate:now];
    NSString *manifestPath = [backupDir stringByAppendingPathComponent:kTVBackupManifestFile];
    NSData *updatedManifest = [NSJSONSerialization dataWithJSONObject:[backup toDictionary] options:NSJSONWritingPrettyPrinted error:nil];
    if (updatedManifest.length > 0) {
        [updatedManifest writeToFile:manifestPath atomically:YES];
        lchown(manifestPath.fileSystemRepresentation, 501, 501);
        chmod(manifestPath.fileSystemRepresentation, 0644);
    }

    gHelperStage = "quick-restore:done";
    printJSON(@{
        @"ok": @YES,
        @"bundleIdentifier": app.bundleIdentifier,
        @"restoredDevice": @(restoredProfile != nil && restoredProfile.spoofEnabled),
        @"restoredProfile": restoredProfile ? [restoredProfile toDictionary] : [NSNull null],
        @"restoreCount": @(backup.restoreCount),
        @"lastRestoredTimestamp": @(backup.lastRestoredTimestamp),
        @"lastRestoredAtISO": backup.lastRestoredAtISO ?: @"",
        @"kcRequest": @{
            @"app": [app toDictionary],
            @"discoveredGroups": discoveredGroups,
            @"keychainFile": [backupDir stringByAppendingPathComponent:kTVBackupKeychainFile]
        }
    });
    return 0;
}

static int cmdQuickWipe(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing bundleID"});
        return 1;
    }
    NSString *bundleID = [NSString stringWithUTF8String:argv[2]];
    TVAppModel *app = findAppByBundleID(bundleID);
    if (!app || app.dataContainerPath.length == 0) {
        printJSON(@{@"ok": @NO, @"error": @"Không tìm thấy app hoặc app chưa mở lần đầu."});
        return 1;
    }

    gHelperStage = "quick-wipe:kill";
    killProcessesMatchingPrefix(app.bundlePath, app.executableName);
    gHelperStage = "quick-wipe:data";
    wipeContainerPreservingMetadata(app.dataContainerPath, nil);
    ensureDefaultContainerDirs(app.dataContainerPath);
    chownRecursive(app.dataContainerPath, 501, 501);

    gHelperStage = "quick-wipe:groups";
    for (TVAppGroupInfo *g in app.appGroups) {
        if (g.containerPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:g.containerPath]) {
            wipeContainerPreservingMetadata(g.containerPath, nil);
            chownRecursive(g.containerPath, 501, 501);
        }
    }
    wipeMobileLibraryPathsForBundleID(app.bundleIdentifier);
    wipeSafariDataInternal(YES);

    NSArray<NSString *> *discoveredGroups = queryKeychainGroups(app.bundleIdentifier, extraKeychainTermsForApp(app));

    refreshPreferencesDaemon();

    printJSON(@{
        @"ok": @YES,
        @"kcRequest": @{
            @"app": [app toDictionary],
            @"discoveredGroups": discoveredGroups
        }
    });
    return 0;
}

static int cmdWipeKeychainDB(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing kcRequest"});
        return 1;
    }
    NSString *b64 = [NSString stringWithUTF8String:argv[2]];
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    NSDictionary *req = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
    if (![req isKindOfClass:[NSDictionary class]]) {
        printJSON(@{@"ok": @NO, @"error": @"Invalid kcRequest"});
        return 1;
    }
    TVAppModel *app = [TVAppModel fromDictionary:req[@"app"]];
    NSArray<NSString *> *groups = [req[@"discoveredGroups"] isKindOfClass:[NSArray class]] ? req[@"discoveredGroups"] : @[];
    NSInteger deleted = wipeKeychainDBForApp(app, groups);
    printJSON(@{@"ok": @YES, @"deleted": @(deleted)});
    return 0;
}

static int cmdGetChannels(void) {
    NSData *data = [NSData dataWithContentsOfFile:kTVChannelsFile];
    id arr = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    printJSON(@{
        @"ok": @YES,
        @"channels": [arr isKindOfClass:[NSArray class]] ? arr : @[]
    });
    return 0;
}

static int cmdSaveChannels(int argc, const char *argv[]) {
    if (argc < 3) {
        printJSON(@{@"ok": @NO, @"error": @"Missing base64 channels payload"});
        return 1;
    }
    NSString *b64 = [NSString stringWithUTF8String:argv[2]];
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    id parsed = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
    if (![parsed isKindOfClass:[NSArray class]]) {
        printJSON(@{@"ok": @NO, @"error": @"Invalid channels JSON array"});
        return 1;
    }
    NSString *dirErr = nil;
    if (!ensureDirRecursive(kTVBackupsRootDir, &dirErr)) {
        printJSON(@{@"ok": @NO, @"error": dirErr ?: @"Cannot create root dir"});
        return 1;
    }
    lchown(kTVBackupsRootDir.fileSystemRepresentation, 501, 501);
    NSError *err = nil;
    if (![raw writeToFile:kTVChannelsFile options:NSDataWritingAtomic error:&err]) {
        printJSON(@{@"ok": @NO, @"error": err.localizedDescription ?: @"Cannot save channels"});
        return 1;
    }
    lchown(kTVChannelsFile.fileSystemRepresentation, 501, 501);
    chmod(kTVChannelsFile.fileSystemRepresentation, 0644);
    printJSON(@{@"ok": @YES, @"count": @([(NSArray *)parsed count])});
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        signal(SIGABRT, crashSignalHandler);
        signal(SIGSEGV, crashSignalHandler);
        signal(SIGBUS, crashSignalHandler);
        setuid(0);
        setgid(0);

        @try {
            if (argc < 2) {
                printJSON(@{@"ok": @NO, @"error": @"No command specified"});
                return 1;
            }

            NSString *cmd = [NSString stringWithUTF8String:argv[1]];
            if ([cmd isEqualToString:@"scan"]) {
                return cmdScan(argc, argv);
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
            } else if ([cmd isEqualToString:@"get-device"]) {
                return cmdGetDevice(argc, argv);
            } else if ([cmd isEqualToString:@"set-device"]) {
                return cmdSetDevice(argc, argv);
            } else if ([cmd isEqualToString:@"clear-device"]) {
                return cmdClearDevice(argc, argv);
            } else if ([cmd isEqualToString:@"list-backups"]) {
                return cmdListBackups(argc, argv);
            } else if ([cmd isEqualToString:@"quick-backup"]) {
                return cmdQuickBackup(argc, argv);
            } else if ([cmd isEqualToString:@"quick-restore"]) {
                return cmdQuickRestore(argc, argv);
            } else if ([cmd isEqualToString:@"quick-wipe"]) {
                return cmdQuickWipe(argc, argv);
            } else if ([cmd isEqualToString:@"clear-safari"]) {
                return cmdClearSafari();
            } else if ([cmd isEqualToString:@"wipe-kc-db"]) {
                return cmdWipeKeychainDB(argc, argv);
            } else if ([cmd isEqualToString:@"get-channels"]) {
                return cmdGetChannels();
            } else if ([cmd isEqualToString:@"save-channels"]) {
                return cmdSaveChannels(argc, argv);
            } else if ([cmd isEqualToString:@"unique-device"]) {
                return cmdUniqueDevice(argc, argv);
            } else {
                printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Unknown command: %@", cmd]});
                return 1;
            }
        } @catch (NSException *ex) {
            printJSON(@{
                @"ok": @NO,
                @"error": [NSString stringWithFormat:@"Exception [%s]: %@ - %@", gHelperStage, ex.name ?: @"", ex.reason ?: @""]
            });
            return 1;
        }
    }
}
