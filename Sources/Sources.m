#import "Sources.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <os/log.h>
#import <poll.h>
#import <sys/event.h>
#import <sys/file.h>
#import <unistd.h>

static NSDictionary *KeyQuery(NSString *accountID) {
    return @{(__bridge NSString *)kSecClass:(__bridge NSString *)kSecClassGenericPassword,
             (__bridge NSString *)kSecAttrService:@"app.tokenboard.deepseek",
             (__bridge NSString *)kSecAttrAccount:accountID,
             (__bridge NSString *)kSecAttrSynchronizable:@NO};
}

BOOL TBSecureSave(NSString *accountID, NSString *secret, NSError **error) {
    NSData *value = [secret dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = KeyQuery(accountID);
    NSDictionary *change = @{(__bridge NSString *)kSecValueData:value};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)change);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:change];
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    if (status == errSecSuccess) return YES;
    if (error) *error = TBError([NSString stringWithFormat:@"系统钥匙串未保存密钥（%d）。", (int)status]);
    return NO;
}

NSString *TBSecureRead(NSString *accountID) {
    NSMutableDictionary *query = [KeyQuery(accountID) mutableCopy];
    query[(__bridge NSString *)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return @"";
    NSData *bytes = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] ?: @"";
}

void TBSecureRemove(NSString *accountID) {
    SecItemDelete((__bridge CFDictionaryRef)KeyQuery(accountID));
}

static NSURL *CodexExecutable(void) {
    NSString *home = NSHomeDirectory();
    NSMutableArray *paths = [@[
        @"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        @"/Applications/Codex.app/Contents/Resources/codex",
        [home stringByAppendingPathComponent:@".local/bin/codex"],
        @"/opt/homebrew/bin/codex", @"/usr/local/bin/codex"
    ] mutableCopy];
    for (NSString *root in [TBText(NSProcessInfo.processInfo.environment[@"PATH"]) componentsSeparatedByString:@":"]) {
        if ([root hasPrefix:@"/"]) [paths addObject:[root stringByAppendingPathComponent:@"codex"]];
    }
    for (NSString *path in paths) {
        if ([NSFileManager.defaultManager isExecutableFileAtPath:path]) return [NSURL fileURLWithPath:path];
    }
    return nil;
}

static NSTask *CodexTask(NSDictionary *account, NSArray *arguments, NSError **error) {
    NSURL *executable = CodexExecutable();
    if (!executable) {
        if (error) *error = TBError(@"找不到 Codex CLI。请先安装 Codex 应用或 CLI。");
        return nil;
    }
    NSURL *directory = TBScopedDirectory(@"Codex", TBText(account[@"id"]));
    if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions:@0700} error:error]) return nil;
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    environment[@"CODEX_HOME"] = directory.path;
    [environment removeObjectsForKeys:@[@"CODEX_ACCESS_TOKEN", @"OPENAI_API_KEY", @"CODEX_SQLITE_HOME",
                                        @"CODEX_THREAD_ID", @"CODEX_MANAGED_BY_NPM", @"CODEX_MANAGED_BY_BUN"]];
    NSTask *task = [NSTask new];
    task.executableURL = executable;
    task.environment = environment;
    task.arguments = [@[@"-c", @"cli_auth_credentials_store=\"keyring\"",
                        @"-c", @"analytics.enabled=false"] arrayByAddingObjectsFromArray:arguments];
    task.currentDirectoryURL = directory;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return task;
}

NSTask *TBLaunchCodexLogin(NSDictionary *account, void (^finished)(NSError *), NSError **error) {
    NSTask *task = CodexTask(account, @[@"login"], error);
    if (!task) return nil;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.terminationHandler = ^(NSTask *exited) {
        NSError *issue = exited.terminationStatus == 0 ? nil :
            TBError(@"Codex 登录未完成。请检查浏览器中的授权页面。");
        dispatch_async(dispatch_get_main_queue(), ^{ finished(issue); });
    };
    return [task launchAndReturnError:error] ? task : nil;
}

void TBDiscardCodexDraft(NSString *accountID) {
    NSURL *directory = TBScopedDirectory(@"Codex", accountID);
    if (![NSFileManager.defaultManager fileExistsAtPath:directory.path]) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSTask *task = CodexTask(@{@"id":accountID}, @[@"logout"], nil);
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        if ([task launchAndReturnError:nil]) [task waitUntilExit];
        [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
    });
}

static NSString *PlanDisplay(NSString *plan) {
    NSDictionary *names = @{@"free":@"Free", @"go":@"Go", @"plus":@"Plus", @"pro":@"Pro",
                            @"prolite":@"Pro", @"promax":@"Pro", @"team":@"Business",
                            @"business":@"Business", @"self_serve_business_prolite":@"Business",
                            @"self_serve_business_usage_based":@"Business", @"enterprise":@"Enterprise",
                            @"enterprise_cbp_usage_based":@"Enterprise", @"enterprise_cbp_automation":@"Enterprise",
                            @"ent26":@"Enterprise", @"edu":@"Edu", @"edu_plus":@"Edu Plus", @"edu_pro":@"Edu Pro"};
    return names[plan] ?: @"";
}

NSDictionary *TBParseCodexIdentity(NSDictionary *response, NSError **error) {
    NSDictionary *account = TBDict(response[@"account"]);
    if (![account[@"type"] isEqual:@"chatgpt"]) {
        if (error) *error = TBError(@"请先为这个账号连接 ChatGPT。");
        return nil;
    }
    NSString *plan = TBText(account[@"planType"]);
    BOOL workspace = [plan containsString:@"business"] || [plan containsString:@"enterprise"] ||
        [@[@"team", @"ent26", @"edu", @"edu_plus", @"edu_pro"] containsObject:plan];
    NSString *detected = PlanDisplay(plan);
    NSString *type = workspace ? @"workspace" : detected.length ? @"personal" : @"unclassified";
    return @{@"type":type, @"identity":TBNormalizedIdentity(TBText(account[@"email"])),
             @"detectedPlan":detected, @"userID":TBText(response[@"userId"]),
             @"workspaceName":TBText(account[@"workspaceName"])};
}

static BOOL RPCWrite(NSFileHandle *input, NSDictionary *message, NSError **error) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:message options:0 error:error];
    if (!json) return NO;
    NSMutableData *packet = [json mutableCopy];
    [packet appendBytes:"\n" length:1];
    return [input writeData:packet error:error];
}

static NSDictionary *RPCRead(int file, NSNumber *requestID, NSMutableData *buffer, NSError **error) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 18;
    while (NSProcessInfo.processInfo.systemUptime < deadline) {
        while (buffer.length) {
            const unsigned char *bytes = buffer.bytes;
            const unsigned char *lineEnd = memchr(bytes, '\n', buffer.length);
            if (!lineEnd) break;
            NSUInteger size = (NSUInteger)(lineEnd - bytes);
            NSData *line = [buffer subdataWithRange:NSMakeRange(0, size)];
            [buffer replaceBytesInRange:NSMakeRange(0, size + 1) withBytes:NULL length:0];
            NSDictionary *answer = TBDict([NSJSONSerialization JSONObjectWithData:line options:0 error:nil]);
            if (![answer[@"id"] isEqual:requestID]) continue;
            if (answer[@"error"]) {
                if (error) *error = TBError(@"Codex 无法读取当前额度。请检查登录、工作区权限和网络。");
                return nil;
            }
            return TBDict(answer[@"result"]);
        }
        struct pollfd waiting = {.fd=file, .events=POLLIN};
        int ready = poll(&waiting, 1, 250);
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0) break;
        if (!ready) continue;
        char bytes[8192];
        ssize_t count = read(file, bytes, sizeof(bytes));
        if (count <= 0) break;
        [buffer appendBytes:bytes length:(NSUInteger)count];
        if (buffer.length > 1024 * 1024) break;
    }
    if (error) *error = TBError(@"Codex 用量请求超时或服务已关闭。");
    return nil;
}

