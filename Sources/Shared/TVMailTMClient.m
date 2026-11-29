#import "TVMailTMClient.h"
#import "TVChannelModel.h"
#include <stdlib.h>

static NSString *const kTVMailTMBaseURL = @"https://api.mail.tm";

@implementation TVMailTMClient

+ (NSURLSession *)session {
    static NSURLSession *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 15.0;
        cfg.timeoutIntervalForResource = 20.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        shared = [NSURLSession sessionWithConfiguration:cfg];
    });
    return shared;
}

+ (NSMutableURLRequest *)requestWithPath:(NSString *)path method:(NSString *)method token:(nullable NSString *)token {
    NSURL *url = [NSURL URLWithString:[kTVMailTMBaseURL stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    [req setValue:@"application/ld+json, application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"https://mail.tm" forHTTPHeaderField:@"Origin"];
    [req setValue:@"https://mail.tm/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.5 Mobile/15E148 Safari/604.1"
forHTTPHeaderField:@"User-Agent"];
    if (token.length > 0) {
        [req setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

+ (void)finishOnMain:(void (^)(NSString * _Nullable, NSString * _Nullable, NSString * _Nullable, NSString * _Nullable))completion
                code:(nullable NSString *)code
             subject:(nullable NSString *)subject
             preview:(nullable NSString *)preview
               error:(nullable NSString *)errorMsg {
    if (!completion) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(code, subject, preview, errorMsg);
    });
}

+ (void)fetchActiveDomains:(void (^)(NSArray<NSString *> *domains, NSString * _Nullable err))completion {
    NSMutableURLRequest *req = [self requestWithPath:@"/domains" method:@"GET" token:nil];
    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            completion(@[], err.localizedDescription);
            return;
        }
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *items = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            items = [json[@"hydra:member"] isKindOfClass:[NSArray class]] ? json[@"hydra:member"] : json[@"member"];
        } else if ([json isKindOfClass:[NSArray class]]) {
            items = json;
        }
        NSMutableArray<NSString *> *domains = [NSMutableArray array];
        for (id item in items) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                NSString *d = item[@"domain"];
                BOOL active = item[@"isActive"] ? [item[@"isActive"] boolValue] : YES;
                BOOL priv = item[@"isPrivate"] ? [item[@"isPrivate"] boolValue] : NO;
                if ([d isKindOfClass:[NSString class]] && d.length > 0 && active && !priv) {
                    [domains addObject:d.lowercaseString];
                }
            }
        }
        completion(domains, nil);
    }] resume];
}

+ (void)requestTokenForEmail:(NSString *)email
                    password:(NSString *)password
                  completion:(void (^)(NSString * _Nullable token, NSInteger status, NSString * _Nullable detail))completion {
    NSMutableURLRequest *req = [self requestWithPath:@"/token" method:@"POST" token:nil];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"address": email,
        @"password": password
    } options:0 error:nil];

    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            completion(nil, -1, err.localizedDescription);
            return;
        }
        NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *token = [json isKindOfClass:[NSDictionary class]] ? json[@"token"] : nil;
        if (status < 400 && [token isKindOfClass:[NSString class]] && token.length > 0) {
            completion(token, status, nil);
            return;
        }
        NSString *detail = [json isKindOfClass:[NSDictionary class]] ? (json[@"message"] ?: json[@"detail"]) : nil;
        completion(nil, status, detail);
    }] resume];
}

