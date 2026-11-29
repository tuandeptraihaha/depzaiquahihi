#import "TVChannelModel.h"

@implementation TVChannelModel

- (instancetype)init {
    self = [super init];
    if (self) {
        _channelID = [[NSUUID UUID] UUIDString];
        _tiktokID = @"";
        _tiktokPass = @"";
        _mail = @"";
        _mailPass = @"";
    }
    return self;
}

- (NSDictionary *)toDictionary {
    NSMutableDictionary *d = [@{
        @"channelID": self.channelID ?: [[NSUUID UUID] UUIDString],
        @"tiktokID": self.tiktokID ?: @"",
        @"tiktokPass": self.tiktokPass ?: @"",
        @"mail": self.mail ?: @"",
        @"mailPass": self.mailPass ?: @""
    } mutableCopy];
    if (self.lastOTP.length > 0) d[@"lastOTP"] = self.lastOTP;
    if (self.lastMailSubject.length > 0) d[@"lastMailSubject"] = self.lastMailSubject;
    if (self.note.length > 0) d[@"note"] = self.note;
    return d;
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *tid = [dict[@"tiktokID"] isKindOfClass:[NSString class]] ? dict[@"tiktokID"] : @"";
    NSString *mail = [dict[@"mail"] isKindOfClass:[NSString class]] ? dict[@"mail"] : @"";
    if (tid.length == 0 && mail.length == 0) return nil;

    TVChannelModel *m = [[TVChannelModel alloc] init];
    if ([dict[@"channelID"] isKindOfClass:[NSString class]] && ((NSString *)dict[@"channelID"]).length > 0) {
        m.channelID = dict[@"channelID"];
    }
    m.tiktokID = tid;
    m.tiktokPass = [dict[@"tiktokPass"] isKindOfClass:[NSString class]] ? dict[@"tiktokPass"] : @"";
    m.mail = mail;
    m.mailPass = [dict[@"mailPass"] isKindOfClass:[NSString class]] ? dict[@"mailPass"] : @"";
    m.lastOTP = [dict[@"lastOTP"] isKindOfClass:[NSString class]] ? dict[@"lastOTP"] : nil;
    m.lastMailSubject = [dict[@"lastMailSubject"] isKindOfClass:[NSString class]] ? dict[@"lastMailSubject"] : nil;
    m.note = [dict[@"note"] isKindOfClass:[NSString class]] ? dict[@"note"] : nil;
    return m;
}

+ (NSArray<NSString *> *)splitAccountLine:(NSString *)line {
    for (NSString *sep in @[@"|", @"\t", @";", @":"]) {
        if ([line containsString:sep]) {
            NSArray<NSString *> *rawParts = [line componentsSeparatedByString:sep];
            NSMutableArray<NSString *> *trimmed = [NSMutableArray arrayWithCapacity:rawParts.count];
            for (NSString *p in rawParts) {
                [trimmed addObject:[p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
            }
            if (trimmed.count >= 2) return trimmed;
        }
    }
    NSArray<NSString *> *wsParts = [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *p in wsParts) {
        if (p.length > 0) [nonEmpty addObject:p];
    }
    return nonEmpty;
}

+ (NSArray<TVChannelModel *> *)parseBulkText:(NSString *)rawText {
    if (rawText.length == 0) return @[];
    NSMutableArray<TVChannelModel *> *results = [NSMutableArray array];
    NSArray<NSString *> *lines = [rawText componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *rawLine in lines) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0) continue;

        NSArray<NSString *> *parts = [self splitAccountLine:line];
        if (parts.count >= 4) {
            TVChannelModel *m = [[TVChannelModel alloc] init];
            m.tiktokID = parts[0];
            m.tiktokPass = parts[1];
            m.mail = parts[2];
            m.mailPass = parts[3];
            if (parts.count >= 5) {
                NSArray *tail = [parts subarrayWithRange:NSMakeRange(4, parts.count - 4)];
                m.note = [tail componentsJoinedByString:@" "];
            }
            [results addObject:m];
        } else if (parts.count == 3) {
            TVChannelModel *m = [[TVChannelModel alloc] init];
            m.tiktokID = parts[0];
            m.tiktokPass = parts[1];
            m.mail = parts[2];
            m.mailPass = @"";
            [results addObject:m];
        } else if (parts.count == 2) {
            TVChannelModel *m = [[TVChannelModel alloc] init];
            if ([parts[0] containsString:@"@"]) {
                m.tiktokID = parts[0];
                m.mail = parts[0];
                m.mailPass = parts[1];
            } else {
                m.tiktokID = parts[0];
                m.tiktokPass = parts[1];
            }
            [results addObject:m];
        }
    }
    return results;
}