static NSArray *CodexWindows(NSDictionary *rateLimit) {
    NSMutableArray *windows = [NSMutableArray new];
    for (NSString *key in @[@"primary", @"secondary"]) {
        NSDictionary *window = TBDict(rateLimit[key]);
        NSNumber *used = TBNumber(window[@"usedPercent"]);
        if (!used) continue;
        NSInteger minutes = [TBNumber(window[@"windowDurationMins"]) integerValue];
        NSString *label;
        if (minutes == 10080) label = @"本周";
        else if (minutes >= 1440 && minutes % 1440 == 0) label = [NSString stringWithFormat:@"%ld 天", (long)(minutes / 1440)];
        else if (minutes >= 60 && minutes % 60 == 0) label = [NSString stringWithFormat:@"%ld 小时", (long)(minutes / 60)];
        else if (minutes > 0) label = [NSString stringWithFormat:@"%ld 分钟", (long)minutes];
        else label = [key isEqualToString:@"primary"] ? @"当前额度" : @"其他额度";
        [windows addObject:TBWindow(label, used.doubleValue, TBNumber(window[@"resetsAt"]))];
    }
    return windows;
}

static NSDictionary *ReadCodex(NSDictionary *account, BOOL identityOnly, NSError **error) {
    NSTask *task = CodexTask(account, @[@"app-server", @"--listen", @"stdio://"], error);
    if (!task) return nil;
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    if (![task launchAndReturnError:error]) return nil;

    NSFileHandle *writer = input.fileHandleForWriting;
    int reader = output.fileHandleForReading.fileDescriptor;
    NSMutableData *buffer = [NSMutableData data];
    @try {
        NSDictionary *info = @{@"name":@"token_board", @"title":@"Token Board", @"version":@"0.1.0"};
        if (!RPCWrite(writer, @{@"method":@"initialize", @"id":@1, @"params":@{@"clientInfo":info}}, error)
            || !RPCRead(reader, @1, buffer, error)
            || !RPCWrite(writer, @{@"method":@"initialized"}, error)
            || !RPCWrite(writer, @{@"method":@"account/read", @"id":@2, @"params":@{@"refreshToken":@NO}}, error)) return nil;
        NSDictionary *current = RPCRead(reader, @2, buffer, error);
        if (!current) return nil;
        NSDictionary *identity = TBParseCodexIdentity(current, error);
        if (!identity) return nil;
        if (identityOnly) return identity;
        NSString *email = identity[@"identity"];
        NSString *expected = TBNormalizedIdentity(TBText(account[@"identity"]));
        NSString *expectedUser = TBText(account[@"userID"]);
        NSString *actualUser = identity[@"userID"];
        BOOL userMatches = expectedUser.length && [expectedUser isEqualToString:actualUser];
        if ((expectedUser.length && actualUser.length && !userMatches) ||
            (expectedUser.length && !actualUser.length && !(expected.length && [expected isEqualToString:email])) ||
            (expected.length && ![expected isEqualToString:email] && !userMatches)) {
            if (error) *error = TBError(@"当前登录与这条 ChatGPT 记录不符。请重新连接原账号。");
            return nil;
        }
        NSString *type = identity[@"type"];
        if ([@[@"personal", @"workspace"] containsObject:account[@"type"] ?: @""] &&
            ![type isEqual:@"unclassified"] && ![type isEqual:account[@"type"]]) {
            if (error) *error = TBError(@"当前登录与这条记录的账号类型不符。请重新连接原账号。");
            return nil;
        }
        if (!RPCWrite(writer, @{@"method":@"account/rateLimits/read", @"id":@3}, error)) return nil;
        NSDictionary *response = RPCRead(reader, @3, buffer, error);
        if (!response) return nil;
        NSDictionary *buckets = TBDict(response[@"rateLimitsByLimitId"]);
        NSDictionary *rates = TBDict(buckets[@"codex"]);
        if (!rates.count) rates = TBDict(response[@"rateLimits"]);
        NSMutableArray *windows = [CodexWindows(rates) mutableCopy];
        NSDictionary *individual = TBDict(rates[@"individualLimit"]);
        NSNumber *remaining = TBNumber(individual[@"remainingPercent"]);
        if (remaining) [windows addObject:TBWindow(@"席位限额", 100 - remaining.doubleValue,
                                                  TBNumber(individual[@"resetsAt"]))];
        NSMutableArray *amounts = [NSMutableArray array];
        NSDictionary *credits = TBDict(rates[@"credits"]);
        if (TBNumber(credits[@"balance"])) {
            NSString *balance = [NSString stringWithFormat:@"%@", credits[@"balance"]];
            [amounts addObject:TBAmount(@"额外积分", balance, @"积分")];
        }
        if (!windows.count && !amounts.count) {
            if (error) *error = TBError(@"这个工作区暂时没有返回可展示的额度。");
            return nil;
        }
        NSString *workspaceID = TBText(response[@"accountId"]);
        NSString *expectedWorkspace = TBText(account[@"workspaceID"]);
        if (expectedWorkspace.length && ![expectedWorkspace isEqualToString:workspaceID]) {
            if (error) *error = TBError(@"Codex 返回了其他工作区。请重新连接此工作区。");
            return nil;
        }
        NSMutableDictionary *snapshot = [TBSnapshot(windows, amounts, identity[@"detectedPlan"]) mutableCopy];
        if (email.length) snapshot[@"identity"] = email;
        if (actualUser.length) snapshot[@"userID"] = actualUser;
        if (![type isEqual:@"unclassified"]) snapshot[@"accountType"] = type;
        if (workspaceID.length) snapshot[@"workspaceID"] = workspaceID;
        NSString *workspaceName = identity[@"workspaceName"];
        if (workspaceName.length) snapshot[@"workspaceName"] = workspaceName;
        return snapshot;
    } @finally {
        [writer closeFile];
        if (task.running) [task terminate];
    }
}

NSDictionary *TBReadCodexIdentity(NSDictionary *account, NSError **error) {
    return ReadCodex(account, YES, error);
}

NSDictionary *TBReadCodex(NSDictionary *account, NSError **error) {
    return ReadCodex(account, NO, error);
}

NSDictionary *TBParseDeepSeek(NSDictionary *response, NSError **error) {
    NSMutableArray *amounts = [NSMutableArray array];
    NSDictionary *fields = @{@"total_balance":@"总余额", @"topped_up_balance":@"充值", @"granted_balance":@"赠送"};
    for (id row in TBArray(response[@"balance_infos"])) {
        NSDictionary *balance = TBDict(row);
        NSString *currency = TBText(balance[@"currency"]);
        if (![@[@"CNY", @"USD"] containsObject:currency] || !TBNumber(balance[@"total_balance"])) continue;
        for (NSString *field in @[@"total_balance", @"topped_up_balance", @"granted_balance"]) {
            if (TBNumber(balance[field])) {
                [amounts addObject:TBAmount(fields[field], [NSString stringWithFormat:@"%@", balance[field]], currency)];
            }
        }
    }
    if (!amounts.count) {
        if (error) *error = TBError(@"DeepSeek 没有返回有效的余额数据。");
        return nil;
    }
    return TBSnapshot(@[], amounts, @"预付费");
}

void TBFetchDeepSeekBalance(NSString *key, TBSourceCompletion completion) {
    if (!key.length) {
        completion(nil, TBError(@"请在账号设置中输入 DeepSeek API Key。"));
        return;
    }
    NSURL *url = [NSURL URLWithString:@"https://api.deepseek.com/user/balance"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:16];
    [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *failure) {
        if (failure) { completion(nil, TBError(@"无法连接 DeepSeek 余额服务。")); return; }
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (status != 200) {
            completion(nil, TBError(status == 401 ? @"DeepSeek API Key 未通过验证。" : @"DeepSeek 余额查询暂不可用。"));
            return;
        }
        NSError *error = nil;
        NSDictionary *snapshot = TBParseDeepSeek(TBDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]), &error);
        completion(snapshot, error);
    }] resume];
    [session finishTasksAndInvalidate];
}

