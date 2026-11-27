#import <Foundation/Foundation.h>
#import <signal.h>
#import <unistd.h>
#import "../Shared/TVAppModel.h"
#import "../Shared/TVKeychainManager.h"

static const char *gKcStage = "init";

static void kcSignalHandler(int sig) {
    char msg[160];
    int len = snprintf(msg, sizeof(msg), "tikvault-kc crashed with signal %d at stage: %s\n", sig, gKcStage ?: "unknown");
    if (len > 0) {
        write(STDERR_FILENO, msg, (size_t)len);
    }
    _exit(128 + sig);
}

static void printJSON(id obj) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    if (data) {
        NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        printf("%s\n", str.UTF8String);
    } else {
        printf("{\"ok\":false,\"error\":\"JSON serialization failed\"}\n");
    }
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

static NSDictionary *decodeRequest(const char *b64Arg) {
    if (!b64Arg) return nil;
    NSString *b64 = [NSString stringWithUTF8String:b64Arg];
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (!raw) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        signal(SIGABRT, kcSignalHandler);
        signal(SIGSEGV, kcSignalHandler);
        signal(SIGBUS, kcSignalHandler);

        @try {
            if (argc < 3) {
                printJSON(@{@"ok": @NO, @"error": @"Usage: tikvault-kc <export|restore|wipe> <base64Req>"});
                return 1;
            }

            NSString *cmd = [NSString stringWithUTF8String:argv[1]];
            gKcStage = "decode";
            NSDictionary *req = decodeRequest(argv[2]);
            if (!req) {
                printJSON(@{@"ok": @NO, @"error": @"Invalid keychain request payload"});
                return 1;
            }

            TVAppModel *app = [TVAppModel fromDictionary:req[@"app"]];
            if (!app) {
                printJSON(@{@"ok": @NO, @"error": @"Missing app metadata in keychain request"});
                return 1;
            }
            NSArray<NSString *> *discoveredGroups = [req[@"discoveredGroups"] isKindOfClass:[NSArray class]] ? req[@"discoveredGroups"] : @[];
            NSString *kcFile = [req[@"keychainFile"] isKindOfClass:[NSString class]] ? req[@"keychainFile"] : @"";
            NSString *manifestFile = [req[@"manifestFile"] isKindOfClass:[NSString class]] ? req[@"manifestFile"] : @"";

            if ([cmd isEqualToString:@"export"]) {
                if (kcFile.length == 0) {
                    printJSON(@{@"ok": @NO, @"error": @"Missing keychainFile"});
                    return 1;
                }
                gKcStage = "export";
                NSInteger count = 0;
                NSError *err = nil;
                BOOL ok = [TVKeychainManager exportKeychainForApp:app
                                                discoveredGroups:discoveredGroups
                                                          toFile:kcFile
                                                       itemCount:&count
                                                           error:&err];

                if (ok && manifestFile.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:manifestFile]) {
                    gKcStage = "update-manifest";
                    NSData *mData = [NSData dataWithContentsOfFile:manifestFile];
                    NSMutableDictionary *mDict = mData ? [[NSJSONSerialization JSONObjectWithData:mData options:NSJSONReadingMutableContainers error:nil] mutableCopy] : nil;
                    if ([mDict isKindOfClass:[NSMutableDictionary class]]) {
                        mDict[@"keychainItemCount"] = @(count);
                        mDict[@"sizeBytes"] = @(directorySizeBytes([manifestFile stringByDeletingLastPathComponent]));
                        NSData *updated = [NSJSONSerialization dataWithJSONObject:mDict options:NSJSONWritingPrettyPrinted error:nil];
                        [updated writeToFile:manifestFile atomically:YES];
                    }
                }

                printJSON(@{
                    @"ok": @(ok),
                    @"count": @(count),
                    @"error": err ? (err.localizedDescription ?: @"Keychain export error") : @""
                });
                return ok ? 0 : 1;
            } else if ([cmd isEqualToString:@"restore"]) {
                if (kcFile.length == 0) {
                    printJSON(@{@"ok": @NO, @"error": @"Missing keychainFile"});
                    return 1;
                }
                gKcStage = "restore";
                NSInteger count = 0;
                NSError *err = nil;
                BOOL ok = [TVKeychainManager restoreKeychainFromFile:kcFile
                                                             forApp:app
                                                   discoveredGroups:discoveredGroups
                                                      restoredCount:&count
                                                              error:&err];
                printJSON(@{
                    @"ok": @(ok),
                    @"count": @(count),
                    @"error": err ? (err.localizedDescription ?: @"Keychain restore error") : @""
                });
                return ok ? 0 : 1;
            } else if ([cmd isEqualToString:@"wipe"]) {
                gKcStage = "wipe";
                NSInteger count = 0;
                NSError *err = nil;
                BOOL ok = [TVKeychainManager wipeKeychainForApp:app
                                               discoveredGroups:discoveredGroups
                                                   deletedCount:&count
                                                          error:&err];
                printJSON(@{
                    @"ok": @(ok),
                    @"count": @(count),
                    @"error": err ? (err.localizedDescription ?: @"Keychain wipe error") : @""
                });
                return ok ? 0 : 1;
            } else {
                printJSON(@{@"ok": @NO, @"error": [NSString stringWithFormat:@"Unknown kc command: %@", cmd]});
                return 1;
            }
        } @catch (NSException *ex) {
            printJSON(@{
                @"ok": @NO,
                @"error": [NSString stringWithFormat:@"KC Exception [%s]: %@ - %@", gKcStage, ex.name ?: @"", ex.reason ?: @""]
            });
            return 1;
        }
    }
}