+ (void)fetchLatestCodeForEmail:(NSString *)email
                       password:(NSString *)password
                     completion:(void (^)(NSString * _Nullable code,
                                          NSString * _Nullable subject,
                                          NSString * _Nullable preview,
                                          NSString * _Nullable errorMsg))completion {
    NSString *cleanEmail = [[email stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *cleanPass = [password stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanEmail.length == 0 || cleanPass.length == 0) {
        [self finishOnMain:completion code:nil subject:nil preview:nil error:@"Thiếu Email hoặc Mật khẩu mail.tm"];
        return;
    }

    [self requestTokenForEmail:cleanEmail password:cleanPass completion:^(NSString *token, NSInteger status, NSString *detail) {
        if (token.length > 0) {
            [self fetchMessagesWithToken:token completion:completion];
            return;
        }
        if (status == -1) {
            [self finishOnMain:completion code:nil subject:nil preview:nil error:[NSString stringWithFormat:@"Lỗi mạng mail.tm: %@", detail ?: @"Không kết nối được"]];
            return;
        }

        NSString *domain = [[cleanEmail componentsSeparatedByString:@"@"] lastObject] ?: @"";
        [self fetchActiveDomains:^(NSArray<NSString *> *activeDomains, NSString *domErr) {
            BOOL domainActive = domain.length > 0 && [activeDomains containsObject:domain];
            BOOL isDeletedMsg = [detail.lowercaseString containsString:@"no longer exists"];
            if (domainActive && !isDeletedMsg) {
                // Attempt auto-registration if account wasn't created yet on active domain
                NSMutableURLRequest *regReq = [self requestWithPath:@"/accounts" method:@"POST" token:nil];
                [regReq setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
                regReq.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"address": cleanEmail, @"password": cleanPass} options:0 error:nil];
                [[[self session] dataTaskWithRequest:regReq completionHandler:^(NSData *rdata, NSURLResponse *rresp, NSError *rerr) {
                    NSInteger rStatus = [rresp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)rresp).statusCode : 0;
                    if (!rerr && rStatus < 400) {
                        [self requestTokenForEmail:cleanEmail password:cleanPass completion:^(NSString *tok2, NSInteger st2, NSString *det2) {
                            if (tok2.length > 0) {
                                [self fetchMessagesWithToken:tok2 completion:completion];
                            } else {
                                [self finishOnMain:completion code:nil subject:nil preview:nil error:det2 ?: @"Không lấy được token mail.tm"];
                            }
                        }];
                    } else {
                        [self finishOnMain:completion
                                      code:nil
                                   subject:nil
                                   preview:nil
                                     error:[NSString stringWithFormat:@"Sai mật khẩu hoặc mail đã tồn tại (%ld): %@", (long)status, detail ?: @""]];
                    }
                }] resume];
                return;
            }

            NSString *msg;
            if (isDeletedMsg) {
                msg = [NSString stringWithFormat:@"Hộp thư %@ đã bị mail.tm xóa/hết hạn trên server (401: %@).\nDomain hoạt động hiện tại: %@.\nMail tạm cũ đã xóa trên mail.tm không thể lấy lại mã.",
                       cleanEmail, detail ?: @"no longer exists", activeDomains.firstObject ?: @"không rõ"];
            } else {
                msg = [NSString stringWithFormat:@"Đăng nhập mail.tm thất bại (%ld): %@", (long)status, detail ?: @"Sai email hoặc mật khẩu"];
            }
            [self finishOnMain:completion code:nil subject:nil preview:nil error:msg];
        }];
    }];
}

+ (void)createFreshAccountWithCompletion:(void (^)(NSString * _Nullable email,
                                                   NSString * _Nullable password,
                                                   NSString * _Nullable errorMsg))completion {
    [self fetchActiveDomains:^(NSArray<NSString *> *domains, NSString *err) {
        if (domains.count == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, nil, err ?: @"Không lấy được danh sách domain mail.tm");
            });
            return;
        }
        NSString *domain = domains.firstObject;
        static NSString *const chars = @"abcdefghijklmnopqrstuvwxyz0123456789";
        NSMutableString *user = [NSMutableString stringWithString:@"tv"];
        for (int i = 0; i < 10; i++) {
            [user appendFormat:@"%C", [chars characterAtIndex:arc4random_uniform((uint32_t)chars.length)]];
        }
        NSString *addr = [NSString stringWithFormat:@"%@@%@", user, domain];
        NSString *pwd = [NSString stringWithFormat:@"Tv%06u!@", 100000 + arc4random_uniform(900000)];

        NSMutableURLRequest *regReq = [self requestWithPath:@"/accounts" method:@"POST" token:nil];
        [regReq setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        regReq.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"address": addr, @"password": pwd} options:0 error:nil];

        [[[self session] dataTaskWithRequest:regReq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *regErr) {
            NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
            if (regErr || status >= 400) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, nil, regErr.localizedDescription ?: [NSString stringWithFormat:@"Tạo mail.tm lỗi (%ld)", (long)status]);
                });
                return;
            }
            [self requestTokenForEmail:addr password:pwd completion:^(NSString *token, NSInteger tStatus, NSString *detail) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (token.length > 0) {
                        completion(addr, pwd, nil);
                    } else {
                        completion(nil, nil, detail ?: @"Xác thực tài khoản mới thất bại");
                    }
                });
            }];
        }] resume];
    }];
}