NSDictionary *TBParseClaude(NSDictionary *response, NSError **error) {
    NSDictionary *limits = TBDict(response[@"rate_limits"]);
    NSDictionary *names = @{@"five_hour":@"5 小时", @"seven_day":@"本周", @"spend_limit":@"支出限额"};
    NSMutableArray *windows = [NSMutableArray array];
    for (NSString *key in @[@"five_hour", @"seven_day", @"spend_limit"]) {
        NSDictionary *window = TBDict(limits[key]);
        NSNumber *used = TBNumber(window[@"used_percentage"]);
        NSNumber *reset = TBNumber(window[@"resets_at"]);
        if (!used || (reset && reset.doubleValue <= NSDate.date.timeIntervalSince1970)) continue;
        [windows addObject:TBWindow(names[key], used.doubleValue, reset)];
    }
    if (!windows.count) {
        if (error) *error = TBError(@"Claude Code 尚未提供此会话的额度。请等待一次正常使用后的状态栏更新。");
        return nil;
    }
    return TBSnapshot(windows, @[], nil);
}

static NSURL *IncomingFile(NSString *accountID, NSString *source) {
    return [TBScopedDirectory(@"Incoming", accountID) URLByAppendingPathComponent:[source stringByAppendingPathExtension:@"json"]];
}

static NSDictionary *SavedAccount(NSString *accountID) {
    NSURL *file = [TBDataDirectory() URLByAppendingPathComponent:@"accounts.json"];
    for (id value in TBArray(TBReadJSON(file)[@"accounts"])) {
        NSDictionary *entry = TBDict(value);
        if ([entry[@"id"] isEqual:accountID]) return entry;
    }
    return @{};
}

static NSString *ShellQuote(NSString *value) {
    return [NSString stringWithFormat:@"'%@'", [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

static NSArray<NSString *> *ClaudeAuthVariables(void) {
    return @[@"ANTHROPIC_API_KEY", @"ANTHROPIC_AUTH_TOKEN", @"CLAUDE_CODE_OAUTH_TOKEN",
             @"CLAUDE_CODE_OAUTH_TOKEN_FD", @"CLAUDE_CODE_API_KEY_FD", @"ANTHROPIC_BASE_URL",
             @"CLAUDE_CODE_USE_BEDROCK", @"CLAUDE_CODE_USE_VERTEX", @"CLAUDE_CODE_USE_FOUNDRY"];
}

static NSURL *LocalExecutable(NSString *name) {
    NSMutableArray *roots = [@[
        [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin"], @"/opt/homebrew/bin", @"/usr/local/bin"
    ] mutableCopy];
    [roots addObjectsFromArray:[TBText(NSProcessInfo.processInfo.environment[@"PATH"]) componentsSeparatedByString:@":"]];
    for (NSString *root in roots) {
        if (![root hasPrefix:@"/"]) continue;
        NSString *candidate = [root stringByAppendingPathComponent:name];
        if ([NSFileManager.defaultManager isExecutableFileAtPath:candidate]) return [NSURL fileURLWithPath:candidate];
    }
    return nil;
}

static NSTask *ClaudeAuthTask(NSDictionary *account, NSString *operation, NSError **error) {
    NSURL *executable = LocalExecutable(@"claude");
    if (!executable) {
        if (error) *error = TBError(@"找不到 Claude Code。安装后再点「使用 Claude 登录」。");
        return nil;
    }
    NSString *identifier = TBText(account[@"id"]);
    if (!TBIsAccountID(identifier)) return nil;
    NSURL *directory = TBScopedDirectory(@"Claude", identifier);
    if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions:@0700} error:error]) return nil;

    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    [environment removeObjectsForKeys:ClaudeAuthVariables()];
    environment[@"CLAUDE_CONFIG_DIR"] = directory.path;
    NSTask *task = [NSTask new];
    task.executableURL = executable;
    task.arguments = @[@"auth", operation];
    task.currentDirectoryURL = directory;
    task.environment = environment;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return task;
}

NSTask *TBLaunchClaudeLogin(NSDictionary *account, void (^finished)(NSError *), NSError **error) {
    NSTask *task = ClaudeAuthTask(account, @"login", error);
    if (!task) return nil;
    task.terminationHandler = ^(NSTask *exited) {
        NSError *issue = exited.terminationStatus == 0 ? nil : TBError(@"Claude 登录未完成。请检查浏览器授权后重试。");
        dispatch_async(dispatch_get_main_queue(), ^{ finished(issue); });
    };
    return [task launchAndReturnError:error] ? task : nil;
}

NSDictionary *TBParseClaudeIdentity(NSDictionary *response, NSError **error) {
    NSString *email = TBNormalizedIdentity(TBText(response[@"email"]));
    if (![response[@"loggedIn"] isEqual:@YES] || ![response[@"authMethod"] isEqual:@"claude.ai"] ||
        ![email containsString:@"@"] || email.length > 254) {
        if (error) *error = TBError(@"Claude Code 未返回已登录的 Claude 账号。");
        return nil;
    }
    NSDictionary *plans = @{@"free":@"Free", @"pro":@"Pro", @"max":@"Max", @"ultra":@"Ultra",
                            @"team":@"Team", @"enterprise":@"Enterprise"};
    NSString *plan = plans[TBText(response[@"subscriptionType"]).lowercaseString] ?: @"";
    BOOL workspace = [@[@"Team", @"Enterprise"] containsObject:plan];
    return @{@"identity":email, @"type":workspace ? @"workspace" : plan.length ? @"personal" : @"unclassified",
             @"detectedPlan":plan, @"workspaceID":TBText(response[@"orgId"]), @"workspaceName":TBText(response[@"orgName"])};
}

NSDictionary *TBReadClaudeIdentity(NSDictionary *account, NSError **error) {
    NSTask *task = ClaudeAuthTask(account, @"status", error);
    if (!task) return nil;
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    if (![task launchAndReturnError:error]) return nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (task.running) [task terminate];
    });
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSDictionary *response = data.length ? TBDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : @{};
    return TBParseClaudeIdentity(response, error);
}

void TBDiscardClaudeDraft(NSString *accountID) {
    if (!TBIsAccountID(accountID)) return;
    NSURL *directory = TBScopedDirectory(@"Claude", accountID);
    if (![NSFileManager.defaultManager fileExistsAtPath:directory.path]) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSTask *task = ClaudeAuthTask(@{@"id":accountID}, @"logout", nil);
        if ([task launchAndReturnError:nil]) [task waitUntilExit];
        [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
    });
}

NSString *TBPrepareClaude(NSDictionary *account, NSError **error) {
    NSString *accountID = TBText(account[@"id"]);
    NSURL *profile = TBScopedDirectory(@"Claude", accountID);
    NSURL *settingsFile = [profile URLByAppendingPathComponent:@"settings.json"];
    NSMutableDictionary *settings = [TBReadJSON(settingsFile) mutableCopy];
    NSString *executable = NSBundle.mainBundle.executablePath;
    NSString *command = [NSString stringWithFormat:@"%@ --claude-statusline %@", ShellQuote(executable), ShellQuote(accountID)];
    NSDictionary *existing = TBDict(settings[@"statusLine"]);
    NSString *oldCommand = TBText(existing[@"command"]);
    if (existing.count && ![oldCommand hasSuffix:[NSString stringWithFormat:@" --claude-statusline %@", ShellQuote(accountID)]]) {
        if (error) *error = TBError(@"这个专用 Claude 配置已有其他状态栏。请在其设置中合并新命令后重试。");
        return nil;
    }
    settings[@"statusLine"] = @{@"type":@"command", @"command":command};
    if (!TBWriteJSON(settings, settingsFile, error)) return nil;
    NSURL *testRoot = TBDataDirectory();
    NSString *unset = [ClaudeAuthVariables() componentsJoinedByString:@" -u "];
    NSURL *cli = LocalExecutable(@"claude");
    NSString *run = cli ? ShellQuote(cli.path) : @"claude";
    return [NSString stringWithFormat:@"/usr/bin/env -u %@ TOKEN_BOARD_DATA_DIR=%@ CLAUDE_CONFIG_DIR=%@ %@",
            unset, ShellQuote(testRoot.path), ShellQuote(profile.path), run];
}

