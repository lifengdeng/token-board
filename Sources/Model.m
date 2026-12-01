#import "Model.h"
#import <math.h>

NSString *const TBErrorDomain = @"app.tokenboard";

NSString *TBText(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

NSDictionary *TBDict(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

NSArray *TBArray(id value) {
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

NSNumber *TBNumber(id value) {
    if ([value isKindOfClass:NSNumber.class]) return isfinite([value doubleValue]) ? value : nil;
    if (![value isKindOfClass:NSString.class]) return nil;
    NSScanner *scanner = [NSScanner scannerWithString:value];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    double number;
    return [scanner scanDouble:&number] && scanner.isAtEnd && isfinite(number) ? @(number) : nil;
}

NSError *TBError(NSString *message) {
    return [NSError errorWithDomain:TBErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

BOOL TBIsAccountID(id value) {
    return TBText(value).length == 36 && [[NSUUID alloc] initWithUUIDString:value] != nil;
}

NSURL *TBDataDirectory(void) {
    NSString *override = NSProcessInfo.processInfo.environment[@"TOKEN_BOARD_DATA_DIR"];
    if (override.length && [override hasPrefix:@"/"]) return [NSURL fileURLWithPath:override isDirectory:YES];
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                      inDomains:NSUserDomainMask].firstObject;
    return [base URLByAppendingPathComponent:@"Token Board" isDirectory:YES];
}

NSURL *TBScopedDirectory(NSString *component, NSString *accountID) {
    NSCAssert(TBIsAccountID(accountID), @"Invalid account identifier");
    return [[TBDataDirectory() URLByAppendingPathComponent:component isDirectory:YES]
            URLByAppendingPathComponent:accountID isDirectory:YES];
}

BOOL TBWriteJSON(id payload, NSURL *url, NSError **error) {
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingSortedKeys error:error];
    if (!bytes) return NO;
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:url.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
    return [bytes writeToURL:url options:NSDataWritingAtomic error:error];
}

NSDictionary *TBReadJSON(NSURL *url) {
    NSNumber *fileSize;
    if (![url getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil] || fileSize.unsignedLongLongValue > 4 * 1024 * 1024) return @{};
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:nil];
    return data ? TBDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : @{};
}

NSString *TBNormalizedIdentity(NSString *value) {
    return [[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
}

NSArray<NSDictionary *> *TBProviders(void) {
    static NSArray *providers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        providers = @[
            @{@"id":@"chatgpt", @"name":@"ChatGPT", @"symbol":@"circle.hexagongrid",
              @"color":@0x555967, @"source":@"Codex App Server",
              @"types":@[@{@"id":@"personal", @"name":@"个人账号"}, @{@"id":@"workspace", @"name":@"工作区账号"}]},
            @{@"id":@"gemini", @"name":@"Gemini", @"symbol":@"sparkle",
              @"color":@0x5467bd, @"source":@"浏览器 · Gemini 用量",
              @"types":@[@{@"id":@"personal", @"name":@"个人订阅"}, @{@"id":@"workspace", @"name":@"工作或学校账号"}]},
            @{@"id":@"deepseek", @"name":@"DeepSeek API", @"symbol":@"waveform",
              @"color":@0x42729d, @"source":@"DeepSeek 余额 API",
              @"types":@[@{@"id":@"prepaid", @"name":@"预付费账户"}]},
            @{@"id":@"claude", @"name":@"Claude", @"symbol":@"asterisk",
              @"color":@0xb45c37, @"source":@"Claude Code 状态栏",
              @"types":@[@{@"id":@"personal", @"name":@"个人订阅"}, @{@"id":@"workspace", @"name":@"工作区或托管额度"}]},
            @{@"id":@"workbuddy", @"name":@"WorkBuddy", @"symbol":@"square.stack",
              @"color":@0x7560a3, @"source":@"浏览器 · WorkBuddy 套餐与用量",
              @"types":@[@{@"id":@"personal", @"name":@"个人账号"}, @{@"id":@"workspace", @"name":@"企业账号"}]},
            @{@"id":@"cursor", @"name":@"Cursor", @"symbol":@"cursorarrow",
              @"color":@0x575966, @"source":@"浏览器 · Cursor 用量",
              @"types":@[@{@"id":@"personal", @"name":@"个人账号"}, @{@"id":@"workspace", @"name":@"团队账号"}]},
        ];
    });
    return providers;
}

NSDictionary *TBProvider(NSString *providerID) {
    for (NSDictionary *provider in TBProviders()) {
        if ([provider[@"id"] isEqualToString:providerID]) return provider;
    }
    return @{};
}

NSString *TBTypeTitle(NSDictionary *account) {
    for (NSDictionary *type in TBArray(TBProvider(TBText(account[@"provider"]))[@"types"])) {
        if ([type[@"id"] isEqualToString:TBText(account[@"type"])]) return TBText(type[@"name"]);
    }
    if ([account[@"type"] isEqual:@"unclassified"]) return @"类型待识别";
    return @"其他账号";
}

NSString *TBDefaultDisplayName(NSDictionary *account) {
    NSString *identity = TBText(account[@"identity"]);
    if (identity.length) return identity;
    NSString *workspace = TBText(account[@"workspaceName"]);
    if (workspace.length) return workspace;
    return TBText(TBProvider(TBText(account[@"provider"]))[@"name"]);
}

NSString *TBDisplayName(NSDictionary *account) {
    NSString *name = [TBText(account[@"name"]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return name.length ? name : TBDefaultDisplayName(account);
}

NSString *TBPlanName(NSDictionary *account, NSDictionary *snapshot) {
    NSString *manual = TBText(account[@"plan"]);
    NSString *remote = TBText(snapshot[@"plan"]);
    if (manual.length) return manual;
    if (remote.length) return remote;
    NSString *detected = TBText(account[@"detectedPlan"]);
    if (detected.length) return detected;
    return [account[@"provider"] isEqual:@"deepseek"] ? @"预付费" : @"套餐待识别";
}

BOOL TBUsesAntigravity(NSDictionary *account) {
    return TBUsesAntigravityCLI(account) || ([account[@"provider"] isEqual:@"gemini"] && [account[@"usageSource"] isEqual:@"antigravity"]);
}

BOOL TBUsesAntigravityCLI(NSDictionary *account) {
    return [account[@"provider"] isEqual:@"gemini"] && [account[@"usageSource"] isEqual:@"antigravity-cli"];
}

NSDictionary *TBWindow(NSString *name, double used, NSNumber *resetsAt) {
    return @{@"label":name, @"remaining":@(fmin(100, fmax(0, 100 - used))),
             @"resetsAt":resetsAt ?: @0};
}

NSDictionary *TBAmount(NSString *name, NSString *value, NSString *unit) {
    return @{@"label":name, @"value":value, @"unit":unit};
}

NSDictionary *TBSnapshot(NSArray *windows, NSArray *amounts, NSString *plan) {
    return @{@"time":@(NSDate.date.timeIntervalSince1970), @"windows":windows, @"amounts":amounts, @"plan":plan ?: @""};
}

NSString *TBFormatAmount(NSDictionary *amount) {
    NSString *unit = TBText(amount[@"unit"]);
    NSString *value = TBText(amount[@"value"]);
    NSNumberFormatter *formatter = [NSNumberFormatter new];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    formatter.maximumFractionDigits = 4;
    BOOL monetary = [@[@"CNY", @"USD"] containsObject:unit];
    if (monetary) formatter.minimumFractionDigits = 2;
    NSNumber *parsed = TBNumber(value);
    NSString *display = parsed ? [formatter stringFromNumber:parsed] : value;
    if ([unit isEqualToString:@"CNY"]) return [@"¥" stringByAppendingString:display ?: @""];
    if ([unit isEqualToString:@"USD"]) return [@"US$" stringByAppendingString:display ?: @""];
    return display ?: @"";
}

NSString *TBClockText(NSNumber *epoch, NSString *format) {
    if (epoch.doubleValue <= 0) return @"";
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    formatter.dateFormat = format;
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:epoch.doubleValue]];
}

NSString *TBWeeklyResetText(NSDictionary *snapshot, NSTimeInterval now) {
    for (NSDictionary *window in TBArray(snapshot[@"windows"])) {
        if (![window[@"label"] isEqual:@"本周"]) continue;
        NSTimeInterval reset = [TBNumber(window[@"resetsAt"]) doubleValue];
        if (reset <= 0) return @"";
        NSTimeInterval remaining = reset - now;
        if (remaining <= 0) return @"周额度待更新";
        if (remaining < 60) return @"周重置 <1分钟";
        NSInteger minutes = (NSInteger)(remaining / 60);
        if (minutes >= 1440)
            return [NSString stringWithFormat:@"周重置 %ld天%ld小时", (long)(minutes / 1440), (long)(minutes / 60 % 24)];
        if (minutes >= 60)
            return [NSString stringWithFormat:@"周重置 %ld小时%ld分钟", (long)(minutes / 60), (long)(minutes % 60)];
        return [NSString stringWithFormat:@"周重置 %ld分钟", (long)minutes];
    }
    return @"";
}

NSString *TBRenewalText(NSDictionary *account, NSDictionary *snapshot, BOOL countdown) {
    NSString *day = TBText(account[@"renewal"]);
    BOOL automatic = [account[@"autoRenew"] boolValue];
    if (!day.length) {
        day = TBText(snapshot[@"expiration"]);
        automatic = NO;
    }
    if (!day.length) return @"";
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd";
    NSDate *date = [formatter dateFromString:day];
    if (!date) return @"";
    formatter.dateFormat = @"M 月 d 日";
    NSString *prefix = automatic ? @"续费" : @"有效至";
    NSString *display = [NSString stringWithFormat:@"%@ %@", prefix, [formatter stringFromDate:date]];
    if (!countdown) return display;
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *today = [calendar startOfDayForDate:NSDate.date];
    NSInteger days = [calendar components:NSCalendarUnitDay fromDate:today toDate:date options:0].day;
    if (days < 0) return [display stringByAppendingString:@" · 待核对"];
    if (days == 0) return [display stringByAppendingString:@" · 今天"];
    return [display stringByAppendingFormat:@" · %ld 天后", (long)days];
}

static NSURL *AccountFile(void) {
    return [TBDataDirectory() URLByAppendingPathComponent:@"accounts.json"];
}

static NSURL *SnapshotFile(NSString *accountID) {
    return [TBScopedDirectory(@"Snapshots", accountID) URLByAppendingPathComponent:@"snapshot.json"];
}

static NSString *ExampleDate(NSInteger daysLater) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd";
    NSDate *date = [NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitDay value:daysLater toDate:NSDate.date options:0];
    return [formatter stringFromDate:date];
}

@implementation TBStore

- (instancetype)initWithDemo:(BOOL)demo {
    if (!(self = [super init])) return nil;
    _demo = demo;
    _accounts = [NSMutableArray new];
    _snapshots = [NSMutableDictionary new];
    _errors = [NSMutableDictionary new];
    _preferences = [@{@"refreshMinutes":@15, @"refreshOnWake":@YES,
                      @"lowPercent":@20, @"renewalDays":@3, @"notify":@NO} mutableCopy];
    if (demo) {
        [self populateExample];
        return self;
    }
    NSDictionary *store = TBReadJSON(AccountFile());
    for (NSString *key in _preferences.allKeys) {
        NSNumber *value = TBNumber(TBDict(store[@"preferences"])[key]);
        if (value) _preferences[key] = value;
    }
    NSMutableSet *seen = [NSMutableSet set];
    for (id value in TBArray(store[@"accounts"])) {
        NSDictionary *account = TBDict(value);
        NSString *accountID = TBText(account[@"id"]);
        if (!TBIsAccountID(accountID) || !TBProvider(TBText(account[@"provider"])).count || [seen containsObject:accountID]) continue;
        [seen addObject:accountID];
        [_accounts addObject:[account mutableCopy]];
        NSDictionary *snapshot = TBReadJSON(SnapshotFile(accountID));
        if (snapshot.count) _snapshots[accountID] = snapshot;
    }
    return self;
}

- (void)populateExample {
    double now = NSDate.date.timeIntervalSince1970;
    NSArray *examples = @[
        @[@"chatgpt", @"personal", @"ChatGPT · alex", @"Pro 20X", @18, @YES,
          @[TBWindow(@"本周", 36, @(now + 4 * 86400))], @[]],
        @[@"chatgpt", @"workspace", @"Example Studio", @"Business", @0, @NO,
          @[TBWindow(@"5 小时", 82, @(now + 11800)), TBWindow(@"本周", 42, @(now + 5 * 86400))], @[]],
        @[@"gemini", @"personal", @"Gemini", @"Ultra 5X", @22, @YES,
          @[TBWindow(@"5 小时", 28, @(now + 14400)), TBWindow(@"本周", 9, @(now + 6 * 86400))],
          @[TBAmount(@"Google One AI 积分", @"1240", @"积分")]],
        @[@"cursor", @"personal", @"Cursor", @"Pro", @0, @NO,
          @[TBWindow(@"Cursor 模型", 12, @(now + 7 * 86400)), TBWindow(@"其他模型", 39, @(now + 7 * 86400)),
            TBWindow(@"本周", 19, nil)], @[TBAmount(@"按量消费", @"0", @"USD")]],
        @[@"deepseek", @"prepaid", @"DeepSeek API", @"预付费", @0, @NO, @[],
          @[TBAmount(@"总余额", @"86.40", @"CNY"), TBAmount(@"充值", @"76.40", @"CNY"), TBAmount(@"赠送", @"10", @"CNY")]],
        @[@"claude", @"personal", @"Claude", @"Max", @13, @NO,
          @[TBWindow(@"5 小时", 38, @(now + 9000)), TBWindow(@"本周", 21, @(now + 2 * 86400))], @[]],
        @[@"workbuddy", @"personal", @"WorkBuddy", @"标准版", @20, @NO, @[],
          @[TBAmount(@"剩余积分", @"2480", @"积分")]],
        @[@"chatgpt", @"personal", @"备用 ChatGPT", @"Plus", @0, @NO,
          @[TBWindow(@"本周", 11, @(now + 3 * 86400))], @[]],
    ];
    for (NSArray *entry in examples) {
        NSString *identifier = NSUUID.UUID.UUIDString;
        NSMutableDictionary *account = [@{@"id":identifier, @"provider":entry[0], @"type":entry[1],
                                          @"name":entry[2], @"plan":entry[3], @"autoRenew":@YES,
                                          @"pinned":entry[5], @"visible":@YES} mutableCopy];
        if ([entry[4] integerValue]) account[@"renewal"] = ExampleDate([entry[4] integerValue]);
        if ([entry[2] isEqualToString:@"备用 ChatGPT"]) account[@"visible"] = @NO;
        [_accounts addObject:account];
        _snapshots[identifier] = TBSnapshot(entry[6], entry[7], entry[3]);
    }
}

- (NSMutableDictionary *)account:(NSString *)accountID {
    if (!accountID) return nil;
    for (NSMutableDictionary *account in _accounts) if ([account[@"id"] isEqual:accountID]) return account;
    return nil;
}

- (NSDictionary *)snapshot:(NSString *)accountID {
    NSDictionary *snapshot = _snapshots[accountID];
    NSDictionary *account = [self account:accountID];
    NSString *source = TBText(snapshot[@"source"]);
    if (TBUsesAntigravity(account)) {
        if (![source isEqual:account[@"usageSource"]]) return @{};
    } else if ([source isEqual:@"antigravity"] || [source isEqual:@"antigravity-cli"]) return @{};
    return snapshot ?: @{};
}

- (NSArray<NSDictionary *> *)visibleAccounts {
    NSMutableArray *pinned = [NSMutableArray new];
    NSMutableArray *regular = [NSMutableArray new];
    for (NSDictionary *account in _accounts) {
        if ([account[@"visible"] isEqual:@NO]) continue;
        [[account[@"pinned"] boolValue] ? pinned : regular addObject:account];
    }
    [pinned addObjectsFromArray:regular];
    return pinned;
}

- (BOOL)save:(NSError **)error {
    if (_demo) return YES;
    return TBWriteJSON(@{@"version":@1, @"accounts":_accounts, @"preferences":_preferences}, AccountFile(), error);
}

- (BOOL)saveSnapshot:(NSDictionary *)snapshot accountID:(NSString *)accountID error:(NSError **)error {
    if (![self account:accountID]) return NO;
    if (!_demo && !TBWriteJSON(snapshot, SnapshotFile(accountID), error)) return NO;
    _snapshots[accountID] = snapshot;
    return YES;
}

- (BOOL)removeAccount:(NSString *)accountID error:(NSError **)error {
    NSMutableDictionary *account = [self account:accountID];
    if (!account) return YES;
    NSUInteger position = [_accounts indexOfObjectIdenticalTo:account];
    [_accounts removeObjectAtIndex:position];
    if (![self save:error]) {
        [_accounts insertObject:account atIndex:position];
        return NO;
    }
    [_snapshots removeObjectForKey:accountID];
    [_errors removeObjectForKey:accountID];
    if (!_demo) {
        NSFileManager *files = NSFileManager.defaultManager;
        [files removeItemAtURL:TBScopedDirectory(@"Snapshots", accountID) error:nil];
        [files removeItemAtURL:TBScopedDirectory(@"Incoming", accountID) error:nil];
    }
    return YES;
}
@end
