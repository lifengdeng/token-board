#import <AppKit/AppKit.h>
#import "Interface.h"

@interface TBApp (Verification)
- (void)showSettings:(id)sender;
- (void)addAccount:(id)sender;
- (void)openEditor:(NSString *)accountID;
- (NSView *)settingsView;
- (NSView *)boardView;
- (NSView *)detailView;
- (void)toggleBoard:(id)sender;
- (void)updatePopover;
- (void)refreshAccount:(NSDictionary *)account requestCursor:(BOOL)requestCursor;
- (void)finishNewCodexLogin:(NSString *)identifier profile:(NSDictionary *)profile error:(NSError *)error;
- (void)checkBrowserPairing;
@end

static void Check(BOOL passed, NSString *message) {
    if (passed) return;
    fprintf(stderr, "%s\n", message.UTF8String);
    exit(1);
}

static NSButton *ButtonNamed(NSView *view, NSString *title) {
    if ([view isKindOfClass:NSButton.class] && [[(NSButton *)view title] isEqual:title]) return (NSButton *)view;
    for (NSView *child in view.subviews) {
        NSButton *match = ButtonNamed(child, title);
        if (match) return match;
    }
    return nil;
}

static NSTextField *LabelNamed(NSView *view, NSString *text) {
    if ([view isKindOfClass:NSTextField.class] && [[(NSTextField *)view stringValue] isEqual:text]) return (NSTextField *)view;
    for (NSView *child in view.subviews) {
        NSTextField *match = LabelNamed(child, text);
        if (match) return match;
    }
    return nil;
}

static void Settle(void) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.32]];
}

static CGFloat SheetHeight(NSWindow *sheet) {
    return NSHeight([sheet contentRectForFrameRect:sheet.frame]);
}