int TBRunClaudeStatusLine(NSString *accountID) {
    if (!TBIsAccountID(accountID) || ![SavedAccount(accountID)[@"provider"] isEqual:@"claude"]) return 1;
    NSMutableData *input = [NSMutableData data];
    unsigned char buffer[8192];
    size_t count;
    while ((count = fread(buffer, 1, sizeof(buffer), stdin)) > 0) {
        if (input.length + count > 256 * 1024) return 1;
        [input appendBytes:buffer length:count];
    }
    if (!input.length || ferror(stdin)) return 1;
    // The statusline payload includes project/session metadata. Only the rate windows are stored.
    NSDictionary *response = TBDict([NSJSONSerialization JSONObjectWithData:input options:0 error:nil]);
    NSDictionary *snapshot = TBParseClaude(response, nil);
    if (!snapshot) return 0;
    if (!TBWriteJSON(snapshot, IncomingFile(accountID, @"claude"), nil)) return 1;
    return 0;
}

static NSDictionary *BrowserManifest(void) {
    NSURL *location = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Browser Extension/manifest.json"];
    return TBReadJSON(location);
}

static NSString *ExtensionOrigin(void) {
    NSString *publicKey = TBText(BrowserManifest()[@"key"]);
    NSData *key = [[NSData alloc] initWithBase64EncodedString:publicKey options:0];
    if (!key.length || key.length > UINT32_MAX) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.bytes, (CC_LONG)key.length, digest);
    NSMutableString *extensionID = [NSMutableString string];
    for (NSUInteger index = 0; index < 16; index++) {
        [extensionID appendFormat:@"%c%c", 'a' + (digest[index] >> 4), 'a' + (digest[index] & 15)];
    }
    return [NSString stringWithFormat:@"chrome-extension://%@/", extensionID];
}

NSURL *TBChromeStoreURL(void) {
    if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"TBChromeWebStoreEnabled"] boolValue]) return nil;
    NSString *extensionID = [NSURL URLWithString:ExtensionOrigin()].host;
    if (!extensionID.length) return nil;
    return [NSURL URLWithString:[@"https://chromewebstore.google.com/detail/" stringByAppendingString:extensionID]];
}

BOOL TBInstallBrowserHost(NSError **error) {
    NSString *origin = ExtensionOrigin();
    if (!origin.length) {
        if (error) *error = TBError(@"安装包缺少 Token Board 浏览器扩展。");
        return NO;
    }
    NSURL *folder = [[NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES]
        URLByAppendingPathComponent:@"Library/Application Support/Google/Chrome/NativeMessagingHosts" isDirectory:YES];
    NSString *host = @"app.tokenboard.bridge";
    NSDictionary *manifest = @{@"name":host, @"description":@"Token Board 本地额度读取",
                               @"path":NSBundle.mainBundle.executablePath, @"type":@"stdio",
                               @"allowed_origins":@[origin]};
    return TBWriteJSON(manifest, [folder URLByAppendingPathComponent:[host stringByAppendingPathExtension:@"json"]], error);
}

static NSURL *BrowserLinkFile(NSString *provider) {
    if (![@[@"gemini", @"workbuddy", @"cursor"] containsObject:provider]) return nil;
    return [TBDataDirectory() URLByAppendingPathComponent:[provider stringByAppendingString:@"-link.json"]];
}