+ (NSString *)stripHTMLTags:(NSString *)html {
    if (html.length == 0) return @"";
    NSString *cleaned = html;
    NSRegularExpression *styleRe = [NSRegularExpression regularExpressionWithPattern:@"<(style|script)[^>]*>[\\s\\S]*?</\\1>"
                                                                             options:NSRegularExpressionCaseInsensitive
                                                                               error:nil];
    if (styleRe) {
        cleaned = [styleRe stringByReplacingMatchesInString:cleaned options:0 range:NSMakeRange(0, cleaned.length) withTemplate:@" "];
    }
    NSRegularExpression *tagRe = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil];
    if (tagRe) {
        cleaned = [tagRe stringByReplacingMatchesInString:cleaned options:0 range:NSMakeRange(0, cleaned.length) withTemplate:@" "];
    }
    return cleaned;
}

+ (nullable NSString *)firstCodeInString:(NSString *)str {
    if (str.length == 0) return nil;

    // 1) Prefer 6-digit verification code (TikTok standard OTP)
    NSRegularExpression *sixRe = [NSRegularExpression regularExpressionWithPattern:@"(?<![0-9])([0-9]{6})(?![0-9])" options:0 error:nil];
    if (sixRe) {
        NSTextCheckingResult *m = [sixRe firstMatchInString:str options:0 range:NSMakeRange(0, str.length)];
        if (m && m.numberOfRanges > 1) {
            return [str substringWithRange:[m rangeAtIndex:1]];
        }
    }

    // 2) Fallback: 4-8 digit OTP near code/verification phrasing
    NSRegularExpression *ctxRe = [NSRegularExpression regularExpressionWithPattern:@"(?:code|otp|mã|verify|verification|xác minh|xac minh)[^0-9]{0,24}([0-9]{4,8})(?![0-9])"
                                                                           options:NSRegularExpressionCaseInsensitive
                                                                             error:nil];
    if (ctxRe) {
        NSTextCheckingResult *m = [ctxRe firstMatchInString:str options:0 range:NSMakeRange(0, str.length)];
        if (m && m.numberOfRanges > 1) {
            return [str substringWithRange:[m rangeAtIndex:1]];
        }
    }

    // 3) Fallback: 4-8 digit standalone token (ignoring likely years 19xx/20xx)
    NSRegularExpression *anyRe = [NSRegularExpression regularExpressionWithPattern:@"(?<![0-9])([0-9]{4,8})(?![0-9])" options:0 error:nil];
    if (anyRe) {
        NSArray<NSTextCheckingResult *> *matches = [anyRe matchesInString:str options:0 range:NSMakeRange(0, str.length)];
        for (NSTextCheckingResult *m in matches) {
            NSString *cand = [str substringWithRange:[m rangeAtIndex:1]];
            if (cand.length == 4 && ([cand hasPrefix:@"19"] || [cand hasPrefix:@"20"])) continue;
            return cand;
        }
    }
    return nil;
}

+ (nullable NSString *)extractOTPFromSubject:(nullable NSString *)subject
                                       intro:(nullable NSString *)intro
                                        text:(nullable NSString *)text
                                        html:(nullable NSString *)html {
    for (NSString *candidate in @[subject ?: @"", text ?: @"", intro ?: @"", [self stripHTMLTags:html ?: @""]]) {
        NSString *code = [self firstCodeInString:candidate];
        if (code.length > 0) return code;
    }
    return nil;
}

@end