static void VerifyFormats(void) {
    NSArray *antigravityPage = @[@"Example Account", @"EXAMPLE@example.com", @"Models & Usage",
        @"Your plan: Google AI Ultra You can upgrade to a higher Google AI Ultra plan.", @"Gemini Models",
        @"Weekly Limit Remaining You have used some of your weekly limit, it will fully refresh in 6 days, 18 hours. 96%",
        @"Five Hour Limit Remaining You have used some of your 5-hour limit, it will fully refresh in 4 hours, 52 minutes. 97%",
        @"Claude and GPT models", @"Weekly Limit Remaining 100%", @"Five Hour Limit Remaining 100%"];
    NSTimeInterval observed = 1796023625;
    NSDictionary *antigravity = TBParseAntigravityQuota(antigravityPage, @"example@example.com", observed, nil);
    Check([antigravity[@"source"] isEqual:@"antigravity"] && [antigravity[@"plan"] isEqual:@"Google AI Ultra"] &&
          [antigravity[@"windows"] isEqual:@[TBWindow(@"5 小时", 3, @(observed + 4 * 3600 + 52 * 60)),
                                           TBWindow(@"本周", 4, @(observed + 6 * 86400 + 18 * 3600))]],
          @"Antigravity reads the Gemini model pool and its reset countdowns, excluding the Claude/GPT pool.");
    Check([TBWeeklyResetText(antigravity, observed) isEqual:@"周重置 6天18小时"] &&
          [TBWeeklyResetText(antigravity, observed + 6 * 86400 + 17 * 3600) isEqual:@"周重置 1小时0分钟"] &&
          [TBWeeklyResetText(antigravity, observed + 6 * 86400 + 18 * 3600 - 30) isEqual:@"周重置 <1分钟"] &&
          [TBWeeklyResetText(antigravity, observed + 6 * 86400 + 18 * 3600) isEqual:@"周额度待更新"] &&
          !TBWeeklyResetText(TBSnapshot(@[TBWindow(@"5 小时", 20, @(observed + 600)),
                                          TBWindow(@"本周", 10, nil)], @[], nil), observed).length,
          @"The overview counts down only to a known weekly reset and marks readings past that reset as pending.");
    Check(!TBParseAntigravityQuota(antigravityPage, @"other@example.com", observed, nil) &&
          !TBParseAntigravityQuota(@[@"example@example.com", @"Models & Usage", @"Gemini Models", @"Claude and GPT models",
                                     @"Weekly Limit Remaining 100%"], @"example@example.com", observed, nil),
          @"Antigravity refuses a different Google account or a page with only the Claude/GPT quota available.");

    NSDictionary *geminiGroup = @{@"name":@"Gemini Models", @"buckets":@[
        @{@"id":@"gemini-weekly", @"remaining_fraction":@0.94, @"reset_time":@"2026-12-07T02:38:45.125Z"},
        @{@"id":@"gemini-5h", @"remaining_fraction":@0.8829, @"reset_time":@"2026-11-30T12:38:45Z"}
    ]};
    NSDictionary *otherGroup = @{@"name":@"Claude and GPT models", @"buckets":@[
        @{@"id":@"gemini-5h", @"remaining_fraction":@1, @"reset_time":@"1970-01-01T00:00:00Z"}
    ]};
    NSDictionary *commandData = @{@"groups":@[otherGroup, geminiGroup]};
    NSDictionary *cliQuota = TBParseAntigravityCLIQuota(
        @{@"status":@"SUCCESS", @"command":@{@"name":@"usage", @"data":commandData}}, nil);
    NSArray *windows = TBArray(cliQuota[@"windows"]);
    Check([cliQuota[@"source"] isEqual:@"antigravity-cli"] && ![cliQuota[@"plan"] length] && windows.count == 2 &&
          [windows[0][@"label"] isEqual:@"5 小时"] && [windows[1][@"label"] isEqual:@"本周"] &&
          fabs([windows[0][@"remaining"] doubleValue] - 88.29) < 0.001 &&
          fabs([windows[1][@"remaining"] doubleValue] - 94) < 0.001 &&
          [windows[0][@"resetsAt"] doubleValue] == 1796042325 &&
          fabs([windows[1][@"resetsAt"] doubleValue] - 1796611125.125) < 0.001,
          @"Antigravity CLI uses the Gemini quota, keeps UTC reset times, and leaves the unverified plan blank.");
    Check(!TBParseAntigravityCLIQuota(@{@"status":@"SUCCESS", @"command":@{@"name":@"usage",
              @"data":@{@"groups":@[otherGroup]}}}, nil) &&
          !TBParseAntigravityCLIQuota(@{@"status":@"ERROR", @"command":@{@"name":@"usage", @"data":commandData}}, nil),
          @"Antigravity CLI ignores other model groups and rejects unsuccessful commands.");
    NSDictionary *googleAccount = @{@"provider":@"gemini", @"usageSource":@"antigravity-cli",
                                     @"identity":@"example@example.com", @"detectedPlan":@"Ultra"};
    NSMutableDictionary *manualPlan = [googleAccount mutableCopy];
    manualPlan[@"plan"] = @"Google AI Ultra 5X";
    Check([TBDisplayName(googleAccount) isEqual:@"example@example.com"] && [TBPlanName(googleAccount, cliQuota) isEqual:@"Ultra"] &&
          [TBPlanName(manualPlan, cliQuota) isEqual:@"Google AI Ultra 5X"] &&
          [TBPlanName(@{@"provider":@"gemini", @"usageSource":@"antigravity-cli"}, cliQuota) isEqual:@"套餐待识别"],
          @"A CLI-backed Gemini account uses the full account identity and the saved or custom plan.");

    NSDictionary *personal = TBParseCodexIdentity(@{@"account":@{
        @"type":@"chatgpt", @"email":@"EXAMPLE@example.com", @"planType":@"plus"}, @"userId":@"user-example"}, nil);
    Check([personal[@"type"] isEqual:@"personal"] && [personal[@"identity"] isEqual:@"example@example.com"] &&
          [personal[@"detectedPlan"] isEqual:@"Plus"] && [personal[@"userID"] isEqual:@"user-example"],
          @"A personal account and its plan are read from the authenticated profile.");
    NSDictionary *workspace = TBParseCodexIdentity(@{@"account":@{
        @"type":@"chatgpt", @"planType":@"business", @"workspaceName":@"Example team"}}, nil);
    Check([workspace[@"type"] isEqual:@"workspace"] && [workspace[@"workspaceName"] isEqual:@"Example team"],
          @"A Business login fills the workspace type automatically.");
    NSDictionary *unknown = TBParseCodexIdentity(@{@"account":@{@"type":@"chatgpt", @"planType":@"future"}}, nil);
    Check([unknown[@"type"] isEqual:@"unclassified"] && ![unknown[@"detectedPlan"] length],
          @"An unknown plan is not presented as a different plan or account type.");
    Check(!TBParseCodexIdentity(@{@"account":@{@"type":@"apiKey"}}, nil), @"An API key is not a ChatGPT login.");

    NSDictionary *deepseek = @{
        @"balance_infos":@[@{@"currency":@"CNY", @"total_balance":@"86.40", @"granted_balance":@"10.00", @"topped_up_balance":@"76.40"},
                           @{@"currency":@"USD", @"total_balance":@"2.00", @"granted_balance":@"0"}]
    };
    NSDictionary *paid = TBParseDeepSeek(deepseek, nil);
    Check(TBArray(paid[@"amounts"]).count == 5, @"DeepSeek must preserve both currencies and their components.");
    Check([TBFormatAmount(paid[@"amounts"][0]) hasPrefix:@"¥"], @"CNY uses its own symbol.");
    Check(TBParseDeepSeek(@{}, nil) == nil, @"Missing balance must not display zero.");
    double now = NSDate.date.timeIntervalSince1970;
    NSDictionary *claude = @{@"rate_limits":@{@"five_hour":@{@"used_percentage":@38, @"resets_at":@(now + 600)},
                                            @"seven_day":@{@"used_percentage":@21, @"resets_at":@(now + 6000)},
                                            @"spend_limit":@{@"used_percentage":@20, @"resets_at":@(now - 60)}}};
    NSDictionary *quota = TBParseClaude(claude, nil);
    Check(TBArray(quota[@"windows"]).count == 2, @"Expired windows must be omitted.");
    Check([quota[@"windows"][0][@"remaining"] isEqual:@62], @"Claude uses 100 minus reported usage.");
    Check(TBParseClaude(@{@"transcript_path":@"/private/example.json"}, nil) == nil, @"No usage must remain unavailable.");
    NSDictionary *claudeProfile = TBParseClaudeIdentity(@{@"loggedIn":@YES, @"authMethod":@"claude.ai",
        @"email":@"EXAMPLE@example.com", @"orgId":@"workspace-example", @"orgName":@"Example Studio", @"subscriptionType":@"team"}, nil);
    Check([claudeProfile[@"identity"] isEqual:@"example@example.com"] &&
          [claudeProfile[@"detectedPlan"] isEqual:@"Team"] && [claudeProfile[@"type"] isEqual:@"workspace"],
          @"Claude account details come from the authenticated CLI status.");
    Check(!TBParseClaudeIdentity(@{@"loggedIn":@YES, @"authMethod":@"api_key"}, nil),
          @"Claude API credentials do not masquerade as a subscription.");
}