static int LockBrowser(void) {
    NSURL *root = TBDataDirectory();
    if (![NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES
                                                    attributes:@{NSFilePosixPermissions:@0700} error:nil]) return -1;
    NSURL *file = [root URLByAppendingPathComponent:@"browser.lock"];
    int fd = open(file.fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    if (flock(fd, LOCK_EX) != 0) { close(fd); return -1; }
    return fd;
}

static NSDictionary *ActiveBrowserLink(NSString *provider) {
    NSURL *file = BrowserLinkFile(provider);
    NSDictionary *link = file ? TBReadJSON(file) : @{};
    if (!TBIsAccountID(link[@"accountID"]) || !TBIsAccountID(link[@"pairCode"]) ||
        TBNumber(link[@"expiresAt"]).doubleValue <= NSDate.date.timeIntervalSince1970) return @{};
    return link;
}

BOOL TBPrepareBrowserLink(NSString *provider, NSString *accountID, NSString *pairCode, NSString *flowID, NSError **error) {
    NSURL *file = BrowserLinkFile(provider);
    if (!file) return NO;
    int fd = LockBrowser();
    if (fd < 0) {
        if (error) *error = TBError(@"无法准备浏览器连接。");
        return NO;
    }
    double now = NSDate.date.timeIntervalSince1970;
    BOOL saved = TBWriteJSON(@{@"accountID":accountID, @"pairCode":pairCode, @"flowID":flowID,
                               @"startedAt":@(now), @"expiresAt":@(now + 20 * 60)}, file, error);
    close(fd);
    return saved;
}

NSDictionary *TBReadBrowserLink(NSString *provider, NSString *accountID, NSString *pairCode) {
    int fd = LockBrowser();
    if (fd < 0) return @{};
    NSDictionary *link = ActiveBrowserLink(provider);
    NSDictionary *reading = @{};
    if ([link[@"accountID"] isEqual:accountID] && [link[@"pairCode"] isEqual:pairCode]) {
        NSDictionary *binding = TBReadJSON(IncomingFile(accountID, @"browserProfile"));
        NSDictionary *snapshot = TBReadJSON(IncomingFile(accountID, provider));
        if ([binding[@"pairCode"] isEqual:pairCode] && [binding[@"identity"] isEqual:snapshot[@"identity"]] &&
            TBNumber(snapshot[@"time"]).doubleValue >= TBNumber(link[@"startedAt"]).doubleValue) reading = snapshot;
    }
    close(fd);
    return reading;
}

NSString *TBReadBrowserLinkState(NSString *provider, NSString *accountID, NSString *flowID) {
    NSDictionary *link = ActiveBrowserLink(provider);
    if (![link[@"accountID"] isEqual:accountID] || ![link[@"flowID"] isEqual:flowID]) return @"";
    NSDictionary *state = TBReadJSON(IncomingFile(accountID, @"browserLinkState"));
    return [state[@"flowID"] isEqual:flowID] ? TBText(state[@"state"]) : @"";
}

void TBClearBrowserLink(NSString *provider, NSString *accountID, BOOL discardReading) {
    NSURL *file = BrowserLinkFile(provider);
    if (!file) return;
    int fd = LockBrowser();
    if (fd < 0) return;
    if ([TBReadJSON(file)[@"accountID"] isEqual:accountID]) {
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        if (discardReading) [NSFileManager.defaultManager removeItemAtURL:TBScopedDirectory(@"Incoming", accountID) error:nil];
        else [NSFileManager.defaultManager removeItemAtURL:IncomingFile(accountID, @"browserLinkState") error:nil];
    }
    close(fd);
}

static NSDictionary *MatchBrowserAccount(NSString *provider, NSString *identity, NSString *profile) {
    NSURL *file = [TBDataDirectory() URLByAppendingPathComponent:@"accounts.json"];
    NSMutableArray *matches = [NSMutableArray new];
    NSMutableArray *profileMatches = [NSMutableArray new];
    for (id value in TBArray(TBReadJSON(file)[@"accounts"])) {
        NSDictionary *entry = TBDict(value);
        NSString *identifier = TBText(entry[@"id"]);
        if (!TBIsAccountID(identifier) || ![entry[@"provider"] isEqual:provider] ||
            ![TBNormalizedIdentity(TBText(entry[@"identity"])) isEqual:identity]) continue;
        [matches addObject:entry];
        NSString *bound = TBText(TBReadJSON(IncomingFile(identifier, @"browserProfile"))[@"profile"]);
        if ([bound isEqual:profile]) [profileMatches addObject:entry];
    }
    if (matches.count == 1) return matches.firstObject;
    return profileMatches.count == 1 ? profileMatches.firstObject : @{};
}

static BOOL BrowserIdentityIsValid(NSString *identity, BOOL workbuddy) {
    if (!identity.length || identity.length > 254) return NO;
    NSString *pattern = workbuddy ? @"^(?:[a-z0-9._%+-]+@[a-z0-9.-]+\\.[a-z]{2,}|1[3-9][0-9](?:[0-9]{4}|[*]{4})[0-9]{4})$" :
                                    @"^[a-z0-9._%+-]+@[a-z0-9.-]+\\.[a-z]{2,}$";
    return [identity rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSURL *CursorRefreshFile(NSString *profile, NSString *accountID) {
    return [TBScopedDirectory(@"Cursor Refresh", profile) URLByAppendingPathComponent:[accountID stringByAppendingPathExtension:@"json"]];
}

static NSDictionary *FinishCursorRefresh(NSDictionary *message) {
    NSString *profile = TBText(message[@"profile"]);
    NSString *accountID = TBText(message[@"accountID"]);
    NSString *requestID = TBText(message[@"requestID"]);
    if (!TBIsAccountID(profile) || !TBIsAccountID(accountID) || !TBIsAccountID(requestID)) return @{};
    NSDictionary *binding = TBReadJSON(IncomingFile(accountID, @"browserProfile"));
    NSURL *file = CursorRefreshFile(profile, accountID);
    NSDictionary *request = TBReadJSON(file);
    if (![binding[@"profile"] isEqual:profile] || ![request[@"requestID"] isEqual:requestID] || request[@"state"]) return @{};
    NSString *state = TBText(message[@"state"]);
    if (![@[@"ok", @"permission", @"login", @"usage", @"identity", @"binding", @"browser"] containsObject:state]) return @{};
    NSMutableDictionary *finished = [request mutableCopy];
    finished[@"state"] = state;
    return @{@"ok":@(TBWriteJSON(finished, file, nil))};
}

static NSDictionary *BrowserReplyLocked(NSDictionary *message) {
    if ([message[@"kind"] isEqual:@"cursorRefreshResult"]) return FinishCursorRefresh(message);
    NSString *accountID = TBText(message[@"accountID"]);
    NSString *pair = TBText(message[@"pairCode"]);
    NSString *source = TBText(message[@"source"]);
    NSString *profile = TBText(message[@"profile"]);
    NSString *identity = TBNormalizedIdentity(TBText(message[@"identity"]));
    BOOL automatic = [message[@"autoPair"] isEqual:@YES];
    BOOL workbuddy = [source isEqual:@"workbuddy"];
    BOOL cursor = [source isEqual:@"cursor"];
    BOOL googleOne = [source isEqual:@"googleOne"];
    if (!workbuddy && !cursor && !googleOne && ![source isEqual:@"gemini"]) return @{@"error":@"该配对已失效。"};
    NSString *provider = googleOne ? @"gemini" : source;
    NSDictionary *link = googleOne ? @{} : ActiveBrowserLink(provider);
    NSString *flowID = TBText(message[@"flowID"]);
    if (flowID.length) {
        if (!TBIsAccountID(flowID) || ![link[@"flowID"] isEqual:flowID]) return @{@"inactive":@YES};
        NSString *state = TBText(message[@"state"]);
        if (state.length) {
            if (![@[@"ready", @"login", @"usage", @"identity", @"invalid"] containsObject:state])
                return @{@"error":@"无法识别此连接状态。"};
            BOOL saved = TBWriteJSON(@{@"flowID":flowID, @"state":state},
                                     IncomingFile(link[@"accountID"], @"browserLinkState"), nil);
            return saved ? @{@"ok":@YES} : @{@"error":@"无法保存连接状态。"};
        }
    }
    if (automatic) {
        if (!TBIsAccountID(profile) || !BrowserIdentityIsValid(identity, workbuddy))
            return @{@"error":@"请在用量页展开头像菜单，再同步当前登录的账号。"};
        if (link.count) {
            accountID = link[@"accountID"];
            pair = link[@"pairCode"];
        } else {
            NSDictionary *match = MatchBrowserAccount(provider, identity, profile);
            accountID = TBText(match[@"id"]);
            pair = TBText(match[@"pairCode"]);
        }
        if (!accountID.length) return @{@"error":@"请先在 Token Board 中连接这个账号。"};
    }
    if (!TBIsAccountID(accountID) || !TBIsAccountID(pair) || !TBIsAccountID(profile)) return @{@"error":@"配对码无效。"};
    NSDictionary *account = SavedAccount(accountID);
    BOOL pending = [link[@"accountID"] isEqual:accountID] && [link[@"pairCode"] isEqual:pair] &&
        (!account.count || [account[@"provider"] isEqual:provider]);
    if (pending && !account.count && MatchBrowserAccount(provider, identity, profile).count)
        return @{@"error":@"此账号已添加。要重新同步，请从账号列表点「连接」。"};
    if (!pending && (![account[@"provider"] isEqual:provider] || ![account[@"pairCode"] isEqual:pair]))
        return @{@"error":@"该配对已失效。"};
    NSString *expected = TBNormalizedIdentity(TBText(account[@"identity"]));
    NSURL *binding = IncomingFile(accountID, @"browserProfile");
    NSDictionary *knownBinding = TBReadJSON(binding);
    if (pending && !expected.length) expected = TBText(knownBinding[@"identity"]);
    if ((!expected.length && (!pending || !BrowserIdentityIsValid(identity, workbuddy))) ||
        (expected.length && ![expected isEqualToString:identity])) {
        return @{@"error":@"网页当前账号未通过核验。请打开用量页的头像菜单并核对账号标识。"};
    }
    NSURL *file = IncomingFile(accountID, source);
    NSString *boundProfile = TBText(knownBinding[@"profile"]);
    if (boundProfile.length && ![boundProfile isEqualToString:profile]) return @{@"error":@"此账号已绑定另一个 Chrome 个人资料。"};
    NSMutableArray *windows = [NSMutableArray array], *amounts = [NSMutableArray array];
    NSDictionary *windowNames = @{@"fiveHour":@"5 小时", @"weekly":@"本周",
                                  @"cursorModels":@"Cursor 模型", @"otherModels":@"其他模型", @"included":@"套餐额度"};
    if ([source isEqual:@"gemini"] || cursor) {
        NSDictionary *incoming = TBDict(message[@"windows"]);
        NSArray *keys = cursor ? @[@"cursorModels", @"otherModels", @"weekly", @"included"] : @[@"fiveHour", @"weekly"];
        for (NSString *key in keys) {
            NSDictionary *window = TBDict(incoming[key]);
            NSNumber *used = TBNumber(window[@"used"]);
            if (!used || used.doubleValue < 0 || used.doubleValue > 100) continue;
            NSMutableDictionary *item = [TBWindow(windowNames[key], used.doubleValue, TBNumber(window[@"resetsAt"])) mutableCopy];
            NSString *date = TBText(window[@"resetDate"]);
            if (cursor && [date rangeOfString:@"^[0-9]{4}-[0-9]{2}-[0-9]{2}$" options:NSRegularExpressionSearch].location != NSNotFound)
                item[@"resetDate"] = date;
            [windows addObject:item];
        }
        if (cursor) for (NSString *key in @[@"prepaid", @"onDemand"]) {
            NSNumber *value = TBNumber(message[key]);
            if (value && value.doubleValue >= 0)
                [amounts addObject:TBAmount([key isEqual:@"prepaid"] ? @"预付余额" : @"按量消费", value.stringValue, @"USD")];
        }
    } else {
        NSNumber *credits = TBNumber(message[@"credits"]);
        if (credits && credits.doubleValue >= 0)
            [amounts addObject:TBAmount(googleOne ? @"Google One AI 积分" : @"剩余积分", credits.stringValue, @"积分")];
    }
    if (!windows.count && !amounts.count) return @{@"error":@"当前页面未识别到用量。请确认打开的是官方用量页。"};
    NSString *plan = TBText(message[@"plan"]);
    if (plan.length > 64) plan = @"";
    NSMutableDictionary *snapshot = [TBSnapshot(windows, amounts, plan) mutableCopy];
    NSString *expiration = TBText(message[@"expiration"]);
    if (expiration.length == 10) snapshot[@"expiration"] = expiration;
    snapshot[@"identity"] = identity;
    NSString *accountType = TBText(message[@"accountType"]);
    if ([@[@"personal", @"workspace"] containsObject:accountType]) snapshot[@"accountType"] = accountType;
    if (!TBWriteJSON(@{@"profile":profile, @"identity":identity, @"pairCode":pair}, binding, nil) || !TBWriteJSON(snapshot, file, nil))
        return @{@"error":@"Token Board 无法保存用量。"};
    return automatic ? @{@"ok":@YES, @"accountID":accountID, @"pairCode":pair} : @{@"ok":@YES};
}

static NSDictionary *BrowserReply(NSDictionary *message) {
    int fd = LockBrowser();
    if (fd < 0) return @{@"error":@"Token Board 无法保存用量。"};
    NSDictionary *reply = BrowserReplyLocked(message);
    close(fd);
    return reply;
}

static BOOL SendBrowserMessage(NSDictionary *message) {
    NSData *reply = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (!reply.length) return NO;
    uint32_t replySize = (uint32_t)reply.length;
    return fwrite(&replySize, sizeof(replySize), 1, stdout) == 1 &&
           fwrite(reply.bytes, 1, replySize, stdout) == replySize && fflush(stdout) == 0;
}

static int WatchCursorRefresh(NSString *profile) {
    if (!TBIsAccountID(profile)) return 1;
    NSURL *directory = TBScopedDirectory(@"Cursor Refresh", profile);
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil]) return 1;
    int folder = open(directory.fileSystemRepresentation, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (folder < 0) return 1;
    int events = kqueue();
    struct kevent changes[2], event;
    EV_SET(&changes[0], folder, EVFILT_VNODE, EV_ADD | EV_CLEAR, NOTE_WRITE | NOTE_DELETE | NOTE_RENAME, 0, NULL);
    EV_SET(&changes[1], STDIN_FILENO, EVFILT_READ, EV_ADD, 0, 0, NULL);
    if (events >= 0 && kevent(events, changes, 2, NULL, 0, NULL) == 0) {
        NSSet *sent = [NSSet set];
        while (YES) {
            @autoreleasepool {
                NSMutableSet *active = [NSMutableSet set];
                BOOL connected = YES;
                for (NSURL *file in [files contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:nil]) {
                    NSString *accountID = file.URLByDeletingPathExtension.lastPathComponent;
                    if (![file.pathExtension isEqual:@"json"] || !TBIsAccountID(accountID)) continue;
                    NSDictionary *request = TBReadJSON(file);
                    NSString *requestID = TBText(request[@"requestID"]);
                    if (!TBIsAccountID(requestID) || request[@"state"] ||
                        [request[@"expiresAt"] doubleValue] <= NSDate.date.timeIntervalSince1970) continue;
                    [active addObject:requestID];
                    if ([sent containsObject:requestID]) continue;
                    NSDictionary *account = SavedAccount(accountID);
                    NSDictionary *binding = TBReadJSON(IncomingFile(accountID, @"browserProfile"));
                    if (![account[@"provider"] isEqual:@"cursor"] || ![binding[@"profile"] isEqual:profile] ||
                        !TBIsAccountID(account[@"pairCode"]) || ![account[@"pairCode"] isEqual:binding[@"pairCode"]]) continue;
                    if (!SendBrowserMessage(@{@"kind":@"cursorRefresh", @"accountID":accountID, @"requestID":requestID})) {
                        connected = NO;
                        break;
                    }
                }
                sent = active;
                if (!connected) break;
                int result;
                do { result = kevent(events, NULL, 0, &event, 1, NULL); } while (result < 0 && errno == EINTR);
                if (result < 0 || event.filter == EVFILT_READ || (event.fflags & (NOTE_RENAME | NOTE_DELETE))) break;
            }
        }
    }
    if (events >= 0) close(events);
    close(folder);
    return 0;
}

int TBRunBrowserHost(NSString *origin) {
    if (![origin isEqualToString:ExtensionOrigin()]) return 1;
    uint32_t size = 0;
    if (fread(&size, sizeof(size), 1, stdin) != 1 || size == 0 || size > 64 * 1024) return 1;
    NSMutableData *packet = [NSMutableData dataWithLength:size];
    if (fread(packet.mutableBytes, 1, size, stdin) != size) return 1;
    NSDictionary *message = TBDict([NSJSONSerialization JSONObjectWithData:packet options:0 error:nil]);
    if ([message[@"kind"] isEqual:@"watchCursorRefresh"]) return WatchCursorRefresh(TBText(message[@"profile"]));
    return SendBrowserMessage(BrowserReply(message)) ? 0 : 1;
}

static NSDictionary *ReadIncoming(NSDictionary *account, NSError **error) {
    NSString *accountID = TBText(account[@"id"]);
    NSString *provider = TBText(account[@"provider"]);
    NSArray *sources = [provider isEqual:@"gemini"] ? @[@"gemini", @"googleOne"] : @[provider];
    NSMutableDictionary *latest = [NSMutableDictionary dictionary];
    NSMutableArray *amounts = [NSMutableArray array];
    for (NSString *source in sources) {
        NSDictionary *snapshot = TBReadJSON(IncomingFile(accountID, source));
        if (!snapshot.count) continue;
        if (![provider isEqual:@"claude"] &&
            ![TBNormalizedIdentity(TBText(account[@"identity"])) isEqual:TBText(snapshot[@"identity"])]) continue;
        [amounts addObjectsFromArray:TBArray(snapshot[@"amounts"])];
        if (!latest.count) [latest addEntriesFromDictionary:snapshot];
    }
    if (!latest.count) {
        if (error) *error = TBError([provider isEqual:@"claude"] ? @"等待 Claude Code 状态栏首次同步。" :
                                   @"等待 Chrome 扩展从官方用量页同步。");
        return nil;
    }
    latest[@"amounts"] = amounts;
    return latest;
}

void TBRefreshCursor(NSDictionary *account, TBSourceCompletion completion) {
    NSDictionary *settings = [account copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *accountID = TBText(settings[@"id"]);
        NSDictionary *binding = TBReadJSON(IncomingFile(accountID, @"browserProfile"));
        NSString *profile = TBText(binding[@"profile"]);
        if (!TBIsAccountID(profile) || ![binding[@"pairCode"] isEqual:settings[@"pairCode"]]) {
            completion(nil, TBError(@"请在账号设置中重新连接 Cursor。"));
            return;
        }
        if (![NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.google.Chrome"].count) {
            completion(nil, TBError(@"请打开已连接 Cursor 的 Chrome 个人资料，再刷新。"));
            return;
        }
        NSString *requestID = NSUUID.UUID.UUIDString;
        NSURL *file = CursorRefreshFile(profile, accountID);
        NSTimeInterval startedAt = NSDate.date.timeIntervalSince1970;
        NSTimeInterval expiresAt = startedAt + 27;
        NSError *error = nil;
        if (!TBWriteJSON(@{@"requestID":requestID, @"expiresAt":@(expiresAt)}, file, &error)) {
            completion(nil, error);
            return;
        }
        NSDictionary *reading = nil;
        NSString *state = @"";
        while (NSDate.date.timeIntervalSince1970 < expiresAt) {
            @autoreleasepool {
                NSDictionary *finished = TBReadJSON(file);
                if (![finished[@"requestID"] isEqual:requestID]) break;
                state = TBText(finished[@"state"]);
                if (state.length) {
                    if ([state isEqual:@"ok"]) {
                        NSDictionary *latest = ReadIncoming(settings, nil);
                        if ([latest[@"time"] doubleValue] >= startedAt) reading = latest;
                    }
                    break;
                }
                [NSThread sleepForTimeInterval:0.25];
            }
        }
        int fd = LockBrowser();
        if (fd >= 0) {
            if ([TBReadJSON(file)[@"requestID"] isEqual:requestID]) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
            close(fd);
        }
        NSDictionary *issues = @{
            @"permission":@"请在 Cursor 用量页打开 Token Board 扩展，点「授权并同步」。",
            @"login":@"Cursor 登录状态已失效。请在已连接的 Chrome 个人资料中重新登录。",
            @"usage":@"Cursor 用量页暂未返回可读取的额度。可以稍后刷新。",
            @"identity":@"未能核验当前 Chrome 中的 Cursor 账号。请核对网页头像中的账号。",
            @"binding":@"请在账号设置中重新连接 Cursor。",
            @"browser":@"请确认已连接 Cursor 的 Chrome 个人资料有一个打开的窗口。"
        };
        completion(reading, reading ? nil : TBError(issues[state] ?: @"未收到 Chrome 扩展的刷新结果。请确认已启用最新版 Token Board 扩展。"));
    });
}

NSDictionary *TBParseAntigravityQuota(NSArray<NSString *> *lines, NSString *identity,
                                    NSTimeInterval observedAt, NSError **error) {
    NSString *expected = TBNormalizedIdentity(identity);
    NSMutableSet *accounts = [NSMutableSet set];
    NSMutableDictionary *windows = [NSMutableDictionary dictionary];
    NSString *plan = @"", *period = nil;
    NSMutableString *row = nil;
    BOOL usage = NO, gemini = NO;
    NSRegularExpression *email = [NSRegularExpression regularExpressionWithPattern:@"[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}"
                                                                           options:NSRegularExpressionCaseInsensitive error:nil];
    NSRegularExpression *percentage = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\d.])(\\d{1,3}(?:\\.\\d+)?)\\s*%"
                                                                                 options:0 error:nil];
    NSRegularExpression *countdown = [NSRegularExpression regularExpressionWithPattern:@"(?:refresh|reset)(?:es)? in\\s+([0-9a-z, ]+)"
                                                                                options:NSRegularExpressionCaseInsensitive error:nil];
    NSRegularExpression *component = [NSRegularExpression regularExpressionWithPattern:@"(\\d+)\\s*(day|hour|minute)s?" options:0 error:nil];
    NSDictionary *units = @{@"day":@86400, @"hour":@3600, @"minute":@60};
    void (^saveRow)(NSString *, NSString *) = ^(NSString *label, NSString *value) {
        if (!label || windows[label]) return;
        NSRange range = NSMakeRange(0, value.length);
        NSTextCheckingResult *number = [percentage firstMatchInString:value options:0 range:range];
        if (!number) return;
        double remaining = [[value substringWithRange:[number rangeAtIndex:1]] doubleValue];
        if (remaining > 100) return;
        NSNumber *reset = nil;
        NSTextCheckingResult *date = [countdown firstMatchInString:value options:0 range:range];
        if (date) {
            NSTimeInterval duration = 0;
            for (NSTextCheckingResult *match in [component matchesInString:value options:0 range:[date rangeAtIndex:1]]) {
                duration += [units[[value substringWithRange:[match rangeAtIndex:2]]] doubleValue] *
                    [[value substringWithRange:[match rangeAtIndex:1]] doubleValue];
            }
            if (duration > 0) reset = @(observedAt + duration);
        }
        windows[label] = TBWindow(label, 100 - remaining, reset);
    };
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *lower = line.lowercaseString;
        if ([lower hasPrefix:@"models & usage"]) usage = YES;
        if (!usage && line.length <= 200) {
            for (NSTextCheckingResult *match in [email matchesInString:line options:0 range:NSMakeRange(0, line.length)])
                [accounts addObject:TBNormalizedIdentity([line substringWithRange:match.range])];
        }
        if (!usage) continue;
        if ([lower hasPrefix:@"your plan:"]) {
            NSRange named = [line rangeOfString:@"(?:Google AI (?:Ultra(?:\\s+[0-9]+X)?|Pro|Plus)|Gemini Enterprise|Free)\\b"
                                         options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
            if (named.location != NSNotFound) plan = [line substringWithRange:named];
        }
        if ([lower isEqual:@"gemini models"]) { gemini = YES; continue; }
        if (!gemini) continue;
        if ([lower hasPrefix:@"claude and gpt models"]) break;
        NSString *label = [lower hasPrefix:@"five hour limit remaining"] ? @"5 小时" :
                          [lower hasPrefix:@"weekly limit remaining"] ? @"本周" : nil;
        if (label) {
            saveRow(period, row);
            period = label;
            row = [line mutableCopy];
        } else if (row && line.length) {
            [row appendFormat:@" %@", line];
        }
    }
    saveRow(period, row);
    if (!usage || !gemini || !windows.count) {
        if (error) *error = TBError(@"请在 Antigravity 打开 Settings → Models，显示 Gemini Models 用量后再刷新。");
        return nil;
    }
    if (!expected.length || accounts.count != 1 || ![accounts containsObject:expected]) {
        if (error) *error = TBError(@"Antigravity 当前账号与这条 Google 账号记录不一致，或页面未显示账号邮箱。");
        return nil;
    }
    NSMutableArray *ordered = [NSMutableArray array];
    for (NSString *label in @[@"5 小时", @"本周"]) if (windows[label]) [ordered addObject:windows[label]];
    NSMutableDictionary *snapshot = [TBSnapshot(ordered, @[], plan) mutableCopy];
    snapshot[@"time"] = @(observedAt);
    snapshot[@"source"] = @"antigravity";
    return snapshot;
}