+ (void)fetchMessagesWithToken:(NSString *)token
                    completion:(void (^)(NSString * _Nullable, NSString * _Nullable, NSString * _Nullable, NSString * _Nullable))completion {
    NSMutableURLRequest *listReq = [self requestWithPath:@"/messages?page=1" method:@"GET" token:token];

    [[[self session] dataTaskWithRequest:listReq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            [self finishOnMain:completion code:nil subject:nil preview:nil error:[NSString stringWithFormat:@"Lỗi đọc hộp thư: %@", err.localizedDescription]];
            return;
        }
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *members = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            if ([json[@"hydra:member"] isKindOfClass:[NSArray class]]) {
                members = json[@"hydra:member"];
            } else if ([json[@"member"] isKindOfClass:[NSArray class]]) {
                members = json[@"member"];
            }
        } else if ([json isKindOfClass:[NSArray class]]) {
            members = json;
        }

        if (members.count == 0) {
            [self finishOnMain:completion code:nil subject:nil preview:nil error:@"Hộp thư mail.tm đang trống (chưa có thư mới)"];
            return;
        }

        NSMutableArray *sorted = [members mutableCopy];
        [sorted sortUsingComparator:^NSComparisonResult(id a, id b) {
            NSString *ca = ([a isKindOfClass:[NSDictionary class]] && [a[@"createdAt"] isKindOfClass:[NSString class]]) ? a[@"createdAt"] : @"";
            NSString *cb = ([b isKindOfClass:[NSDictionary class]] && [b[@"createdAt"] isKindOfClass:[NSString class]]) ? b[@"createdAt"] : @"";
            return [cb compare:ca];
        }];

        NSDictionary *latest = [sorted.firstObject isKindOfClass:[NSDictionary class]] ? sorted.firstObject : nil;
        NSString *msgID = [latest[@"id"] isKindOfClass:[NSString class]] ? latest[@"id"] : @"";
        NSString *subj = [latest[@"subject"] isKindOfClass:[NSString class]] ? latest[@"subject"] : @"";
        NSString *intro = [latest[@"intro"] isKindOfClass:[NSString class]] ? latest[@"intro"] : @"";
        if (msgID.length == 0) {
            NSString *code = [TVChannelModel extractOTPFromSubject:subj intro:intro text:nil html:nil];
            [self finishOnMain:completion code:code subject:subj preview:intro error:code ? nil : @"Không đọc được mã trong thư"];
            return;
        }

        [self fetchMessageDetailWithID:msgID token:token fallbackSubject:subj fallbackIntro:intro completion:completion];
    }] resume];
}

+ (void)fetchMessageDetailWithID:(NSString *)msgID
                           token:(NSString *)token
                 fallbackSubject:(NSString *)fallbackSubj
                   fallbackIntro:(NSString *)fallbackIntro
                      completion:(void (^)(NSString * _Nullable, NSString * _Nullable, NSString * _Nullable, NSString * _Nullable))completion {
    NSMutableURLRequest *msgReq = [self requestWithPath:[NSString stringWithFormat:@"/messages/%@", msgID] method:@"GET" token:token];

    [[[self session] dataTaskWithRequest:msgReq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            NSString *code = [TVChannelModel extractOTPFromSubject:fallbackSubj intro:fallbackIntro text:nil html:nil];
            [self finishOnMain:completion code:code subject:fallbackSubj preview:fallbackIntro error:code ? nil : err.localizedDescription];
            return;
        }
        NSDictionary *detail = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *subj = ([detail isKindOfClass:[NSDictionary class]] && [detail[@"subject"] isKindOfClass:[NSString class]]) ? detail[@"subject"] : fallbackSubj;
        NSString *intro = ([detail isKindOfClass:[NSDictionary class]] && [detail[@"intro"] isKindOfClass:[NSString class]]) ? detail[@"intro"] : fallbackIntro;
        NSString *text = ([detail isKindOfClass:[NSDictionary class]] && [detail[@"text"] isKindOfClass:[NSString class]]) ? detail[@"text"] : @"";

        NSString *htmlStr = @"";
        if ([detail isKindOfClass:[NSDictionary class]]) {
            id rawHtml = detail[@"html"];
            if ([rawHtml isKindOfClass:[NSArray class]]) {
                htmlStr = [(NSArray *)rawHtml componentsJoinedByString:@"\n"];
            } else if ([rawHtml isKindOfClass:[NSString class]]) {
                htmlStr = (NSString *)rawHtml;
            }
        }

        NSString *code = [TVChannelModel extractOTPFromSubject:subj intro:intro text:text html:htmlStr];
        NSString *preview = text.length > 0 ? text : intro;
        if (code.length > 0) {
            [self finishOnMain:completion code:code subject:subj preview:preview error:nil];
        } else {
            [self finishOnMain:completion code:nil subject:subj preview:preview error:[NSString stringWithFormat:@"Không thấy mã OTP trong thư (%@)", subj.length ? subj : @"Không tiêu đề"]];
        }
    }] resume];
}

@end