static void VerifySettings(void) {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [app finishLaunching];
    TBApp *ui = [[TBApp alloc] initWithDemo:YES];
    TBStore *store = [ui valueForKey:@"store"];
    Check(store.accounts.count == 8, @"The demonstration starts with eight configured accounts.");
    NSArray *demoAccounts = [store.accounts copy];
    [store.accounts removeAllObjects];
    NSView *emptyView = [ui settingsView];
    NSButton *emptyAction = ButtonNamed(emptyView, @"添加账号");
    CGFloat workspaceCenter = NSMidX(emptyView.bounds);
    Check(emptyAction && NSHeight(emptyAction.frame) >= 44, @"The empty-state primary action is at least 44 points tall.");
    Check(fabs(NSMidX(emptyAction.frame) - workspaceCenter) <= 1, @"The primary action is centered in the workspace.");
    [store.accounts addObjectsFromArray:demoAccounts];
    NSView *board = [ui boardView];
    NSDictionary *firstQuota = [store snapshot:demoAccounts[0][@"id"]][@"windows"][0];
    NSString *overviewReset = [TBClockText(firstQuota[@"resetsAt"], @"M/d HH:mm") stringByAppendingString:@" 重置"];
    NSTextField *quotaValue = LabelNamed(board, @"64%");
    NSTextField *heading = LabelNamed(board, @"Token Board (7) · 演示模式");
    Check(heading && quotaValue && quotaValue.font.pointSize < 19 &&
          !LabelNamed(board, overviewReset) && !ButtonNamed(board, @"添加账号") && !ButtonNamed(board, @"退出 Token Board"),
          @"The overview uses a compact title, visible-account count, and quota summary.");
    NSString *geminiReset = TBWeeklyResetText([store snapshot:demoAccounts[2][@"id"]], NSDate.date.timeIntervalSince1970);
    NSTextField *tier = LabelNamed(board, @"Ultra 5X");
    NSTextField *countdown = LabelNamed(board, [@"· " stringByAppendingString:geminiReset]);
    Check(tier && countdown && tier.superview == countdown.superview && NSMaxX(tier.frame) < NSMinX(countdown.frame) &&
          NSMinY(tier.frame) == NSMinY(countdown.frame) && NSMaxX(countdown.frame) < NSMinX(LabelNamed(board, @"72%").frame),
          [NSString stringWithFormat:@"Gemini countdown %@ layout: tier %@, countdown %@, quota %@, same row %d.",
           geminiReset, NSStringFromRect(tier.frame), NSStringFromRect(countdown.frame),
           NSStringFromRect(LabelNamed(board, @"72%").frame), tier.superview == countdown.superview]);
    NSView *geminiRow = tier.superview;
    NSView *selectionBackground = geminiRow.subviews.firstObject;
    NSButton *rowButton = nil;
    for (NSView *view in geminiRow.subviews) {
        if (![view isKindOfClass:NSButton.class]) continue;
        rowButton = (NSButton *)view;
        break;
    }
    Check(rowButton && selectionBackground.isHidden,
          @"The account row has a hidden highlight layer behind its content.");
    NSColor *originalColor = tier.textColor;
    NSEvent *hoverEnter = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 trackingNumber:0 userData:NULL];
    NSEvent *hoverExit = [NSEvent enterExitEventWithType:NSEventTypeMouseExited location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 trackingNumber:0 userData:NULL];
    [rowButton mouseEntered:hoverEnter];
    Check(!selectionBackground.isHidden && [tier.textColor isEqual:NSColor.alternateSelectedControlTextColor] &&
          [countdown.textColor isEqual:NSColor.alternateSelectedControlTextColor],
          @"Hover highlights the row behind its content and changes both the plan and reset text.");
    [rowButton mouseExited:hoverExit];
    Check(selectionBackground.isHidden && [tier.textColor isEqual:originalColor],
          @"Leaving a row restores its ordinary background and text.");
    Check([heading.font isEqual:[NSFont systemFontOfSize:heading.font.pointSize weight:NSFontWeightRegular]] &&
          [quotaValue.font isEqual:[NSFont monospacedDigitSystemFontOfSize:quotaValue.font.pointSize weight:NSFontWeightRegular]],
          @"The overview heading and percentages use regular-weight text.");
    [ui setValue:demoAccounts[0][@"id"] forKey:@"overviewAccountID"];
    NSString *detailReset = [TBClockText(firstQuota[@"resetsAt"], @"M 月 d 日 HH:mm") stringByAppendingString:@" 重置"];
    NSView *firstDetail = [ui detailView];
    Check(LabelNamed(firstDetail, detailReset), @"The quota detail shows the reset time.");
    NSTextField *detailName = LabelNamed(firstDetail, TBDisplayName(demoAccounts[0]));
    NSButton *back = ButtonNamed(firstDetail, @"总览");
    NSButton *edit = ButtonNamed(firstDetail, @"编辑账号");
    Check(detailName.font.pointSize == heading.font.pointSize &&
          back && NSHeight(back.frame) <= 30 && back.font.pointSize <= 12 &&
          edit && NSHeight(edit.frame) <= 30 && edit.font.pointSize <= 12,
          @"The detail title and controls match the compact overview scale.");
    Check(LabelNamed(board, @"Cursor 模型") && LabelNamed(board, @"其他模型") && LabelNamed(board, @"81%"),
          @"The overview shows all three Cursor quota groups, including the weekly allowance.");
    NSRect singlePeriod = quotaValue.frame;
    NSRect twoFirst = LabelNamed(board, @"72%").frame;
    NSRect twoLast = LabelNamed(board, @"91%").frame;
    NSRect threeFirst = LabelNamed(board, @"88%").frame;
    NSRect threeMiddle = LabelNamed(board, @"61%").frame;
    NSRect threeLast = LabelNamed(board, @"81%").frame;
    Check(NSWidth(singlePeriod) == NSWidth(twoFirst) && NSWidth(singlePeriod) == NSWidth(twoLast) &&
          NSWidth(singlePeriod) == NSWidth(threeFirst) && NSWidth(singlePeriod) == NSWidth(threeMiddle) &&
          NSWidth(singlePeriod) == NSWidth(threeLast) && NSMinX(singlePeriod) == NSMinX(twoLast) &&
          NSMinX(singlePeriod) == NSMinX(threeLast) && NSMinX(twoFirst) == NSMinX(threeMiddle) &&
          NSMinX(threeFirst) < NSMinX(threeMiddle) && NSMinX(threeMiddle) < NSMinX(threeLast),
          @"One, two, and three quota periods share equal-width, right-aligned columns.");
    NSMutableDictionary *cursor = [store account:demoAccounts[3][@"id"]];
    NSString *cursorName = cursor[@"name"];
    [cursor removeObjectForKey:@"name"];
    NSString *shortEmail = @"sam@example.com";
    cursor[@"identity"] = shortEmail;
    NSTextField *singleLineEmail = LabelNamed([ui boardView], shortEmail);
    Check(singleLineEmail.usesSingleLineMode && singleLineEmail.cell.cellSize.width <= NSWidth(singleLineEmail.frame),
          @"A typical email fits on one line even alongside three quota groups.");
    NSString *longEmail = @"long.cursor.account@workspace.example.com";
    cursor[@"identity"] = longEmail;
    NSView *boardWithEmail = [ui boardView];
    NSTextField *emailLabel = LabelNamed(boardWithEmail, longEmail);
    Check(emailLabel && !emailLabel.usesSingleLineMode && NSHeight(emailLabel.frame) > 30 &&
          NSMaxX(emailLabel.frame) < NSMinX(LabelNamed(boardWithEmail, @"Cursor 模型").frame),
          @"Long email addresses wrap inside the account column alongside three quota groups.");
    cursor[@"name"] = cursorName;
    [cursor removeObjectForKey:@"identity"];
    NSMutableDictionary *google = [store account:demoAccounts[2][@"id"]];
    NSString *googleID = google[@"id"];
    NSDictionary *browserSnapshot = [store snapshot:googleID];
    Check(LabelNamed(board, @"Gemini 网页") && browserSnapshot.count,
          @"Existing Gemini accounts show the browser source for their quota.");
    google[@"usageSource"] = @"antigravity";
    Check(![store snapshot:googleID].count && LabelNamed([ui boardView], @"Antigravity"),
          @"A source switch never displays cached browser quota under the Antigravity label.");
    [ui setValue:googleID forKey:@"overviewAccountID"];
    NSString *permissionIssue = @"请在系统设置 → 隐私与安全性 → 辅助功能中允许 Token Board，再刷新用量。";
    store.errors[googleID] = permissionIssue;
    Check(LabelNamed([ui detailView], permissionIssue), @"Antigravity still explains the blocker if no reading exists.");
    NSMutableDictionary *cachedAntigravity = [TBSnapshot(@[TBWindow(@"5 小时", 9, nil)], @[], @"Google AI Ultra") mutableCopy];
    cachedAntigravity[@"source"] = @"antigravity";
    store.snapshots[googleID] = cachedAntigravity;
    NSView *detail = [ui detailView];
    NSString *cachedCaption = [@"Ultra 5X · 上次读数 " stringByAppendingString:TBClockText(cachedAntigravity[@"time"], @"M 月 d 日 HH:mm")];
    NSTextField *caption = LabelNamed(detail, cachedCaption);
    Check(LabelNamed(detail, @"91%") && !LabelNamed(detail, permissionIssue) && [caption.toolTip isEqual:permissionIssue],
          @"Cached Antigravity readings show one timestamp instead of the permission paragraph.");
    [store.errors removeObjectForKey:googleID];
    store.snapshots[googleID] = browserSnapshot;
    [ui setValue:nil forKey:@"overviewAccountID"];
    [google removeObjectForKey:@"usageSource"];
    NSStatusItem *menuItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    menuItem.button.title = @"Token Board";
    [ui setValue:menuItem forKey:@"statusItem"];
    [ui toggleBoard:nil];
    Settle();
    NSPanel *panel = [ui valueForKey:@"boardPanel"];
    Check(panel.isVisible && !panel.isOpaque && !(panel.styleMask & NSWindowStyleMaskTitled),
          @"The actual menu panel remains a borderless floating window.");
    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    if (glassClass) {
        NSView *surface = panel.contentView;
        NSView *glass = surface.subviews.firstObject;
        CGFloat radius = glass.layer.cornerRadius;
        CGFloat padding = NSMinX(glass.frame);
        Check(!panel.hasShadow && [glass isKindOfClass:glassClass] && radius > 0 &&
              glass.layer.masksToBounds && [[glass valueForKey:@"cornerRadius"] doubleValue] == radius &&
              padding > 0 && NSEqualRects(glass.frame, NSInsetRect(surface.bounds, padding, padding)) &&
              LabelNamed([glass valueForKey:@"contentView"], @"Token Board (7) · 演示模式"),
              @"The panel leaves room for the rounded shadow around the clipped native glass.");
    } else {
        NSVisualEffectView *material = (NSVisualEffectView *)panel.contentView;
        Check(panel.hasShadow && [material isKindOfClass:NSVisualEffectView.class] &&
              material.blendingMode == NSVisualEffectBlendingModeBehindWindow &&
              material.material == NSVisualEffectMaterialPopover,
              @"Older systems use behind-window popover material.");
        NSImage *mask = material.maskImage;
        NSBitmapImageRep *maskPixels = [NSBitmapImageRep imageRepWithData:mask.TIFFRepresentation];
        NSInteger right = maskPixels.pixelsWide - 1;
        NSInteger bottom = maskPixels.pixelsHigh - 1;
        Check(mask.capInsets.bottom > 0 && maskPixels &&
              [maskPixels colorAtX:0 y:0].alphaComponent == 0 && [maskPixels colorAtX:right y:0].alphaComponent == 0 &&
              [maskPixels colorAtX:0 y:bottom].alphaComponent == 0 && [maskPixels colorAtX:right y:bottom].alphaComponent == 0 &&
              [maskPixels colorAtX:right / 2 y:bottom / 2].alphaComponent == 1,
              @"AppKit receives a rounded material mask to shape the floating window's shadow.");
    }
    [ui toggleBoard:nil];
    Check(!panel.isVisible, @"Clicking the menu item again dismisses the panel.");
    Check(![ui valueForKey:@"boardCountdownTimer"], @"The countdown timer stops when the panel closes.");
    [NSStatusBar.systemStatusBar removeStatusItem:menuItem];
    [ui showSettings:nil];
    NSWindow *window = [ui valueForKey:@"settingsWindow"];
    [window setFrameOrigin:NSMakePoint(-9000, -9000)];
    Check(LabelNamed(window.contentView, @"ChatGPT (3)") && LabelNamed(window.contentView, @"Gemini (1)") &&
          LabelNamed(window.contentView, @"Business") && ButtonNamed(window.contentView, @"退出 Token Board") &&
          !LabelNamed(window.contentView, @"ChatGPT · 个人账号") &&
          !ButtonNamed(window.contentView, @"全部账号"),
          @"The single account page groups by product, counts accounts, and shows the plan for each row.");
    [ui openEditor:google[@"id"]];
    Settle();
    NSWindow *googleEditor = [ui valueForKey:@"editorWindow"];
    NSPopUpButton *googleSource = [ui valueForKey:@"googleUsageField"];
    Check([googleSource.selectedItem.title isEqual:@"Gemini 网页"] && [googleSource itemWithTitle:@"Antigravity · Gemini 模型"],
          @"Existing Gemini accounts can select either quota source from the edit sheet.");
    NSView *googleUsagePanel = [ui valueForKey:@"googleUsagePanel"];
    NSView *editorOptions = [ui valueForKey:@"editorOptions"];
    CGFloat webHeight = SheetHeight(googleEditor);
    Check(googleUsagePanel.hidden, @"Browser sync does not leave an empty accessibility panel in the form.");
    NSTextField *googlePlan = [ui valueForKey:@"planField"];
    googlePlan.stringValue = @"Ultra 10X";
    [googleSource selectItemWithTitle:@"Antigravity · Gemini 模型"];
    [NSApp sendAction:googleSource.action to:googleSource.target from:googleSource];
    Check(!googleUsagePanel.hidden && NSMinX(googleUsagePanel.frame) == NSMinX(googleSource.frame) &&
          NSMaxX(googleUsagePanel.frame) == NSMaxX(googleSource.frame) &&
          NSMinY(editorOptions.frame) - NSMaxY(googleUsagePanel.frame) >= 8 &&
          SheetHeight(googleEditor) > webHeight && [googlePlan.stringValue isEqual:@"Ultra 10X"],
          @"Antigravity help aligns to the source selector and leaves room before the other options without clearing edits.");
    [googleSource selectItemWithTitle:@"Gemini 网页"];
    [NSApp sendAction:googleSource.action to:googleSource.target from:googleSource];
    Check(googleUsagePanel.hidden && fabs(SheetHeight(googleEditor) - webHeight) <= 1,
          @"Switching back to Gemini web collapses the form to its original height.");
    [ButtonNamed(googleEditor.contentView, @"取消") performClick:nil];
    Settle();
    [ButtonNamed(window.contentView, @"刷新与提醒") performClick:nil];
    Check(ButtonNamed(window.contentView, @"返回账号") != nil, @"Notifications and refresh settings remain accessible.");
    [ButtonNamed(window.contentView, @"返回账号") performClick:nil];
    [ButtonNamed(window.contentView, @"添加账号") performClick:nil];
    Settle();
    NSWindow *editor = [ui valueForKey:@"editorWindow"];
    Check(editor != nil && editor == window.attachedSheet, @"Add opens the actual edit sheet.");
    NSButton *signIn = ButtonNamed(editor.contentView, @"使用 ChatGPT 登录");
    Check(signIn && !LabelNamed(editor.contentView, @"显示名称") && !LabelNamed(editor.contentView, @"账号类型") &&
          ![ui valueForKey:@"secretField"], @"Adding ChatGPT only asks for provider choice and sign-in.");
    CGFloat compactHeight = SheetHeight(editor);
    Check(compactHeight - NSMaxY(signIn.frame) <= 30,
          @"The actual ChatGPT sheet ends shortly below its action buttons.");
    Check(store.accounts.count == 8, @"Opening the add form must not create a record.");
    NSPopUpButton *provider = [ui valueForKey:@"providerField"];
    [provider selectItemWithTitle:@"DeepSeek API"];
    [NSApp sendAction:provider.action to:provider.target from:provider];
    Check([[ui valueForKey:@"secretField"] isKindOfClass:NSSecureTextField.class] &&
          ButtonNamed(editor.contentView, @"验证并添加") && !LabelNamed(editor.contentView, @"显示名称"),
          @"DeepSeek exposes a single secure API Key field.");
    Check(fabs(SheetHeight(editor) - compactHeight - 43) <= 1, @"The DeepSeek sheet adds just one input row.");
    provider = [ui valueForKey:@"providerField"];
    [provider selectItemWithTitle:@"ChatGPT"];
    [NSApp sendAction:provider.action to:provider.target from:provider];
    Check(fabs(SheetHeight(editor) - compactHeight) <= 1, @"Switching back restores the compact sheet height.");
    NSString *abandonedLogin = NSUUID.UUID.UUIDString;
    [ui setValue:abandonedLogin forKey:@"pendingCodexAccountID"];
    NSMutableSet *pendingLogins = [ui valueForKey:@"loginPending"];
    [pendingLogins addObject:abandonedLogin];
    [ButtonNamed(editor.contentView, @"取消") performClick:nil];
    Settle();
    [ui finishNewCodexLogin:abandonedLogin profile:@{@"type":@"personal", @"identity":@"abandoned@example.com"} error:nil];
    Check(store.accounts.count == 8 && ![pendingLogins containsObject:abandonedLogin],
          @"A completed callback after cancellation must not add an account.");
    [ButtonNamed(window.contentView, @"添加账号") performClick:nil];
    Settle();
    editor = [ui valueForKey:@"editorWindow"];
    [ButtonNamed(editor.contentView, @"使用 ChatGPT 登录") performClick:nil];
    Settle();
    Check(store.accounts.count == 9, @"A second account of an already-used type must be saved.");
    Check([store.accounts.lastObject[@"identity"] isEqual:@"new-demo@example.com"] &&
          [store.accounts.lastObject[@"detectedPlan"] isEqual:@"Plus"], @"A successful login supplies account metadata.");
    NSString *accountID = store.accounts.lastObject[@"id"];
    Check([TBDisplayName([store account:accountID]) isEqual:@"new-demo@example.com"],
          @"A new account displays its full email.");
    [store account:accountID][@"name"] = @"测试个人账号";

    [ui openEditor:accountID];
    Settle();
    editor = [ui valueForKey:@"editorWindow"];
    NSTextField *plan = [ui valueForKey:@"planField"];
    Check(!LabelNamed(editor.contentView, @"显示名称") && !LabelNamed(editor.contentView, @"账号类型") &&
          LabelNamed(editor.contentView, @"new-demo@example.com") &&
          NSMinY(plan.frame) - NSMinY(LabelNamed(editor.contentView, @"服务").frame) == 43,
          @"The edit sheet shows the plan directly below the service and still shows the connected email.");
    plan.stringValue = @"Pro 20X";
    NSButton *visible = [ui valueForKey:@"visibleField"];
    visible.state = NSControlStateValueOff;
    [ButtonNamed(editor.contentView, @"保存") performClick:nil];
    Settle();
    Check([[store account:accountID][@"visible"] isEqual:@NO], @"Visibility is saved.");
    Check([[store account:accountID][@"plan"] isEqual:@"Pro 20X"] &&
          [TBDisplayName([store account:accountID]) isEqual:@"测试个人账号"],
          @"Saving a plan preserves a previously saved display name.");
    Check(![[[store visibleAccounts] valueForKey:@"id"] containsObject:accountID], @"Hiding excludes only the chosen account.");

    [ui openEditor:accountID];
    Settle();
    editor = [ui valueForKey:@"editorWindow"];
    plan = [ui valueForKey:@"planField"];
    Check([plan.stringValue isEqual:@"Pro 20X"], @"The editor loads the saved plan.");
    [ButtonNamed(editor.contentView, @"移除账号") performClick:nil];
    Settle();
    NSWindow *confirmation = editor.attachedSheet;
    Check(confirmation != nil, @"Remove requires the real confirmation sheet.");
    [ButtonNamed(confirmation.contentView, @"移除账号") performClick:nil];
    Settle();
    Check(store.accounts.count == 8 && ![store account:accountID], @"Confirmation removes just this account.");

    [ButtonNamed(window.contentView, @"添加账号") performClick:nil];
    Settle();
    editor = [ui valueForKey:@"editorWindow"];
    provider = [ui valueForKey:@"providerField"];
    [provider selectItemWithTitle:@"Gemini"];
    [NSApp sendAction:provider.action to:provider.target from:provider];
    NSButton *connectGemini = ButtonNamed(editor.contentView, @"连接 Gemini");
    Check(connectGemini && fabs(SheetHeight(editor) - compactHeight) <= 1 &&
          !LabelNamed(editor.contentView, @"显示名称") && !LabelNamed(editor.contentView, @"账号类型") && ![ui valueForKey:@"secretField"],
          @"Gemini uses the compact connection sheet with no account inputs.");
    CGFloat connectionWidth = NSWidth(editor.contentView.bounds);
    [ButtonNamed(editor.contentView, @"安装 Chrome 扩展…") performClick:nil];
    Settle();
    Check(NSWidth(editor.contentView.bounds) > connectionWidth &&
          ButtonNamed(editor.contentView, @"打开扩展页并复制路径"), @"The extension guide gives its steps extra width.");
    for (NSView *step in editor.contentView.subviews) {
        if (![step isKindOfClass:NSTextField.class]) continue;
        NSTextField *label = (NSTextField *)step;
        CGFloat labelWidth = [label.stringValue sizeWithAttributes:@{NSFontAttributeName:label.font}].width;
        Check(label.usesSingleLineMode && labelWidth + 8 < NSWidth(label.bounds), @"Every guide label fits on one line.");
    }
    [ButtonNamed(editor.contentView, @"返回") performClick:nil];
    Settle();
    Check(fabs(NSWidth(editor.contentView.bounds) - connectionWidth) <= 1 &&
          ButtonNamed(editor.contentView, @"连接 Gemini") == connectGemini, @"Returning restores the selected service and compact sheet.");
    Check(store.accounts.count == 8, @"Selecting Gemini creates no account before connecting.");
    [connectGemini performClick:nil];
    Settle();
    NSDictionary *gemini = store.accounts.lastObject;
    Check(store.accounts.count == 9 && [gemini[@"provider"] isEqual:@"gemini"] &&
          [gemini[@"identity"] isEqual:@"gemini-demo@example.com"] &&
          [gemini[@"detectedPlan"] isEqual:@"Ultra 5X"] &&
          TBArray([store snapshot:gemini[@"id"]][@"windows"]).count == 1 &&
          LabelNamed(window.contentView, @"Gemini (2)") && LabelNamed(window.contentView, @"gemini-demo@example.com"),
          @"Gemini connection saves the recognized account and quota, then updates the grouped list.");

    NSArray *connections = @[
        @[@"Claude", @"使用 Claude 登录", @"claude", @"claude-demo@example.com", @"Max"],
        @[@"WorkBuddy", @"连接 WorkBuddy", @"workbuddy", @"139****7890", @"标准版"],
        @[@"DeepSeek API", @"验证并添加", @"deepseek", @"", @"预付费"],
        @[@"Cursor", @"连接 Cursor", @"cursor", @"cursor-demo@example.com", @"Pro"],
    ];
    for (NSArray *connection in connections) {
        [ButtonNamed(window.contentView, @"添加账号") performClick:nil];
        Settle();
        editor = [ui valueForKey:@"editorWindow"];
        provider = [ui valueForKey:@"providerField"];
        [provider selectItemWithTitle:connection[0]];
        [NSApp sendAction:provider.action to:provider.target from:provider];
        NSButton *connect = ButtonNamed(editor.contentView, connection[1]);
        BOOL api = [connection[2] isEqual:@"deepseek"];
        Check(connect && !LabelNamed(editor.contentView, @"显示名称") && !LabelNamed(editor.contentView, @"账号类型") &&
              ([ui valueForKey:@"secretField"] != nil) == api, @"The selected service only shows its required setup.");
        NSUInteger before = store.accounts.count;
        if (api) {
            [connect performClick:nil];
            Check(store.accounts.count == before && [ui valueForKey:@"editorWindow"] == editor,
                  @"An empty API Key leaves the sheet open without creating an account.");
            NSTextField *key = [ui valueForKey:@"secretField"];
            key.stringValue = @"demo-test-key";
        }
        [connect performClick:nil];
        Settle();
        NSDictionary *account = store.accounts.lastObject;
        NSDictionary *snapshot = [store snapshot:account[@"id"]];
        Check(store.accounts.count == before + 1 && [account[@"provider"] isEqual:connection[2]] &&
              [TBText(account[@"identity"]) isEqual:connection[3]] &&
              [TBPlanName(account, snapshot) isEqual:connection[4]] && !account[@"apiKey"],
              @"The service adds a record with verified metadata without storing the secret in account data.");
        if (api || [connection[2] isEqual:@"workbuddy"]) {
            Check(TBArray(snapshot[@"amounts"]).count > 0, @"Balances are available right after the first successful sync.");
        }
    }
    [window orderOut:nil];
}