static id AXAttribute(AXUIElementRef element, CFStringRef attribute) {
    CFTypeRef value = NULL;
    AXUIElementCopyAttributeValue(element, attribute, &value);
    return CFBridgingRelease(value);
}

static id AntigravitySettings(id window) {
    NSMutableArray *nodes = [NSMutableArray arrayWithObject:window];
    for (NSUInteger index = 0; index < nodes.count && index < 160; index++) {
        AXUIElementRef element = (__bridge AXUIElementRef)nodes[index];
        NSArray *children = TBArray(AXAttribute(element, kAXChildrenAttribute));
        if (!children.count) continue;
        NSString *role = TBText(AXAttribute(element, kAXRoleAttribute));
        if (![@[@"AXButton", @"AXHeading", @"AXStaticText"] containsObject:role] &&
            ([AXAttribute(element, kAXDescriptionAttribute) isEqual:@"Settings"] ||
             [AXAttribute(element, kAXTitleAttribute) isEqual:@"Settings"])) return nodes[index];
        NSUInteger capacity = 160 - nodes.count;
        if (capacity) [nodes addObjectsFromArray:[children subarrayWithRange:NSMakeRange(0, MIN(capacity, children.count))]];
    }
    return nil;
}

static void AntigravityQuotaLines(AXUIElementRef element, NSMutableArray *lines, NSUInteger *remaining) {
    if (!*remaining) return;
    --*remaining;
    NSString *role = AXAttribute(element, kAXRoleAttribute);
    if ([@[@"AXStaticText", @"AXHeading", @"AXButton"] containsObject:role ?: @""]) {
        for (id attribute in @[(__bridge id)kAXValueAttribute, (__bridge id)kAXTitleAttribute, (__bridge id)kAXDescriptionAttribute]) {
            NSString *text = TBText(AXAttribute(element, (__bridge CFStringRef)attribute));
            if (text.length && text.length <= 500 && ![lines.lastObject isEqual:text]) [lines addObject:text];
        }
    }
    for (id child in TBArray(AXAttribute(element, kAXChildrenAttribute)))
        AntigravityQuotaLines((__bridge AXUIElementRef)child, lines, remaining);
}

