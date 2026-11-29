#import "TVMailTMClient.h"
#import "TVChannelModel.h"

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

+ (void)fetchLatestCodeForEmail:(NSString *)email
                       password:(NSString *)password
                     completion:(void (^)(NSString * _Nullable code,
                                          NSString * _Nullable subject,
                                          NSString * _Nullable preview,
                                          NSString * _Nullable errorMsg))completion {
    NSString *trimmedEmail = [email stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *trimmedPass = [password stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmedEmail.length == 0 || trimmedPass.length == 0) {
        [self finishOnMain:completion code:nil subject:nil preview:nil error:@"Thiếu Email hoặc Mật khẩu mail.tm"];
        return;
    }

    NSURL *tokenURL = [NSURL URLWithString:[kTVMailTMBaseURL stringByAppendingString:@"/token"]];
    NSMutableURLRequest *tokenReq = [NSMutableURLRequest requestWithURL:tokenURL];
    tokenReq.HTTPMethod = @"POST";
    [tokenReq setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [tokenReq setValue:@"application/ld+json, application/json" forHTTPHeaderField:@"Accept"];
    tokenReq.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"address": trimmedEmail,
        @"password": trimmedPass
    } options:0 error:nil];

    [[[self session] dataTaskWithRequest:tokenReq completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) {
            [self finishOnMain:completion code:nil subject:nil preview:nil error:[NSString stringWithFormat:@"Lỗi mạng mail.tm: %@", err.localizedDescription]];
            return;
        }
        NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *token = [json isKindOfClass:[NSDictionary class]] ? json[@"token"] : nil;
        if (status >= 400 || ![token isKindOfClass:[NSString class]] || token.length == 0) {
            NSString *detail = [json isKindOfClass:[NSDictionary class]] ? (json[@"message"] ?: json[@"detail"]) : nil;
            NSString *errMsg = detail.length > 0
                ? [NSString stringWithFormat:@"Đăng nhập mail.tm thất bại (%ld): %@", (long)status, detail]
                : [NSString stringWithFormat:@"Sai email hoặc mật khẩu mail.tm (HTTP %ld)", (long)status];
            [self finishOnMain:completion code:nil subject:nil preview:nil error:errMsg];
            return;
        }

        [self fetchMessagesWithToken:token completion:completion];
    }] resume];
}

+ (void)fetchMessagesWithToken:(NSString *)token
                    completion:(void (^)(NSString * _Nullable, NSString * _Nullable, NSString * _Nullable, NSString * _Nullable))completion {
    NSURL *listURL = [NSURL URLWithString:[kTVMailTMBaseURL stringByAppendingString:@"/messages?page=1"]];
    NSMutableURLRequest *listReq = [NSMutableURLRequest requestWithURL:listURL];
    [listReq setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [listReq setValue:@"application/ld+json, application/json" forHTTPHeaderField:@"Accept"];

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
    NSURL *msgURL = [NSURL URLWithString:[NSString stringWithFormat:@"%@/messages/%@", kTVMailTMBaseURL, msgID]];
    NSMutableURLRequest *msgReq = [NSMutableURLRequest requestWithURL:msgURL];
    [msgReq setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [msgReq setValue:@"application/ld+json, application/json" forHTTPHeaderField:@"Accept"];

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