static void VerifyBrowserImport(void) {
    TBApp *ui = [[TBApp alloc] initWithDemo:NO];
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *pairCode = NSUUID.UUID.UUIDString;
    NSString *flow = NSUUID.UUID.UUIDString;
    [ui setValue:@"gemini" forKey:@"editingProvider"];
    [ui setValue:identifier forKey:@"pendingBrowserID"];
    [ui setValue:pairCode forKey:@"pendingBrowserCode"];
    [ui setValue:flow forKey:@"pendingBrowserFlow"];
    [ui setValue:[NSDate dateWithTimeIntervalSinceNow:60] forKey:@"pendingBrowserExpiry"];
    Check(TBPrepareBrowserLink(@"gemini", identifier, pairCode, flow, nil), @"The real app can prepare a local browser flow.");
    [ui checkBrowserPairing];
    Check(![[ui valueForKey:@"store"] account:identifier], @"An open browser flow alone creates no Gemini account.");

    NSURL *incoming = TBScopedDirectory(@"Incoming", identifier);
    NSDictionary *binding = @{@"identity":@"example@example.com", @"pairCode":pairCode};
    NSMutableDictionary *reading = [TBSnapshot(@[TBWindow(@"本周", 26, nil)], @[], @"Ultra") mutableCopy];
    reading[@"identity"] = binding[@"identity"];
    Check(TBWriteJSON(binding, [incoming URLByAppendingPathComponent:@"browserProfile.json"], nil) &&
          TBWriteJSON(reading, [incoming URLByAppendingPathComponent:@"gemini.json"], nil), @"Browser output is available to the app.");
    [ui checkBrowserPairing];
    TBStore *saved = [[TBStore alloc] initWithDemo:NO];
    Check([[saved account:identifier][@"identity"] isEqual:@"example@example.com"] &&
          [[saved snapshot:identifier][@"windows"][0][@"remaining"] isEqual:@74] &&
          !TBReadBrowserLink(@"gemini", identifier, pairCode).count,
          @"The real app imports browser output, saves the account and remaining percentage, and closes the pending flow.");
}