static NSDictionary *ReadAntigravity(NSDictionary *account, NSError **error) {
    if (!AXIsProcessTrusted()) {
        if (error) *error = TBError(@"请在系统设置 → 隐私与安全性 → 辅助功能中允许 Token Board，再刷新用量。");
        return nil;
    }
    NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.google.antigravity"];
    if (!apps.count) {
        if (error) *error = TBError(@"请打开 Antigravity 的 Settings → Models，再刷新用量。");
        return nil;
    }
    NSError *readError = nil;
    for (NSRunningApplication *app in apps) {
        AXUIElementRef application = AXUIElementCreateApplication(app.processIdentifier);
        AXUIElementSetMessagingTimeout(application, 0.5);
        // Electron exposes its web content to authorized assistive apps on request.
        AXUIElementSetAttributeValue(application, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
        NSArray *windows = TBArray(AXAttribute(application, kAXWindowsAttribute));
        CFRelease(application);
        for (id window in windows) {
            id settings = AntigravitySettings(window);
            if (!settings) continue;
            NSMutableArray *lines = [NSMutableArray array];
            NSUInteger remaining = 240;
            AntigravityQuotaLines((__bridge AXUIElementRef)settings, lines, &remaining);
            NSDictionary *snapshot = TBParseAntigravityQuota(lines, TBText(account[@"identity"]),
                                                             NSDate.date.timeIntervalSince1970, &readError);
            if (!snapshot) continue;
            NSMutableDictionary *reading = [snapshot mutableCopy];
            reading[@"amounts"] = TBArray(ReadIncoming(account, nil)[@"amounts"]);
            return reading;
        }
    }
    if (error) *error = readError ?: TBError(@"请在 Antigravity 打开 Settings → Models，显示 Gemini Models 用量后再刷新。");
    return nil;
}

NSDictionary *TBParseAntigravityCLIQuota(NSDictionary *response, NSError **error) {
    NSDictionary *command = TBDict(response[@"command"]);
    if (![response[@"status"] isEqual:@"SUCCESS"] || ![command[@"name"] isEqual:@"usage"]) {
        if (error) *error = TBError(@"Antigravity CLI 未能返回用量。请确认本机登录有效。");
        return nil;
    }
    NSArray *groups = TBArray(TBDict(command[@"data"])[@"groups"]);
    NSMutableDictionary *windows = [NSMutableDictionary new];
    NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
    NSISO8601DateFormatter *fractional = [NSISO8601DateFormatter new];
    fractional.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDictionary *labels = @{@"gemini-5h":@"5 小时", @"gemini-weekly":@"本周"};
    for (id rawGroup in groups) {
        NSDictionary *group = TBDict(rawGroup);
        if (![group[@"name"] isEqual:@"Gemini Models"]) continue;
        for (id rawBucket in TBArray(group[@"buckets"])) {
            NSDictionary *bucket = TBDict(rawBucket);
            NSString *identifier = TBText(bucket[@"id"]);
            NSString *label = labels[identifier];
            NSNumber *remaining = TBNumber(bucket[@"remaining_fraction"]);
            if (!label || windows[identifier] || !remaining || remaining.doubleValue < 0 || remaining.doubleValue > 1) continue;
            NSString *resetTime = TBText(bucket[@"reset_time"]);
            NSDate *reset = [formatter dateFromString:resetTime] ?: [fractional dateFromString:resetTime];
            windows[identifier] = TBWindow(label, 100 * (1 - remaining.doubleValue),
                                           reset.timeIntervalSince1970 > 0 ? @(reset.timeIntervalSince1970) : nil);
        }
    }
    NSMutableArray *ordered = [NSMutableArray new];
    for (NSString *identifier in @[@"gemini-5h", @"gemini-weekly"]) if (windows[identifier]) [ordered addObject:windows[identifier]];
    if (!ordered.count) {
        if (error) *error = TBError(@"Antigravity CLI 的用量报告里没有可用的 Gemini 模型额度。");
        return nil;
    }
    NSMutableDictionary *snapshot = [TBSnapshot(ordered, @[], nil) mutableCopy];
    snapshot[@"source"] = @"antigravity-cli";
    return snapshot;
}

static NSDictionary *ReadAntigravityCLI(NSDictionary *account, NSError **error) {
    NSURL *executable = LocalExecutable(@"agy");
    if (!executable) {
        if (error) *error = TBError(@"找不到 Antigravity CLI。请安装 agy 并完成 Google 登录。");
        return nil;
    }
    NSTask *task = [NSTask new];
    task.executableURL = executable;
    task.arguments = @[@"-p", @"/usage", @"--output-format", @"json", @"--print-timeout", @"8s"];
    task.currentDirectoryURL = NSFileManager.defaultManager.temporaryDirectory;
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    [environment removeObjectsForKeys:@[@"GEMINI_API_KEY", @"GOOGLE_API_KEY", @"AGY_ADC_AUTH", @"GOOGLE_APPLICATION_CREDENTIALS"]];
    task.environment = environment;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    if (![task launchAndReturnError:error]) return nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (task.running) [task terminate];
    });
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSDictionary *response = task.terminationStatus == 0 && data.length ?
        TBDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : @{};
    NSDictionary *snapshot = TBParseAntigravityCLIQuota(response, error);
    if (!snapshot) return nil;
    NSString *browserPlan = TBText(ReadIncoming(account, nil)[@"plan"]);
    if ([browserPlan rangeOfString:@"^(?:Google AI\\s+)?Ultra\\s*(?:5|10|20)X$"
                           options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location == NSNotFound) return snapshot;
    NSMutableDictionary *reading = [snapshot mutableCopy];
    reading[@"plan"] = browserPlan;
    return reading;
}

void TBFetchAccount(NSDictionary *account, TBSourceCompletion completion) {
    NSDictionary *settings = [account copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *provider = TBText(settings[@"provider"]);
        if ([provider isEqual:@"deepseek"]) {
            TBFetchDeepSeekBalance(TBSecureRead(TBText(settings[@"id"])), completion);
            return;
        }
        NSError *error = nil;
        NSDictionary *snapshot;
        if ([provider isEqual:@"chatgpt"]) snapshot = TBReadCodex(settings, &error);
        else if (TBUsesAntigravityCLI(settings)) snapshot = ReadAntigravityCLI(settings, &error);
        else if (TBUsesAntigravity(settings)) snapshot = ReadAntigravity(settings, &error);
        else snapshot = ReadIncoming(settings, &error);
        if (TBUsesAntigravity(settings) && error) os_log_info(OS_LOG_DEFAULT, "Antigravity quota: %{public}@", error.localizedDescription);
        completion(snapshot, error);
    });
}