static void VerifyCursorRefreshState(void) {
    TBApp *ui = [[TBApp alloc] initWithDemo:NO];
    TBStore *store = [ui valueForKey:@"store"];
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *identity = @"cursor-refresh@example.com";
    NSMutableDictionary *cursor = [@{@"id":identifier, @"provider":@"cursor", @"identity":identity} mutableCopy];
    [store.accounts addObject:cursor];
    NSMutableDictionary *reading = [TBSnapshot(@[TBWindow(@"Cursor 模型", 11, nil)], @[], @"Pro") mutableCopy];
    reading[@"identity"] = identity;
    NSURL *incoming = [TBScopedDirectory(@"Incoming", identifier) URLByAppendingPathComponent:@"cursor.json"];
    Check([store saveSnapshot:reading accountID:identifier error:nil] && TBWriteJSON(reading, incoming, nil),
          @"The Cursor account has an unchanged reading in the Chrome cache.");

    NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.button.title = @"Token Board";
    [ui setValue:item forKey:@"statusItem"];
    [ui toggleBoard:nil];
    [ui setValue:identifier forKey:@"overviewAccountID"];
    [ui refreshAccount:cursor requestCursor:NO];
    NSSet *pending = [ui valueForKey:@"pending"];
    Check(![pending containsObject:identifier], @"An unchanged Chrome cache read leaves manual refresh available.");
    [ui refreshAccount:cursor requestCursor:YES];
    [ui updatePopover];
    NSPanel *panel = [ui valueForKey:@"boardPanel"];
    Check([pending containsObject:identifier] && LabelNamed(panel.contentView, @"Pro · 正在刷新…"),
          @"The manual refresh starts even when a background cache read is still in flight.");
    Settle();
    NSString *error = @"请在账号设置中重新连接 Cursor。";
    Check(![pending containsObject:identifier] && !LabelNamed(panel.contentView, @"Pro · 正在刷新…") &&
          LabelNamed(panel.contentView, error) && LabelNamed(panel.contentView, @"89%"),
          @"A failed refresh clears the visible busy state and preserves the previous reading.");
    [ui toggleBoard:nil];
    [NSStatusBar.systemStatusBar removeStatusItem:item];
}

int main(void) {
    @autoreleasepool {
        VerifyFormats();
        VerifySettings();
        VerifyBrowserImport();
        VerifyCursorRefreshState();
        puts("Verified compact AppKit connection sheets for all services, account editing and removal, and quota formats.");
        return 0;
    }
}
