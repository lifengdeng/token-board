#import "Interface.h"
#import <ApplicationServices/ApplicationServices.h>
#import <UserNotifications/UserNotifications.h>

static const CGFloat OverviewWidth = 460;
static const CGFloat OverviewRowHeight = 54;
static const CGFloat OverviewInset = 18;
static const CGFloat BoardCornerRadius = 17;
static const CGFloat BoardShadowPadding = 20;
static const CGFloat SettingsWidth = 800;
static const CGFloat SettingsHeight = 552;
static const CGFloat SettingsInset = 32;
static const CGFloat SettingsHeaderHeight = 92;
static const CGFloat EditorWidth = 560;
static const CGFloat EditorHeight = 424;
static const CGFloat EditorOptionsTop = 224;
static const CGFloat GoogleWebSpacing = 67;
static const CGFloat AntigravitySpacing = 116;
static const CGFloat LoginSheetHeight = 262;
static const CGFloat ExtensionGuideWidth = 640;

static NSColor *HexColor(NSUInteger color) {
    return [NSColor colorWithSRGBRed:(color >> 16 & 255) / 255.0
                               green:(color >> 8 & 255) / 255.0
                                blue:(color & 255) / 255.0 alpha:1];
}

static NSColor *ToneWithOpacity(NSUInteger light, NSUInteger dark, CGFloat opacity) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSString *variant = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        NSColor *color = HexColor([variant isEqual:NSAppearanceNameDarkAqua] ? dark : light);
        return [color colorWithAlphaComponent:opacity];
    }];
}

static NSColor *Tone(NSUInteger light, NSUInteger dark) { return ToneWithOpacity(light, dark, 1); }

static NSColor *Primary(void) { return Tone(0x181a21, 0xf4f5f8); }
static NSColor *Muted(void) { return Tone(0x656975, 0xa4a8b4); }
static NSColor *Accent(void) { return Tone(0x484abc, 0xa4a8ff); }
static NSColor *Warning(void) { return Tone(0x945319, 0xffb978); }
static NSColor *Line(void) { return Tone(0xe9eaf0, 0x31323a); }
static NSColor *Surface(void) { return Tone(0xffffff, 0x18191f); }
static NSColor *Sidebar(void) { return Tone(0xf8f8fa, 0x1f2027); }
static NSColor *Selection(void) { return Tone(0xefedf9, 0x2d2b45); }
static NSColor *BoardMuted(void) { return Tone(0x343741, 0xc2c6d0); }

static BOOL UsesBrowserConnection(NSString *provider) {
    return [@[@"gemini", @"workbuddy", @"cursor"] containsObject:provider ?: @""];
}

static NSRect CenteredRect(NSRect space, CGFloat width, CGFloat height) {
    return NSMakeRect(round(NSMidX(space) - width / 2), round(NSMidY(space) - height / 2), width, height);
}

@interface TBPanel : NSView
@property (nonatomic) NSColor *fill;
@property NSColor *stroke;
@property CGFloat radius;
@end

@implementation TBPanel
- (BOOL)isFlipped { return YES; }
- (void)setFill:(NSColor *)fill {
    _fill = fill;
    self.needsDisplay = YES;
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (!self.fill && !self.stroke) return;
    NSRect rect = self.stroke ? NSInsetRect(self.bounds, 0.5, 0.5) : self.bounds;
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:self.radius yRadius:self.radius];
    if (self.fill) { [self.fill setFill]; [shape fill]; }
    if (self.stroke) { [self.stroke setStroke]; shape.lineWidth = 1; [shape stroke]; }
}
@end

@interface TBBoardPanel : NSPanel
@end

@implementation TBBoardPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface TBBoardShadowView : NSView
- (NSRect)glassRect;
@end

@implementation TBBoardShadowView
- (NSRect)glassRect {
    return NSInsetRect(self.bounds, BoardShadowPadding, BoardShadowPadding);
}

- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:self.glassRect
                                                       xRadius:BoardCornerRadius yRadius:BoardCornerRadius];
    NSBezierPath *exterior = [NSBezierPath bezierPathWithRect:self.bounds];
    [exterior appendBezierPath:rim];
    exterior.windingRule = NSEvenOddWindingRule;

    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.27];
    shadow.shadowBlurRadius = 10;
    shadow.shadowOffset = NSMakeSize(0, -1);
    [NSGraphicsContext saveGraphicsState];
    // Leave the glass interior clear so the shadow cannot darken its backdrop.
    [exterior addClip];
    [shadow set];
    [NSColor.blackColor setFill];
    [rim fill];
    [NSGraphicsContext restoreGraphicsState];
}
@end

typedef NS_ENUM(NSInteger, TBButtonStyle) {
    TBButtonSecondary, TBButtonPrimary, TBButtonIcon, TBButtonOverlay, TBButtonDestructive
};

typedef void (^TBHighlightChange)(BOOL highlighted);

@interface TBButton : NSButton
@property id payload;
@property TBButtonStyle visualStyle;
@property NSTrackingArea *hoverArea;
@property BOOL hovered;
@property (copy) TBHighlightChange highlightChanged;
@end
@implementation TBButton
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    NSTrackingAreaOptions active = [self.window isKindOfClass:TBBoardPanel.class] ?
        NSTrackingActiveInKeyWindow : NSTrackingActiveInActiveApp;
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | active | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}
- (void)updateHighlightAppearance {
    self.needsDisplay = YES;
    if (self.highlightChanged) self.highlightChanged(self.hovered || self.highlighted);
}
- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; [self updateHighlightAppearance]; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; [self updateHighlightAppearance]; }
- (void)highlight:(BOOL)flag { [super highlight:flag]; [self updateHighlightAppearance]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL hover = self.hovered || self.highlighted;
    BOOL focused = self.window.isKeyWindow && self.window.firstResponder == self;
    BOOL primary = self.visualStyle == TBButtonPrimary;
    BOOL overlay = self.visualStyle == TBButtonOverlay;
    BOOL icon = self.visualStyle == TBButtonIcon;
    NSColor *foreground = primary ? Tone(0xffffff, 0x161720) : Primary();
    NSColor *background = nil;
    NSColor *border = nil;
    if (primary) background = hover ? Tone(0x373943, 0xe0e0ef) : Tone(0x23242c, 0xf4f4fa);
    if (self.visualStyle == TBButtonSecondary) {
        background = hover ? Sidebar() : Surface();
        border = Line();
    }
    if (icon) {
        foreground = hover ? NSColor.alternateSelectedControlTextColor : Muted();
        if (hover) background = NSColor.selectedContentBackgroundColor;
    }
    if (self.visualStyle == TBButtonDestructive) {
        foreground = Tone(0xa92f3c, 0xff9da6);
        if (hover) background = Tone(0xfdf1f2, 0x36242b);
    }
    if (!self.enabled && !overlay) {
        foreground = icon ? NSColor.disabledControlTextColor : Muted();
        background = icon ? nil : Sidebar();
        border = icon ? nil : Line();
    }
    if (focused) border = (overlay || icon) ? NSColor.controlAccentColor : Accent();
    CGFloat radius = overlay ? 9 : 10;
    NSRect outlineBounds = overlay ? NSInsetRect(self.bounds, 8, 3) : NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:outlineBounds xRadius:radius yRadius:radius];
    if (background) { [background setFill]; [outline fill]; }
    if (border) { [border setStroke]; outline.lineWidth = focused ? 2 : 1; [outline stroke]; }
    if (overlay) return;

    NSDictionary *attributes = @{NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:14],
                                 NSForegroundColorAttributeName:foreground};
    NSSize textSize = [self.title sizeWithAttributes:attributes];
    CGFloat iconSize = self.image ? 16 : 0;
    CGFloat gap = iconSize && textSize.width ? 7 : 0;
    CGFloat x = round(NSMidX(self.bounds) - (textSize.width + iconSize + gap) / 2);
    if (self.image) {
        NSImage *tinted = [self.image imageWithSymbolConfiguration:
            [NSImageSymbolConfiguration configurationWithPaletteColors:@[foreground]]] ?: self.image;
        NSSize natural = tinted.size;
        CGFloat scale = natural.width > 0 && natural.height > 0 ? MIN(iconSize / natural.width, iconSize / natural.height) : 1;
        NSRect box = CenteredRect(NSMakeRect(x, 0, iconSize, NSHeight(self.bounds)),
                                  natural.width * scale, natural.height * scale);
        [tinted drawInRect:box fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    [self.title drawAtPoint:NSMakePoint(x + iconSize + gap, round(NSMidY(self.bounds) - textSize.height / 2))
             withAttributes:attributes];
}
@end

@interface TBLabelCell : NSTextFieldCell
@end
@implementation TBLabelCell
- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    if (self.usesSingleLineMode) {
        CGFloat lineHeight = ceil(self.font.ascender - self.font.descender + self.font.leading) + 3;
        CGFloat height = MIN(cellFrame.size.height, lineHeight);
        cellFrame = CenteredRect(cellFrame, cellFrame.size.width, height);
    }
    [super drawInteriorWithFrame:cellFrame inView:controlView];
}
@end

static TBPanel *Panel(NSView *parent, NSRect frame, NSColor *fill, CGFloat radius) {
    TBPanel *view = [[TBPanel alloc] initWithFrame:frame];
    view.fill = fill;
    view.radius = radius;
    if (parent) [parent addSubview:view];
    return view;
}

static NSTextField *Text(NSView *parent, NSString *title, NSRect frame, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *view = [NSTextField labelWithString:title ?: @""];
    view.cell = [[TBLabelCell alloc] initTextCell:title ?: @""];
    view.editable = NO;
    view.selectable = NO;
    view.drawsBackground = NO;
    view.bordered = NO;
    view.bezeled = NO;
    view.frame = frame;
    view.font = [NSFont systemFontOfSize:size weight:weight];
    view.textColor = color;
    view.usesSingleLineMode = YES;
    view.lineBreakMode = NSLineBreakByTruncatingTail;
    [parent addSubview:view];
    return view;
}

static void Placeholder(NSTextField *field, NSString *title) {
    field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:title
        attributes:@{NSForegroundColorAttributeName:Muted(), NSFontAttributeName:field.font}];
}

static void Wrap(NSView *parent, NSString *title, NSRect frame, CGFloat size, NSColor *color) {
    NSTextField *view = Text(parent, title, frame, size, NSFontWeightRegular, color);
    view.lineBreakMode = NSLineBreakByWordWrapping;
    view.maximumNumberOfLines = 0;
    view.usesSingleLineMode = NO;
}

static void Rule(NSView *parent, CGFloat x, CGFloat y, CGFloat width) {
    Panel(parent, NSMakeRect(x, y, width, 1), Line(), 0);
}

static void BoardRule(NSView *parent, CGFloat x, CGFloat y, CGFloat width) {
    Panel(parent, NSMakeRect(x, y, width, 1), ToneWithOpacity(0x181a21, 0xffffff, 0.10), 0);
}

static NSImage *BoardMaterialMask(void) {
    static NSImage *mask;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGFloat side = BoardCornerRadius * 2 + 1;
        mask = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [NSColor.blackColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:BoardCornerRadius yRadius:BoardCornerRadius] fill];
            return YES;
        }];
        mask.capInsets = NSEdgeInsetsMake(BoardCornerRadius, BoardCornerRadius, BoardCornerRadius, BoardCornerRadius);
        mask.resizingMode = NSImageResizingModeStretch;
    });
    return mask;
}

// Use the public glass view at runtime so builds with older SDKs still work.
@protocol TBGlassEffectView
@property CGFloat cornerRadius;
@property NSView *contentView;
@end

static NSView *BoardSurface(NSView *content) {
    NSView *material;
    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    if (glassClass) {
        NSView<TBGlassEffectView> *glass = [[glassClass alloc] initWithFrame:content.bounds];
        glass.cornerRadius = BoardCornerRadius;
        glass.contentView = content;
        material = glass;
    } else {
        NSVisualEffectView *popover = [[NSVisualEffectView alloc] initWithFrame:content.bounds];
        popover.material = NSVisualEffectMaterialPopover;
        popover.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        popover.state = NSVisualEffectStateActive;
        // AppKit uses the content view's material mask to shape the window shadow.
        popover.maskImage = BoardMaterialMask();
        [popover addSubview:content];
        material = popover;
    }

    // The glass effect can draw a faint shadow outside its rounded surface.
    material.wantsLayer = YES;
    material.layer.cornerRadius = BoardCornerRadius;
    material.layer.masksToBounds = YES;
    if (!glassClass) return material;

    NSSize size = material.bounds.size;
    TBBoardShadowView *surface = [[TBBoardShadowView alloc] initWithFrame:
        NSMakeRect(0, 0, size.width + 2 * BoardShadowPadding, size.height + 2 * BoardShadowPadding)];
    material.frame = surface.glassRect;
    [surface addSubview:material];
    return surface;
}

static NSImage *Symbol(NSString *name, CGFloat size, NSString *alt) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:alt];
    if (!image) image = [NSImage imageWithSystemSymbolName:@"circle" accessibilityDescription:alt];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}

static NSImage *MenuBarImage(void) {
    NSImage *glyph = Symbol(@"gauge.with.needle", 14, @"Token Board");
    // Use a full alignment rectangle so the status button includes the entire dial.
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        [glyph drawInRect:CenteredRect(bounds, glyph.size.width, glyph.size.height)];
        return YES;
    }];
    image.template = YES;
    return image;
}

static void DrawSymbol(NSString *name, NSRect bounds, CGFloat size, NSColor *tint) {
    NSImage *image = [Symbol(name, size, @"") imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[tint]]];
    [image drawInRect:CenteredRect(bounds, image.size.width, image.size.height) fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}

@interface TBPicker : NSPopUpButton
@end
@implementation TBPicker
- (BOOL)isFlipped { return YES; }
- (BOOL)becomeFirstResponder {
    BOOL changed = [super becomeFirstResponder];
    self.needsDisplay = YES;
    return changed;
}
- (BOOL)resignFirstResponder {
    BOOL changed = [super resignFirstResponder];
    self.needsDisplay = YES;
    return changed;
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                        xRadius:9 yRadius:9];
    [(self.enabled ? Surface() : Sidebar()) setFill];
    [path fill];
    BOOL focused = self.window.isKeyWindow && self.window.firstResponder == self;
    [(focused ? Accent() : Line()) setStroke];
    path.lineWidth = focused ? 1.5 : 1;
    [path stroke];
    NSDictionary *style = @{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                             NSForegroundColorAttributeName:self.enabled ? Primary() : Muted()};
    NSString *title = self.selectedItem.title ?: @"";
    NSSize label = [title sizeWithAttributes:style];
    [title drawAtPoint:NSMakePoint(12, round(NSMidY(self.bounds) - label.height / 2)) withAttributes:style];
    if (self.enabled) DrawSymbol(@"chevron.down", NSMakeRect(NSWidth(self.bounds) - 27, 0, 23, NSHeight(self.bounds)), 10, Muted());
}
@end

@interface TBCheckbox : NSButton
@end
@implementation TBCheckbox
- (BOOL)isFlipped { return YES; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    NSRect box = CenteredRect(NSMakeRect(0, 0, 22, NSHeight(self.bounds)), 17, 17);
    BOOL checked = self.state == NSControlStateValueOn;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(box, 0.5, 0.5) xRadius:5 yRadius:5];
    [(checked ? Accent() : Surface()) setFill];
    [path fill];
    if (checked) DrawSymbol(@"checkmark", box, 10, Tone(0xffffff, 0x191922));
    else { [Line() setStroke]; [path stroke]; }
    NSDictionary *style = @{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                             NSForegroundColorAttributeName:self.enabled ? Primary() : Muted()};
    NSSize label = [self.title sizeWithAttributes:style];
    [self.title drawAtPoint:NSMakePoint(29, round(NSMidY(self.bounds) - label.height / 2)) withAttributes:style];
}
@end

static void Icon(NSView *parent, NSString *name, NSRect frame, CGFloat size, NSColor *tint) {
    NSImageView *view = [NSImageView imageViewWithImage:Symbol(name, size, @"")];
    view.frame = frame;
    view.contentTintColor = tint;
    [parent addSubview:view];
}

static TBButton *Button(NSView *parent, NSString *title, id owner, SEL action, NSRect frame, BOOL prominent) {
    TBButton *button = [[TBButton alloc] initWithFrame:frame];
    button.title = title;
    button.target = owner;
    button.action = action;
    button.bordered = NO;
    button.focusRingType = NSFocusRingTypeNone;
    button.visualStyle = prominent ? TBButtonPrimary : TBButtonSecondary;
    button.font = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    if (title.length) [button setAccessibilityLabel:title];
    [parent addSubview:button];
    return button;
}

static TBButton *IconButton(NSView *parent, NSString *symbol, NSString *title, id owner, SEL action, NSRect frame) {
    TBButton *button = Button(parent, @"", owner, action, frame, NO);
    button.image = Symbol(symbol, 16, title);
    button.imagePosition = NSImageOnly;
    button.visualStyle = TBButtonIcon;
    button.toolTip = title;
    [button setAccessibilityLabel:title];
    button.bordered = NO;
    return button;
}

static void OverviewHitRegion(NSView *row, NSString *title, NSString *accountID, id owner, SEL action,
                              NSMutableArray<TBHighlightChange> *highlightChanges) {
    for (NSView *view in row.subviews) {
        if ([view isKindOfClass:NSTextField.class]) {
            NSTextField *label = (NSTextField *)view;
            NSColor *normal = label.textColor;
            [highlightChanges addObject:^(BOOL highlighted) {
                label.textColor = highlighted ? NSColor.alternateSelectedControlTextColor : normal;
            }];
        } else if ([view isKindOfClass:NSImageView.class]) {
            NSImageView *symbol = (NSImageView *)view;
            NSColor *normal = symbol.contentTintColor;
            if (!normal || !symbol.image.isTemplate) continue;
            [highlightChanges addObject:^(BOOL highlighted) {
                symbol.contentTintColor = highlighted ? NSColor.alternateSelectedControlTextColor : normal;
            }];
        }
    }

    TBPanel *background = Panel(nil, NSInsetRect(row.bounds, 8, 3), NSColor.selectedContentBackgroundColor, 9);
    background.hidden = YES;
    [row addSubview:background positioned:NSWindowBelow relativeTo:nil];
    TBButton *button = Button(row, @"", owner, action, row.bounds, NO);
    button.payload = accountID;
    button.visualStyle = TBButtonOverlay;
    button.bordered = NO;
    [button setAccessibilityLabel:title];
    button.highlightChanged = ^(BOOL highlighted) {
        background.hidden = !highlighted;
        for (TBHighlightChange change in highlightChanges) change(highlighted);
    };
}

static void ProviderBadge(NSView *parent, NSDictionary *provider, CGFloat x, CGFloat y, CGFloat size) {
    NSString *providerID = TBText(provider[@"id"]);
    NSURL *asset = [NSBundle.mainBundle URLForResource:providerID withExtension:@"png" subdirectory:@"Provider Icons"];
    NSImage *logo = asset ? [[NSImage alloc] initWithContentsOfURL:asset] : nil;
    if (logo) {
        NSImageView *view = [NSImageView imageViewWithImage:logo];
        view.frame = NSMakeRect(x, y, size, size);
        view.imageScaling = NSImageScaleProportionallyUpOrDown;
        [view setAccessibilityLabel:TBText(provider[@"name"])];
        [parent addSubview:view];
        return;
    }
    TBPanel *box = Panel(parent, NSMakeRect(x, y, size, size), Tone(0xf1f2f5, 0x24252e), size * 0.28);
    NSColor *tint = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSColor *base = HexColor([provider[@"color"] unsignedIntegerValue]);
        return [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                isEqual:NSAppearanceNameDarkAqua] ? [base blendedColorWithFraction:0.37 ofColor:NSColor.whiteColor] : base;
    }];
    Icon(box, TBText(provider[@"symbol"]), NSInsetRect(box.bounds, 5, 5), size * 0.46, tint);
}

static void Meter(NSView *parent, NSRect frame, double remaining, BOOL low,
                  NSMutableArray<TBHighlightChange> *highlightChanges) {
    NSColor *trackColor = ToneWithOpacity(0x181a21, 0xffffff, 0.14);
    NSColor *fillColor = low ? Warning() : Accent();
    TBPanel *track = Panel(parent, frame, trackColor, frame.size.height / 2);
    NSRect filled = frame;
    filled.size.width = fmin(100, fmax(0, remaining)) / 100.0 * frame.size.width;
    TBPanel *fill = filled.size.width > 0 ? Panel(parent, filled, fillColor, frame.size.height / 2) : nil;
    if (highlightChanges) [highlightChanges addObject:^(BOOL highlighted) {
        NSColor *selected = NSColor.alternateSelectedControlTextColor;
        track.fill = highlighted ? [selected colorWithAlphaComponent:0.30] : trackColor;
        fill.fill = highlighted ? selected : fillColor;
    }];
}

static NSString *Percent(id value) {
    return [NSString stringWithFormat:@"%.0f%%", [TBNumber(value) doubleValue]];
}

static NSScrollView *Scroll(NSView *parent, NSRect frame, NSView *contents) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.autohidesScrollers = YES;
    scroll.documentView = contents;
    [parent addSubview:scroll];
    return scroll;
}

static NSDateFormatter *DayFormat(void) {
    NSDateFormatter *format = [NSDateFormatter new];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.dateFormat = @"yyyy-MM-dd";
    format.lenient = NO;
    return format;
}

@interface TBApp ()
@property TBStore *store;
@property NSStatusItem *statusItem;
@property NSPanel *boardPanel;
@property id boardLocalEvents;
@property id boardGlobalEvents;
@property NSWindow *settingsWindow;
@property NSWindow *editorWindow;
@property NSString *focusAccountID;
@property NSString *overviewAccountID;
@property BOOL showPreferences;
@property NSMutableSet<NSString *> *pending;
@property NSMutableSet<NSString *> *loginPending;
@property NSTimer *timer;
@property NSTimer *importTimer;
@property NSTimer *boardCountdownTimer;
@property NSScrollView *boardScroll;
@property (weak) NSScrollView *settingsScroll;
@property NSPopUpButton *providerField;
@property NSPopUpButton *cursorDashboardField;
@property NSPopUpButton *googleUsageField;
@property NSTextField *googleUsageHint;
@property TBPanel *googleUsagePanel;
@property TBButton *googleUsageAccess;
@property NSTextField *planField;
@property NSTextField *secretField;
@property NSTextField *thresholdField;
@property NSPopUpButton *currencyField;
@property NSButton *hasDateField;
@property NSDatePicker *dateField;
@property NSButton *renewField;
@property NSButton *visibleField;
@property NSButton *pinField;
@property NSString *editingID;
@property NSString *editingProvider;
@property NSTextField *formErrorLabel;
@property TBButton *providerConnectButton;
@property NSTextField *providerConnectionMessage;
@property NSString *pendingCodexAccountID;
@property NSTask *pendingCodexTask;
@property NSString *reconnectingID;
@property NSString *reconnectingProvider;
@property NSString *pendingClaudeID;
@property NSTask *pendingClaudeTask;
@property NSString *pendingDeepSeekID;
@property NSString *pendingBrowserID;
@property NSString *pendingBrowserCode;
@property NSString *pendingBrowserFlow;
@property NSDate *pendingBrowserExpiry;
@property TBPanel *editorContent;
@property TBPanel *editorOptions;
@property NSMutableSet<NSString *> *notificationsThisSession;
@end

@implementation TBApp

- (instancetype)initWithDemo:(BOOL)demo {
    if (!(self = [super init])) return nil;
    _store = [[TBStore alloc] initWithDemo:demo];
    _pending = [NSMutableSet new];
    _loginPending = [NSMutableSet new];
    _notificationsThisSession = [NSMutableSet new];
    return self;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.image = MenuBarImage();
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(toggleBoard:);
    self.statusItem.button.toolTip = @"Token Board";
    [self.statusItem.button setAccessibilityLabel:@"Token Board"];
    [self installAppMenu];
    [self setRefreshTimer];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(woke:)
                                                           name:NSWorkspaceDidWakeNotification object:nil];
    self.importTimer = [NSTimer scheduledTimerWithTimeInterval:8 target:self selector:@selector(checkImports:) userInfo:nil repeats:YES];
    [self refreshAll:nil];
    if (self.opensSettingsOnLaunch || self.store.demo || !self.store.accounts.count) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.opensSettingsOnLaunch) [self showSettings:nil];
            else if (!self.boardPanel.isVisible) [self toggleBoard:nil];
        });
    }
}

- (void)installAppMenu {
    NSMenu *root = [NSMenu new];
    NSMenuItem *appItem = [NSMenuItem new];
    [root addItem:appItem];
    NSMenu *appMenu = [NSMenu new];
    appItem.submenu = appMenu;
    NSMenuItem *openSettings = [[NSMenuItem alloc] initWithTitle:@"账号设置…" action:@selector(showSettings:) keyEquivalent:@","];
    openSettings.target = self;
    [appMenu addItem:openSettings];
    [appMenu addItemWithTitle:@"退出 Token Board" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *editItem = [NSMenuItem new];
    [root addItem:editItem];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"编辑"];
    editItem.submenu = edit;
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"复制" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = root;
}

- (void)setRefreshTimer {
    [self.timer invalidate];
    CGFloat cadence = MAX(5., MIN(120., [self.store.preferences[@"refreshMinutes"] doubleValue]));
    self.timer = [NSTimer scheduledTimerWithTimeInterval:cadence * 60 target:self selector:@selector(refreshAll:)
                                                userInfo:nil repeats:YES];
    self.timer.tolerance = 20;
}

- (void)woke:(NSNotification *)notification {
    if ([self.store.preferences[@"refreshOnWake"] boolValue]) [self refreshAll:nil];
}

- (void)toggleBoard:(id)sender {
    if (self.boardPanel.isVisible) {
        [self closeBoard];
        return;
    }
    if (!self.boardPanel) {
        self.boardPanel = [[TBBoardPanel alloc] initWithContentRect:NSMakeRect(0, 0, OverviewWidth, 200)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        self.boardPanel.title = @"Token Board";
        self.boardPanel.level = NSStatusWindowLevel;
        self.boardPanel.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.boardPanel.backgroundColor = NSColor.clearColor;
        self.boardPanel.opaque = NO;
        self.boardPanel.hidesOnDeactivate = NO;
    }
    self.overviewAccountID = nil;
    [self updatePopover];
    [self.boardPanel makeKeyAndOrderFront:nil];

    __weak TBApp *owner = self;
    self.boardCountdownTimer = [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *timer) {
        TBApp *app = owner;
        if (app.boardPanel.isVisible && !app.overviewAccountID) [app updatePopover];
    }];
    self.boardCountdownTimer.tolerance = 2;
    NSEventMask clicks = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    self.boardGlobalEvents = [NSEvent addGlobalMonitorForEventsMatchingMask:clicks handler:^(NSEvent *event) {
        [owner closeBoard];
    }];
    self.boardLocalEvents = [NSEvent addLocalMonitorForEventsMatchingMask:clicks | NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        if (event.type == NSEventTypeKeyDown) {
            if (event.keyCode == 53) { [owner closeBoard]; return nil; }
        } else if (event.window != owner.statusItem.button.window) {
            BOOL inside = event.window == owner.boardPanel;
            NSView *surface = owner.boardPanel.contentView;
            if (inside && [surface isKindOfClass:TBBoardShadowView.class]) {
                NSPoint location = [surface convertPoint:event.locationInWindow fromView:nil];
                inside = NSPointInRect(location, [(TBBoardShadowView *)surface glassRect]);
            }
            if (!inside) [owner closeBoard];
        }
        return event;
    }];
}

- (void)updatePopover {
    if (!self.boardPanel) return;
    NSPoint savedScroll = self.boardScroll ? self.boardScroll.contentView.bounds.origin : NSZeroPoint;
    NSView *content = self.overviewAccountID ? [self detailView] : [self boardView];
    NSView *surface = BoardSurface(content);

    NSWindow *menuWindow = self.statusItem.button.window;
    NSRect anchor = [menuWindow convertRectToScreen:[self.statusItem.button convertRect:self.statusItem.button.bounds toView:nil]];
    NSRect usable = (menuWindow.screen ?: NSScreen.mainScreen).visibleFrame;
    NSSize size = content.bounds.size;
    NSSize surfaceSize = surface.frame.size;
    BOOL usesWindowShadow = [surface isKindOfClass:NSVisualEffectView.class];
    CGFloat padding = usesWindowShadow ? 0 : BoardShadowPadding;
    CGFloat screenInset = MAX(8, padding);
    CGFloat x = MAX(NSMinX(usable) + screenInset,
                    MIN(NSMidX(anchor) - size.width / 2, NSMaxX(usable) - size.width - screenInset));
    CGFloat top = MIN(NSMinY(anchor), NSMaxY(usable)) - (usesWindowShadow ? 5 : 8);
    CGFloat y = MAX(NSMinY(usable) + screenInset, top - size.height);
    self.boardPanel.hasShadow = usesWindowShadow;
    self.boardPanel.contentView = surface;
    [self.boardPanel setFrame:NSMakeRect(round(x) - padding, round(y) - padding,
                                        surfaceSize.width, surfaceSize.height) display:YES];
    if (self.boardPanel.hasShadow) [self.boardPanel invalidateShadow];
    if (self.boardScroll && savedScroll.y > 0) {
        [self.boardScroll.contentView scrollToPoint:savedScroll];
        [self.boardScroll reflectScrolledClipView:self.boardScroll.contentView];
    }
}

- (void)closeBoard {
    [self.boardCountdownTimer invalidate];
    self.boardCountdownTimer = nil;
    if (self.boardGlobalEvents) [NSEvent removeMonitor:self.boardGlobalEvents];
    if (self.boardLocalEvents) [NSEvent removeMonitor:self.boardLocalEvents];
    self.boardGlobalEvents = nil;
    self.boardLocalEvents = nil;
    [self.boardPanel orderOut:nil];
    self.boardScroll = nil;
    self.overviewAccountID = nil;
}

- (NSString *)statusText:(NSDictionary *)account {
    NSString *accountID = TBText(account[@"id"]);
    if (self.store.demo && [TBText(account[@"name"]) hasPrefix:@"备用"]) return @"需要重新连接";
    if ([self.loginPending containsObject:accountID]) return @"等待登录";
    if ([self.pending containsObject:accountID] && ![self.store snapshot:accountID].count) return @"读取中";
    NSDictionary *snapshot = [self.store snapshot:accountID];
    if (self.store.errors[accountID]) {
        if (snapshot.count) return @"已显示上次读数";
        return [account[@"authenticated"] boolValue] ? @"用量待更新" : @"待连接";
    }
    if (!snapshot.count) return [account[@"authenticated"] boolValue] ? @"已登录" : @"待连接";
    double age = NSDate.date.timeIntervalSince1970 - [snapshot[@"time"] doubleValue];
    BOOL external = [@[@"claude", @"gemini", @"workbuddy", @"cursor"] containsObject:account[@"provider"]];
    double limit = MAX(30., 2 * [self.store.preferences[@"refreshMinutes"] doubleValue]) * 60;
    if (!self.store.demo && external && age > limit) return @"已显示上次读数";
    return @"已连接";
}

- (BOOL)statusNeedsAttention:(NSDictionary *)account {
    return ![[self statusText:account] isEqual:@"已连接"];
}

- (TBPanel *)boardView {
    NSArray *accounts = [self.store visibleAccounts];
    CGFloat headerHeight = 44;
    CGFloat contentWidth = OverviewWidth - 2 * OverviewInset;
    TBPanel *root = Panel(nil, NSMakeRect(0, 0, OverviewWidth, headerHeight + 66), nil, 0);
    NSString *title = [NSString stringWithFormat:@"Token Board (%lu)", (unsigned long)accounts.count];
    if (self.store.demo) title = [title stringByAppendingString:@" · 演示模式"];
    Text(root, title, NSMakeRect(OverviewInset, 0, 310, headerHeight), 14, NSFontWeightRegular, Primary());
    if (accounts.count) {
        IconButton(root, @"arrow.clockwise", @"刷新", self, @selector(refreshAll:), NSMakeRect(OverviewWidth - 92, 5, 34, 34));
    }
    IconButton(root, @"gearshape", @"账号设置", self, @selector(showSettings:), NSMakeRect(OverviewWidth - 52, 5, 34, 34));
    BoardRule(root, OverviewInset, headerHeight - 1, contentWidth);

    if (!accounts.count) {
        NSString *empty = self.store.accounts.count ? @"账号已隐藏" : @"还没有账号";
        Text(root, empty, NSMakeRect(OverviewInset, headerHeight + 11, contentWidth, 19), 13, NSFontWeightRegular, Primary());
        Text(root, @"可在账号设置中管理要显示的账号。", NSMakeRect(OverviewInset, headerHeight + 32, contentWidth, 17),
             11, NSFontWeightRegular, BoardMuted());
        self.boardScroll = nil;
        return root;
    }

    TBPanel *list = Panel(nil, NSMakeRect(0, 0, OverviewWidth, 0), nil, 0);
    CGFloat listHeight = 0;
    for (NSUInteger index = 0; index < accounts.count; index++) {
        TBPanel *row = Panel(list, NSMakeRect(0, listHeight, OverviewWidth, OverviewRowHeight), nil, 0);
        [self addOverviewRow:accounts[index] to:row];
        CGFloat rowHeight = NSHeight(row.bounds);
        if (index + 1 < accounts.count) BoardRule(row, OverviewInset, rowHeight - 1, contentWidth);
        listHeight += rowHeight;
    }
    [list setFrameSize:NSMakeSize(OverviewWidth, listHeight)];
    CGFloat viewportHeight = MIN(6 * OverviewRowHeight, listHeight);
    [root setFrameSize:NSMakeSize(OverviewWidth, headerHeight + viewportHeight + 8)];
    self.boardScroll = Scroll(root, NSMakeRect(0, headerHeight, OverviewWidth, viewportHeight), list);
    return root;
}

- (void)addOverviewRow:(NSDictionary *)account to:(TBPanel *)row {
    NSString *accountID = TBText(account[@"id"]);
    NSDictionary *snapshot = [self.store snapshot:accountID];
    CGFloat quotaRight = OverviewWidth - 43;
    NSArray *windows = TBArray(snapshot[@"windows"]);
    NSArray *amounts = TBArray(snapshot[@"amounts"]);
    NSUInteger shown = MIN(3, windows.count);
    CGFloat quotaColumnWidth = 69;
    CGFloat meterInset = 7;
    CGFloat quotaLeft = quotaRight - shown * quotaColumnWidth;
    CGFloat badgeSize = 28;
    CGFloat nameX = OverviewInset + badgeSize + 10;
    CGFloat nameWidth = (shown ? quotaLeft + meterInset : 231) - nameX - 10;
    BOOL showSource = [account[@"provider"] isEqual:@"gemini"] && !TBUsesAntigravityCLI(account);
    NSString *name = TBDisplayName(account);
    CGFloat titleHeight = 19;
    CGFloat planHeight = 16;
    CGFloat sourceHeight = 13;
    NSTextField *title = Text(row, name, NSMakeRect(nameX, 0, nameWidth, titleHeight), 13, NSFontWeightRegular, Primary());
    if (title.cell.cellSize.width > nameWidth) {
        title.usesSingleLineMode = NO;
        title.maximumNumberOfLines = 0;
        title.lineBreakMode = NSLineBreakByCharWrapping;
        titleHeight = MAX(titleHeight, ceil([title.cell cellSizeForBounds:NSMakeRect(0, 0, nameWidth, CGFLOAT_MAX)].height) + 4);
    }
    CGFloat nameHeight = titleHeight + planHeight + (showSource ? sourceHeight : 0);
    CGFloat rowHeight = MAX(OverviewRowHeight, nameHeight + 6);
    [row setFrameSize:NSMakeSize(OverviewWidth, rowHeight)];
    CGFloat centerY = NSMidY(row.bounds);
    CGFloat nameY = round(centerY - nameHeight / 2);
    title.frame = NSMakeRect(nameX, nameY, nameWidth, titleHeight);
    ProviderBadge(row, TBProvider(account[@"provider"]), OverviewInset, round(centerY - badgeSize / 2), badgeSize);
    NSString *plan = TBPlanName(account, snapshot);
    CGFloat planY = nameY + titleHeight;
    if (showSource) {
        NSString *source = TBUsesAntigravity(account) ? @"Antigravity" : @"Gemini 网页";
        Text(row, source, NSMakeRect(nameX, planY + planHeight, nameWidth, sourceHeight), 10, NSFontWeightRegular, BoardMuted());
    }
    BOOL pinned = [account[@"pinned"] boolValue];
    NSString *weeklyReset = TBWeeklyResetText(snapshot, NSDate.date.timeIntervalSince1970);
    CGFloat planWidth = nameWidth - (pinned ? 19 : 0);
    NSTextField *resetLabel = nil;
    CGFloat resetWidth = 0;
    if (weeklyReset.length) {
        resetLabel = Text(row, [@"· " stringByAppendingString:weeklyReset],
                          NSMakeRect(nameX, planY, planWidth, planHeight), 10, NSFontWeightRegular, BoardMuted());
        resetWidth = ceil(resetLabel.cell.cellSize.width);
        planWidth -= resetWidth + 4;
    }
    NSTextField *planLabel = Text(row, plan, NSMakeRect(nameX, planY, planWidth, planHeight),
                                  11, NSFontWeightRegular, BoardMuted());
    CGFloat planTextWidth = MIN(planWidth, ceil(planLabel.cell.cellSize.width));
    [planLabel setFrameSize:NSMakeSize(planTextWidth, planHeight)];
    CGFloat planEnd = nameX + planTextWidth;
    if (pinned) {
        Icon(row, @"pin.fill", NSMakeRect(planEnd + 3, planY + 1, 13, 13), 8, BoardMuted());
        planEnd += 19;
    }
    if (resetLabel) resetLabel.frame = NSMakeRect(planEnd + 4, planY, resetWidth, planHeight);
    BOOL stale = [self statusNeedsAttention:account];
    NSMutableArray<TBHighlightChange> *highlightChanges = [NSMutableArray array];

    if (shown) {
        for (NSUInteger index = 0; index < shown; index++) {
            NSDictionary *window = windows[index];
            double remaining = [TBNumber(window[@"remaining"]) doubleValue];
            BOOL low = remaining < [self.store.preferences[@"lowPercent"] doubleValue];
            CGFloat x = quotaLeft + index * quotaColumnWidth;
            NSTextField *value = Text(row, Percent(window[@"remaining"]), NSMakeRect(x, centerY - 20, quotaColumnWidth, 19), 14,
                                      NSFontWeightRegular, low ? Warning() : Primary());
            value.font = [NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightRegular];
            value.alignment = NSTextAlignmentRight;
            Text(row, TBText(window[@"label"]), NSMakeRect(x, centerY - 1, quotaColumnWidth, 15), 10,
                 NSFontWeightRegular, BoardMuted()).alignment = NSTextAlignmentRight;
            Meter(row, NSMakeRect(x + meterInset, centerY + 15, quotaColumnWidth - meterInset, 3), remaining, low, highlightChanges);
        }
    } else if (amounts.count) {
        NSDictionary *amount = amounts.firstObject;
        NSTextField *value = Text(row, TBFormatAmount(amount), NSMakeRect(231, centerY - 19, quotaRight - 231, 22), 17,
                                  NSFontWeightRegular, Primary());
        value.font = [NSFont monospacedDigitSystemFontOfSize:17 weight:NSFontWeightRegular];
        value.alignment = NSTextAlignmentRight;
        NSString *unit = TBText(amount[@"unit"]);
        NSString *label = TBText(amount[@"label"]);
        NSString *caption = [@[@"CNY", @"USD"] containsObject:unit] ?
            [NSString stringWithFormat:@"%@ · %@", [label isEqual:@"按量消费"] ? label : @"余额", unit] : label;
        Text(row, caption, NSMakeRect(231, centerY + 4, quotaRight - 231, 16), 10, NSFontWeightRegular, BoardMuted()).alignment = NSTextAlignmentRight;
    } else {
        Text(row, [self statusText:account], NSMakeRect(231, round(centerY - 10), quotaRight - 231, 20), 11,
             NSFontWeightRegular, Warning()).alignment = NSTextAlignmentRight;
    }
    Icon(row, stale && snapshot.count ? @"clock.arrow.circlepath" : @"chevron.right",
         NSMakeRect(OverviewWidth - 33, round(centerY - 8), 16, 16), 11, stale && snapshot.count ? Warning() : BoardMuted());
    NSString *accessibility = [NSString stringWithFormat:@"%@，%@，%@", name, plan, [self statusText:account]];
    if (weeklyReset.length) accessibility = [accessibility stringByAppendingFormat:@"，%@", weeklyReset];
    OverviewHitRegion(row, accessibility, accountID, self, @selector(openDetail:), highlightChanges);
}

- (void)openDetail:(TBButton *)sender {
    self.overviewAccountID = sender.payload;
    [self updatePopover];
}

- (void)backToBoard:(id)sender {
    self.overviewAccountID = nil;
    [self updatePopover];
}

- (TBPanel *)detailView {
    self.boardScroll = nil;
    NSDictionary *account = [self.store account:self.overviewAccountID];
    if (!account) { self.overviewAccountID = nil; return [self boardView]; }
    NSDictionary *snapshot = [self.store snapshot:account[@"id"]];
    NSArray *windows = TBArray(snapshot[@"windows"]);
    NSArray *amounts = TBArray(snapshot[@"amounts"]);
    NSString *renewal = TBRenewalText(account, snapshot, YES);
    NSString *problem = self.store.errors[account[@"id"]];
    NSString *status = [self statusText:account];
    NSString *stamp = TBClockText(snapshot[@"time"], @"M 月 d 日 HH:mm");
    BOOL refreshing = [self.pending containsObject:account[@"id"]];
    BOOL cachedAntigravity = TBUsesAntigravity(account) && stamp.length && [status isEqual:@"已显示上次读数"];
    BOOL cachedCursor = [account[@"provider"] isEqual:@"cursor"] && stamp.length && [status isEqual:@"已显示上次读数"];
    BOOL showProblem = problem.length && !cachedAntigravity && !refreshing;
    CGFloat quotaHeight = 48;
    CGFloat lineHeight = 28;
    CGFloat detailsHeight = windows.count * quotaHeight + amounts.count * lineHeight +
        (renewal.length ? lineHeight : 0) + (showProblem ? 46 : 0);
    CGFloat headerHeight = 88;
    CGFloat footerHeight = 44;
    CGFloat bodyHeight = MAX(40, detailsHeight);
    CGFloat height = MIN(520, headerHeight + bodyHeight + footerHeight);
    CGFloat w = OverviewWidth - 2 * OverviewInset;
    TBPanel *root = Panel(nil, NSMakeRect(0, 0, OverviewWidth, height), nil, 0);
    TBButton *back = Button(root, @"总览", self, @selector(backToBoard:), NSMakeRect(OverviewInset, 8, 62, 28), NO);
    back.font = [NSFont systemFontOfSize:12];
    back.visualStyle = TBButtonIcon;
    back.image = Symbol(@"chevron.left", 14, @"");
    back.keyEquivalent = @"\033";
    TBButton *refresh = IconButton(root, @"arrow.clockwise", @"刷新这个账号", self, @selector(refreshOne:),
                                   NSMakeRect(OverviewWidth - OverviewInset - 34, 5, 34, 34));
    refresh.payload = account[@"id"];
    refresh.enabled = !refreshing;

    CGFloat badgeSize = 30;
    CGFloat nameX = OverviewInset + badgeSize + 10;
    CGFloat nameWidth = OverviewWidth - OverviewInset - nameX;
    ProviderBadge(root, TBProvider(account[@"provider"]), OverviewInset, 44, badgeSize);
    Text(root, TBDisplayName(account), NSMakeRect(nameX, 41, nameWidth, 20), 14, NSFontWeightRegular, Primary());
    NSString *state = stamp.length ? [(cachedAntigravity || cachedCursor ? @"上次读数 " : @"更新于 ") stringByAppendingString:stamp] : status;
    if (refreshing) state = @"正在刷新…";
    NSTextField *stateLabel = Text(root, [NSString stringWithFormat:@"%@ · %@", TBPlanName(account, snapshot), state],
                                    NSMakeRect(nameX, 61, nameWidth, 17), 11, NSFontWeightRegular, BoardMuted());
    if (cachedAntigravity) stateLabel.toolTip = problem;
    BoardRule(root, OverviewInset, headerHeight - 4, w);

    TBPanel *rows = Panel(nil, NSMakeRect(0, 0, OverviewWidth, bodyHeight), nil, 0);
    CGFloat y = 0;
    for (NSDictionary *window in windows) {
        double count = [TBNumber(window[@"remaining"]) doubleValue];
        BOOL low = count < [self.store.preferences[@"lowPercent"] doubleValue];
        Text(rows, [TBText(window[@"label"]) stringByAppendingString:@"剩余"],
             NSMakeRect(OverviewInset, y, 173, 21), 12, NSFontWeightRegular, BoardMuted());
        NSTextField *value = Text(rows, Percent(window[@"remaining"]), NSMakeRect(214, y, OverviewWidth - OverviewInset - 214, 21), 15,
                                  NSFontWeightRegular, low ? Warning() : Primary());
        value.font = [NSFont monospacedDigitSystemFontOfSize:15 weight:NSFontWeightRegular];
        value.alignment = NSTextAlignmentRight;
        Meter(rows, NSMakeRect(OverviewInset, y + 23, w, 3), count, low, nil);
        NSString *reset = TBClockText(window[@"resetsAt"], @"M 月 d 日 HH:mm");
        if (!reset.length) reset = TBText(window[@"resetDate"]);
        if (reset.length) Text(rows, [reset stringByAppendingString:@" 重置"], NSMakeRect(OverviewInset, y + 29, w, 16), 10,
                               NSFontWeightRegular, BoardMuted());
        y += quotaHeight;
    }
    for (NSDictionary *amount in amounts) {
        Text(rows, TBText(amount[@"label"]), NSMakeRect(OverviewInset, y, 190, lineHeight), 12, NSFontWeightRegular, BoardMuted());
        NSString *value = [NSString stringWithFormat:@"%@ %@", TBFormatAmount(amount), TBText(amount[@"unit"])];
        Text(rows, value, NSMakeRect(219, y, OverviewWidth - OverviewInset - 219, lineHeight), 13,
             NSFontWeightRegular, Primary()).alignment = NSTextAlignmentRight;
        y += lineHeight;
    }
    if (renewal.length) {
        Text(rows, renewal, NSMakeRect(OverviewInset, y, w, lineHeight), 12, NSFontWeightRegular, BoardMuted());
        y += lineHeight;
    }
    if (showProblem) Wrap(rows, problem, NSMakeRect(OverviewInset, y, w, 41), 11, Warning());
    else if (!snapshot.count) Wrap(rows, @"连接账号后，这里会显示额度或余额。", NSMakeRect(OverviewInset, y + 4, w, 34), 12, BoardMuted());

    Scroll(root, NSMakeRect(0, headerHeight, OverviewWidth, height - headerHeight - footerHeight), rows);
    BoardRule(root, OverviewInset, height - footerHeight, w);
    NSString *source = TBText(TBProvider(account[@"provider"])[@"source"]);
    if (TBUsesAntigravityCLI(account)) source = @"Antigravity CLI · Gemini 模型";
    else if (TBUsesAntigravity(account)) source = @"Antigravity · Gemini 模型";
    Text(root, source, NSMakeRect(OverviewInset, height - footerHeight, 235, footerHeight), 11, NSFontWeightRegular, BoardMuted());
    TBButton *edit = Button(root, @"编辑账号", self, @selector(editAccount:),
                            NSMakeRect(OverviewWidth - OverviewInset - 80, height - 36, 80, 28), NO);
    edit.font = [NSFont systemFontOfSize:12];
    edit.visualStyle = TBButtonIcon;
    edit.payload = account[@"id"];
    return root;
}

- (void)showSettings:(id)sender {
    if (self.boardPanel.isVisible) [self closeBoard];
    if (!self.settingsWindow) {
        self.settingsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, SettingsWidth, SettingsHeight)
                                                         styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                           backing:NSBackingStoreBuffered defer:NO];
        self.settingsWindow.title = @"Token Board 设置";
        self.settingsWindow.titleVisibility = NSWindowTitleHidden;
        self.settingsWindow.titlebarAppearsTransparent = YES;
        self.settingsWindow.backgroundColor = Surface();
        self.settingsWindow.releasedWhenClosed = NO;
        self.settingsWindow.tabbingMode = NSWindowTabbingModeDisallowed;
        [self.settingsWindow center];
    }
    [self rebuildSettings];
    [self.settingsWindow makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)rebuildSettings {
    if (!self.settingsWindow) return;
    CGFloat scrollY = NSMinY(self.settingsScroll.contentView.bounds);
    self.settingsWindow.contentView = [self settingsView];
    NSClipView *clip = self.settingsScroll.contentView;
    if (clip && scrollY > 0) {
        CGFloat limit = NSHeight(self.settingsScroll.documentView.bounds) - NSHeight(clip.bounds);
        [clip scrollToPoint:NSMakePoint(0, MIN(scrollY, MAX(0, limit)))];
        [self.settingsScroll reflectScrolledClipView:clip];
    }
}

- (TBPanel *)settingsView {
    self.settingsScroll = nil;
    TBPanel *root = Panel(nil, NSMakeRect(0, 0, SettingsWidth, SettingsHeight), Surface(), 0);
    if (self.showPreferences) {
        [self addPreferencesTo:root];
        return root;
    }

    CGFloat x = SettingsInset;
    CGFloat width = SettingsWidth - 2 * SettingsInset;
    TBButton *quit = Button(root, @"退出 Token Board", NSApp, @selector(terminate:),
                            NSMakeRect(x + width - 148, SettingsHeight - 57, 148, 36), NO);
    quit.image = Symbol(@"power", 14, @"");
    Button(root, self.store.demo ? @"退出演示" : @"查看演示", self, self.store.demo ? @selector(exitDemo:) : @selector(enterDemo:),
           NSMakeRect(x, SettingsHeight - 57, 96, 36), NO);
    Rule(root, x, SettingsHeight - 71, width);
    Text(root, @"账号管理", NSMakeRect(x, 34, width - 310, 35), 26, NSFontWeightSemibold, Primary());

    BOOL hasAccounts = self.store.accounts.count > 0;
    TBButton *preferences = Button(root, @"刷新与提醒", self, @selector(openPreferences:),
                                   NSMakeRect(x + width - (hasAccounts ? 264 : 132), 31, 132, 42), NO);
    preferences.image = Symbol(@"bell", 15, @"");
    if (hasAccounts) {
        TBButton *add = Button(root, @"添加账号", self, @selector(addAccount:),
                              NSMakeRect(x + width - 122, 31, 122, 42), YES);
        add.image = Symbol(@"plus", 15, @"");
    }
    Rule(root, x, SettingsHeaderHeight, width);

    if (!hasAccounts) {
        NSRect workspace = NSMakeRect(x, SettingsHeaderHeight + 1, width, SettingsHeight - SettingsHeaderHeight - 1);
        NSRect body = CenteredRect(workspace, width, 178);
        CGFloat y = NSMinY(body);
        TBPanel *art = Panel(root, CenteredRect(NSMakeRect(x, y, width, 54), 54, 54), Selection(), 15);
        Icon(art, @"tray", CenteredRect(art.bounds, 29, 29), 24, Accent());
        Text(root, @"添加你的第一个账号", NSMakeRect(x, y + 68, width, 28), 19,
             NSFontWeightSemibold, Primary()).alignment = NSTextAlignmentCenter;
        Text(root, @"连接后可以在菜单栏查看额度、积分和余额。", NSMakeRect(x, y + 100, width, 22), 13,
             NSFontWeightRegular, Muted()).alignment = NSTextAlignmentCenter;
        CGFloat buttonWidth = 142;
        TBButton *add = Button(root, @"添加账号", self, @selector(addAccount:),
                              NSMakeRect(round(NSMidX(body) - buttonWidth / 2), y + 134, buttonWidth, 44), YES);
        add.image = Symbol(@"plus", 16, @"");
        return root;
    }

    NSMutableDictionary<NSString *, NSMutableArray *> *groups = [NSMutableDictionary new];
    for (NSDictionary *account in self.store.accounts) {
        NSString *provider = account[@"provider"];
        if (!groups[provider]) groups[provider] = [NSMutableArray new];
        [groups[provider] addObject:account];
    }

    CGFloat rowHeight = 63;
    CGFloat headerHeight = 43;
    CGFloat total = 8 + groups.count * headerHeight + self.store.accounts.count * rowHeight;
    TBPanel *list = Panel(nil, NSMakeRect(0, 0, width, total), nil, 0);
    CGFloat y = 6;
    for (NSDictionary *product in TBProviders()) {
        NSArray *entries = groups[product[@"id"]];
        if (!entries.count) continue;
        NSString *heading = [NSString stringWithFormat:@"%@ (%lu)", product[@"name"], (unsigned long)entries.count];
        Text(list, heading, NSMakeRect(0, y, width, headerHeight), 15, NSFontWeightSemibold, Primary());
        y += headerHeight;
        for (NSDictionary *account in entries) {
            [self addSettingsRow:account to:list y:y];
            y += rowHeight;
        }
    }
    self.settingsScroll = Scroll(root, NSMakeRect(x, SettingsHeaderHeight + 7, width, SettingsHeight - SettingsHeaderHeight - 78), list);
    return root;
}

- (void)addSettingsRow:(NSDictionary *)account to:(NSView *)list y:(CGFloat)y {
    NSString *accountID = account[@"id"];
    NSDictionary *snapshot = [self.store snapshot:accountID];
    CGFloat width = NSWidth(list.bounds);
    TBPanel *row = Panel(list, NSMakeRect(0, y, width, 62), nil, 0);
    CGFloat centerY = NSMidY(row.bounds);
    ProviderBadge(row, TBProvider(account[@"provider"]), 0, round(centerY - 17), 34);
    CGFloat statusX = width - 307;
    CGFloat nameWidth = statusX - 61;
    Text(row, TBDisplayName(account), NSMakeRect(47, centerY - 22, nameWidth, 23), 14, NSFontWeightSemibold, Primary());
    NSString *meta = TBPlanName(account, snapshot);
    if ([account[@"visible"] isEqual:@NO]) meta = [meta stringByAppendingString:@" · 已隐藏"];
    else if ([account[@"pinned"] boolValue]) meta = [meta stringByAppendingString:@" · 已置顶"];
    Text(row, meta, NSMakeRect(47, centerY + 1, nameWidth, 21), 12, NSFontWeightRegular, Muted());

    NSString *status = [self statusText:account];
    NSColor *statusColor = [self statusNeedsAttention:account] ? Warning() : Muted();
    Panel(row, NSMakeRect(statusX, centerY - 3, 6, 6), [self statusNeedsAttention:account] ? Warning() : Accent(), 3);
    NSTextField *statusLabel = Text(row, status, NSMakeRect(statusX + 14, 0, 126, NSHeight(row.bounds)), 12,
                                     NSFontWeightMedium, statusColor);
    statusLabel.toolTip = self.store.errors[accountID];
    CGFloat buttonY = round(centerY - 18);
    BOOL launchClaude = [account[@"provider"] isEqual:@"claude"] && ([account[@"authenticated"] boolValue] || snapshot.count);
    BOOL refreshCursor = [account[@"provider"] isEqual:@"cursor"] && TBIsAccountID(account[@"pairCode"]);
    NSString *connectTitle = launchClaude ? @"打开" : (refreshCursor || TBUsesAntigravityCLI(account)) ? @"刷新" : @"连接";
    SEL action = refreshCursor ? @selector(refreshOne:) : @selector(connectAccount:);
    TBButton *connect = Button(row, connectTitle, self, action, NSMakeRect(width - 154, buttonY, 73, 36), NO);
    if (refreshCursor) [connect setAccessibilityLabel:@"刷新 Cursor"];
    connect.payload = accountID;
    TBButton *edit = Button(row, @"编辑", self, @selector(editAccount:), NSMakeRect(width - 72, buttonY, 72, 36), NO);
    edit.payload = accountID;
    Rule(row, 0, NSHeight(row.bounds) - 1, width);

    NSMenu *context = [NSMenu new];
    NSArray<NSArray *> *actions = @[@[@"刷新", NSStringFromSelector(@selector(menuRefresh:))],
                                     @[@"上移", NSStringFromSelector(@selector(moveUp:))],
                                     @[@"下移", NSStringFromSelector(@selector(moveDown:))]];
    for (NSArray *action in actions) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:action[0] action:NSSelectorFromString(action[1]) keyEquivalent:@""];
        item.target = self;
        item.representedObject = accountID;
        [context addItem:item];
    }
    if (refreshCursor) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"重新连接" action:@selector(menuConnect:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = accountID;
        [context addItem:item];
    }
    row.menu = context;
}

- (void)openPreferences:(id)sender {
    self.showPreferences = YES;
    [self rebuildSettings];
}

- (void)closePreferences:(id)sender {
    self.showPreferences = NO;
    [self rebuildSettings];
}

- (void)moveUp:(NSMenuItem *)sender { [self moveAccount:sender.representedObject offset:-1]; }
- (void)moveDown:(NSMenuItem *)sender { [self moveAccount:sender.representedObject offset:1]; }

- (void)moveAccount:(NSString *)accountID offset:(NSInteger)offset {
    NSDictionary *account = [self.store account:accountID];
    if (!account) return;
    NSInteger current = [self.store.accounts indexOfObjectIdenticalTo:account];
    NSInteger next = current;
    do {
        next += offset;
        if (next < 0 || next >= (NSInteger)self.store.accounts.count) return;
    } while (![self.store.accounts[next][@"provider"] isEqual:account[@"provider"]]);
    [self.store.accounts exchangeObjectAtIndex:current withObjectAtIndex:next];
    NSError *error = nil;
    if (![self.store save:&error]) {
        [self.store.accounts exchangeObjectAtIndex:current withObjectAtIndex:next];
        [self showNotice:@"未能保存排序" body:error.localizedDescription];
    }
    [self rebuildSettings];
    if (self.boardPanel.isVisible) [self updatePopover];
}

- (NSPopUpButton *)choice:(NSView *)parent frame:(NSRect)frame labels:(NSArray<NSString *> *)labels
                   values:(NSArray *)values current:(id)current action:(SEL)action {
    NSPopUpButton *picker = [[TBPicker alloc] initWithFrame:frame pullsDown:NO];
    picker.focusRingType = NSFocusRingTypeNone;
    picker.cell.focusRingType = NSFocusRingTypeNone;
    [picker addItemsWithTitles:labels];
    for (NSInteger index = 0; index < picker.numberOfItems; index++) {
        NSMenuItem *item = [picker itemAtIndex:index];
        item.representedObject = values[index];
        if ([values[index] isEqual:current]) [picker selectItemAtIndex:index];
    }
    if (action) { picker.target = self; picker.action = action; }
    [parent addSubview:picker];
    return picker;
}

- (NSButton *)check:(NSView *)parent label:(NSString *)label frame:(NSRect)frame
            selected:(BOOL)value action:(SEL)action {
    NSButton *button = [[TBCheckbox alloc] initWithFrame:frame];
    [button setButtonType:NSButtonTypeSwitch];
    button.title = label;
    button.target = self;
    button.action = action;
    button.state = value ? NSControlStateValueOn : NSControlStateValueOff;
    [parent addSubview:button];
    return button;
}

- (void)addPreferencesTo:(NSView *)root {
    CGFloat x = SettingsInset;
    CGFloat width = SettingsWidth - 2 * SettingsInset;
    CGFloat control = x + width - 150;
    Text(root, @"刷新与提醒", NSMakeRect(x, 34, width - 156, 35), 26, NSFontWeightSemibold, Primary());
    TBButton *back = Button(root, @"返回账号", self, @selector(closePreferences:),
                            NSMakeRect(x + width - 124, 31, 124, 42), NO);
    back.image = Symbol(@"chevron.left", 14, @"");
    Rule(root, x, SettingsHeaderHeight, width);

    Text(root, @"后台刷新", NSMakeRect(x, 109, width, 30), 16, NSFontWeightSemibold, Primary());
    Text(root, @"刷新间隔", NSMakeRect(x, 147, width - 172, 38), 14, NSFontWeightMedium, Primary());
    [self choice:root frame:NSMakeRect(control, 147, 150, 38)
          labels:@[@"5 分钟", @"15 分钟", @"30 分钟", @"60 分钟"] values:@[@5, @15, @30, @60]
         current:self.store.preferences[@"refreshMinutes"] action:@selector(refreshPreference:)];
    [self check:root label:@"唤醒后刷新" frame:NSMakeRect(x, 190, width, 34)
       selected:[self.store.preferences[@"refreshOnWake"] boolValue] action:@selector(wakePreference:)];
    Wrap(root, @"Cursor 由 Chrome 扩展读取。Claude 用量随 Claude Code 会话同步。",
         NSMakeRect(x, 230, width, 26), 12, Muted());
    Rule(root, x, 270, width);

    Text(root, @"通知", NSMakeRect(x, 284, width, 30), 16, NSFontWeightSemibold, Primary());
    [self check:root label:@"发送系统通知" frame:NSMakeRect(x, 319, width, 34)
       selected:[self.store.preferences[@"notify"] boolValue] action:@selector(notificationPreference:)];
    Text(root, @"额度低于", NSMakeRect(x, 365, width - 172, 38), 14, NSFontWeightMedium, Primary());
    [self choice:root frame:NSMakeRect(control, 365, 150, 38)
          labels:@[@"10%", @"20%", @"30%", @"40%"] values:@[@10, @20, @30, @40]
         current:self.store.preferences[@"lowPercent"] action:@selector(lowPreference:)];
    Text(root, @"续费或到期提醒", NSMakeRect(x, 415, width - 172, 38), 14, NSFontWeightMedium, Primary());
    [self choice:root frame:NSMakeRect(control, 415, 150, 38)
          labels:@[@"当天", @"提前 1 天", @"提前 3 天", @"提前 7 天"] values:@[@0, @1, @3, @7]
         current:self.store.preferences[@"renewalDays"] action:@selector(renewalPreference:)];
    Wrap(root, @"余额提醒可在预付费账号里设置。", NSMakeRect(x, 477, width, 26), 12, Muted());
}

- (void)updatePreference:(NSString *)key value:(id)value {
    id old = self.store.preferences[key];
    self.store.preferences[key] = value;
    NSError *error = nil;
    if (![self.store save:&error]) {
        self.store.preferences[key] = old;
        [self showNotice:@"未能保存设置" body:error.localizedDescription];
        [self rebuildSettings];
    }
    if ([key isEqual:@"refreshMinutes"]) [self setRefreshTimer];
    if (self.boardPanel.isVisible) [self updatePopover];
}
- (void)refreshPreference:(NSPopUpButton *)sender { [self updatePreference:@"refreshMinutes" value:sender.selectedItem.representedObject]; }
- (void)wakePreference:(NSButton *)sender { [self updatePreference:@"refreshOnWake" value:@(sender.state == NSControlStateValueOn)]; }
- (void)lowPreference:(NSPopUpButton *)sender { [self updatePreference:@"lowPercent" value:sender.selectedItem.representedObject]; }
- (void)renewalPreference:(NSPopUpButton *)sender { [self updatePreference:@"renewalDays" value:sender.selectedItem.representedObject]; }

- (void)notificationPreference:(NSButton *)sender {
    if (sender.state != NSControlStateValueOn || self.store.demo) {
        [self updatePreference:@"notify" value:@(sender.state == NSControlStateValueOn && !self.store.demo)];
        [self rebuildSettings];
        return;
    }
    [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert
        completionHandler:^(BOOL granted, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self updatePreference:@"notify" value:@(granted)];
                [self rebuildSettings];
                if (!granted) [self showNotice:@"通知未开启" body:@"可以在 macOS 系统设置中为 Token Board 打开通知。"];
            });
        }];
}

- (NSTextField *)field:(NSView *)view x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width secure:(BOOL)secure {
    NSRect frame = NSMakeRect(x, y, width, 35);
    NSTextField *field = secure ? [[NSSecureTextField alloc] initWithFrame:frame] : [[NSTextField alloc] initWithFrame:frame];
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.controlSize = NSControlSizeLarge;
    field.font = [NSFont systemFontOfSize:13];
    field.backgroundColor = Surface();
    field.textColor = Primary();
    [view addSubview:field];
    return field;
}

- (void)addAccount:(id)sender { [self openEditor:nil]; }

- (void)editAccount:(TBButton *)sender { [self openEditor:sender.payload]; }

- (void)openEditor:(NSString *)accountID {
    if (self.editorWindow) return;
    NSDictionary *account = [self.store account:accountID];
    [self showSettings:nil];
    self.editingID = accountID;
    self.editingProvider = account[@"provider"] ?: self.reconnectingProvider ?: @"chatgpt";
    self.editorWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, EditorWidth, EditorHeight)
                                                   styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    self.editorWindow.title = account ? @"编辑账号" : self.reconnectingID ?
        [NSString stringWithFormat:@"连接 %@", TBProvider(self.editingProvider)[@"name"]] : @"添加账号";
    self.editorWindow.titleVisibility = NSWindowTitleHidden;
    self.editorWindow.titlebarAppearsTransparent = YES;
    self.editorWindow.backgroundColor = Surface();
    self.editorWindow.releasedWhenClosed = NO;
    [self installEditorView:[self editorView:account]];
    [self.settingsWindow beginSheet:self.editorWindow completionHandler:nil];
    [self.editorWindow makeFirstResponder:account ? self.planField : (self.secretField ?: self.providerConnectButton)];
}

- (void)installEditorView:(NSView *)view {
    // AppKit resizes a newly attached content view to the window's previous dimensions.
    NSSize preferredSize = view.frame.size;
    self.editorWindow.contentView = view;
    [self.editorWindow setContentSize:preferredSize];
}

- (TBPanel *)editorView:(NSDictionary *)account {
    BOOL api = [self.editingProvider isEqual:@"deepseek"];
    BOOL browser = UsesBrowserConnection(self.editingProvider);
    BOOL cursor = [self.editingProvider isEqual:@"cursor"];
    BOOL google = account && [self.editingProvider isEqual:@"gemini"];
    CGFloat extra = !account && (api || cursor) ? 43 : 0;
    BOOL desktopQuota = [account[@"usageSource"] isEqual:@"antigravity"];
    CGFloat googleHeight = google ? (desktopQuota ? AntigravitySpacing : GoogleWebSpacing) : 0;
    self.cursorDashboardField = nil;
    self.googleUsageField = nil;
    self.googleUsageHint = nil;
    self.googleUsagePanel = nil;
    self.googleUsageAccess = nil;
    self.editorOptions = nil;
    TBPanel *root = Panel(nil, NSMakeRect(0, 0, EditorWidth, account ? EditorHeight + googleHeight : LoginSheetHeight + extra), Surface(), 0);
    self.editorContent = root;
    NSString *title = account ? @"编辑账号" : self.reconnectingID ?
        [NSString stringWithFormat:@"连接 %@", TBProvider(self.editingProvider)[@"name"]] : @"添加账号";
    Text(root, title, NSMakeRect(28, 20, 504, 38), 24, NSFontWeightSemibold, Primary());
    Rule(root, 28, 72, 504);

    NSMutableArray *names = [NSMutableArray new], *ids = [NSMutableArray new];
    for (NSDictionary *provider in TBProviders()) { [names addObject:provider[@"name"]]; [ids addObject:provider[@"id"]]; }
    Text(root, @"服务", NSMakeRect(28, 86, 132, 35), 14, NSFontWeightMedium, Primary());
    self.providerField = [self choice:root frame:NSMakeRect(160, 86, 372, 35)
                              labels:names values:ids current:self.editingProvider action:@selector(editorServiceChanged:)];
    [self.providerField setAccessibilityLabel:@"服务"];
    self.providerField.enabled = !account && !self.reconnectingID;

    if (!account) {
        self.secretField = nil;
        NSString *instruction = @"在浏览器完成 OpenAI 登录后，账号会自动添加。";
        NSString *button = @"使用 ChatGPT 登录";
        SEL action = @selector(startNewCodexLogin:);
        if (browser) {
            NSString *name = TBProvider(self.editingProvider)[@"name"];
            instruction = [self.editingProvider isEqual:@"workbuddy"] ?
                @"首次请安装 Chrome 同步扩展。登录并打开「套餐与用量」后，账号和积分会自动导入。" :
                @"首次请安装 Chrome 同步扩展。登录 Gemini 后，账号和剩余额度会自动导入。";
            if (cursor) {
                Text(root, @"订阅来源", NSMakeRect(28, 129, 132, 35), 14, NSFontWeightMedium, Primary());
                self.cursorDashboardField = [self choice:root frame:NSMakeRect(160, 129, 372, 35)
                    labels:@[@"Cursor 订阅", @"X 订阅"] values:@[@"cursor", @"x"]
                    current:account[@"dashboard"] ?: [self.store account:self.reconnectingID][@"dashboard"] ?: @"cursor" action:NULL];
                [self.cursorDashboardField setAccessibilityLabel:@"Cursor 订阅来源"];
                instruction = @"登录后，在 Chrome 的 Token Board 扩展里点「授权并同步」。";
            }
            button = [NSString stringWithFormat:@"连接 %@", name];
            action = @selector(startBrowserConnection:);
        } else if ([self.editingProvider isEqual:@"claude"]) {
            instruction = @"在浏览器完成 Claude 登录。添加后从列表打开 Claude Code 同步额度。";
            button = @"使用 Claude 登录";
            action = @selector(startClaudeConnection:);
        } else if (api) {
            Text(root, @"API Key", NSMakeRect(28, 129, 132, 35), 14, NSFontWeightMedium, Primary());
            self.secretField = [self field:root x:160 y:129 width:372 secure:YES];
            [self.secretField setAccessibilityLabel:@"DeepSeek API Key"];
            Placeholder(self.secretField, @"粘贴 DeepSeek API Key");
            instruction = @"验证通过后自动添加账号并读取余额。API Key 保存在系统钥匙串。";
            button = @"验证并添加";
            action = @selector(startDeepSeekConnection:);
        }
        self.providerConnectionMessage = Text(root, instruction,
                                              NSMakeRect(28, 134 + extra, 504, 43), 13, NSFontWeightRegular, Muted());
        self.providerConnectionMessage.usesSingleLineMode = NO;
        self.providerConnectionMessage.maximumNumberOfLines = 2;
        self.providerConnectionMessage.lineBreakMode = NSLineBreakByWordWrapping;
        Rule(root, 28, 182 + extra, 504);
        TBButton *cancel = Button(root, @"取消", self, @selector(cancelEditor:), NSMakeRect(264, 194 + extra, 86, 42), NO);
        cancel.keyEquivalent = @"\033";
        if (browser) Button(root, TBChromeStoreURL() ? @"获取同步扩展" : @"安装 Chrome 扩展…", self, @selector(configureBrowserExtension:),
                             NSMakeRect(28, 194 + extra, 155, 42), NO);
        self.providerConnectButton = Button(root, button, self, action, NSMakeRect(364, 194 + extra, 168, 42), YES);
        self.providerConnectButton.keyEquivalent = @"\r";
        self.editorWindow.defaultButtonCell = self.providerConnectButton.cell;
        return root;
    }

    Text(root, @"套餐", NSMakeRect(28, 129, 132, 35), 14, NSFontWeightMedium, Primary());
    NSString *accountLabel = api ? @"API Key" : google ? @"Google 账号" : @"已连接账号";
    Text(root, accountLabel, NSMakeRect(28, 172, 132, 35), 14, NSFontWeightMedium, Primary());
    self.planField = [self field:root x:160 y:129 width:372 secure:NO];
    [self.planField setAccessibilityLabel:@"套餐"];
    Placeholder(self.planField, @"可选，优先使用你填写的套餐名");
    self.planField.stringValue = TBText(account[@"plan"]);

    if (google) {
        Text(root, @"额度来源", NSMakeRect(28, 215, 132, 35), 14, NSFontWeightMedium, Primary());
        self.googleUsageField = [self choice:root frame:NSMakeRect(160, 215, 372, 35)
                              labels:@[@"Gemini 网页", @"Antigravity CLI · 本机登录", @"Antigravity · Gemini 模型"]
                              values:@[@"gemini", @"antigravity-cli", @"antigravity"]
                             current:TBUsesAntigravity(account) ? account[@"usageSource"] : @"gemini" action:@selector(googleUsageChanged:)];
        [self.googleUsageField setAccessibilityLabel:@"额度来源"];
        self.googleUsageHint = Text(root, @"额度由 Chrome 扩展自动同步。", NSMakeRect(172, 256, 348, 22),
                                    12, NSFontWeightRegular, Muted());
        TBPanel *panel = Panel(root, NSMakeRect(160, 258, 372, 72), Sidebar(), 10);
        panel.stroke = Line();
        self.googleUsagePanel = panel;
        Text(panel, @"保持 Antigravity 的 Settings → Models 页面打开。", NSMakeRect(12, 8, 348, 18),
             12, NSFontWeightRegular, Muted());
        Text(panel, @"授权 Token Board 读取用量。", NSMakeRect(12, 29, 184, 34), 12, NSFontWeightRegular, Muted());
        self.googleUsageAccess = Button(panel, @"打开辅助功能设置", self, @selector(openAntigravityAccess:),
                                         NSMakeRect(208, 29, 152, 34), NO);
    }

    TBPanel *options = Panel(root, NSMakeRect(0, EditorOptionsTop + googleHeight, EditorWidth, EditorHeight - EditorOptionsTop), nil, 0);
    self.editorOptions = options;
    self.hasDateField = [self check:options label:@"记录续费或到期" frame:NSMakeRect(26, 0, 142, 36)
                             selected:TBText(account[@"renewal"]).length > 0 action:@selector(dateToggled:)];
    self.dateField = [[NSDatePicker alloc] initWithFrame:NSMakeRect(181, 3, 149, 30)];
    self.dateField.controlSize = NSControlSizeLarge;
    self.dateField.datePickerStyle = NSDatePickerStyleTextFieldAndStepper;
    self.dateField.datePickerElements = NSDatePickerElementFlagYearMonthDay;
    [self.dateField setAccessibilityLabel:@"续费或到期日期"];
    self.dateField.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    self.dateField.dateValue = [DayFormat() dateFromString:TBText(account[@"renewal"])] ?: NSDate.date;
    [options addSubview:self.dateField];
    self.renewField = [self check:options label:@"记录为自动续费" frame:NSMakeRect(346, 0, 184, 36)
                           selected:account ? [account[@"autoRenew"] boolValue] : YES action:NULL];
    self.thresholdField = [self field:options x:160 y:0 width:160 secure:NO];
    self.thresholdField.stringValue = TBText(account[@"lowBalance"]);
    Placeholder(self.thresholdField, @"余额提醒阈值");
    self.currencyField = [self choice:options frame:NSMakeRect(330, 0, 202, 35) labels:@[@"CNY 人民币", @"USD 美元"]
                             values:@[@"CNY", @"USD"] current:TBText(account[@"currency"]) action:NULL];
    NSTextField *lowBalanceLabel = Text(options, @"低余额提醒", NSMakeRect(28, 0, 130, 35), 14, NSFontWeightMedium, Primary());
    self.visibleField = [self check:options label:@"显示在菜单栏" frame:NSMakeRect(26, 49, 176, 34)
                            selected:![account[@"visible"] isEqual:@NO] action:NULL];
    self.pinField = [self check:options label:@"置顶" frame:NSMakeRect(211, 49, 171, 34)
                        selected:[account[@"pinned"] boolValue] action:NULL];
    self.formErrorLabel = Text(options, @"", NSMakeRect(28, 89, 504, 23), 12, NSFontWeightMedium, Warning());
    Rule(options, 28, 121, 504);

    TBButton *remove = Button(options, @"移除账号", self, @selector(confirmRemove:), NSMakeRect(28, 139, 106, 42), NO);
    remove.visualStyle = TBButtonDestructive;
    remove.hasDestructiveAction = YES;
    TBButton *cancel = Button(options, @"取消", self, @selector(cancelEditor:), NSMakeRect(316, 139, 82, 42), NO);
    cancel.keyEquivalent = @"\033";
    TBButton *save = Button(options, @"保存", self, @selector(saveEditor:), NSMakeRect(410, 139, 122, 42), YES);
    save.keyEquivalent = @"\r";
    self.editorWindow.defaultButtonCell = save.cell;

    if (api) {
        self.secretField = [self field:root x:160 y:172 width:372 secure:YES];
        [self.secretField setAccessibilityLabel:@"DeepSeek API Key"];
        Placeholder(self.secretField, @"留空保留当前 API Key");
    } else {
        NSString *identity = TBText(account[@"identity"]);
        self.secretField = Text(root, identity.length ? identity : @"连接后自动识别",
                                NSMakeRect(160, 172, 372, 35), 13, NSFontWeightRegular, Muted());
        self.secretField.selectable = identity.length > 0;
        if (identity.length) self.secretField.toolTip = identity;
    }
    self.hasDateField.hidden = api;
    self.dateField.hidden = api;
    self.renewField.hidden = api;
    self.thresholdField.hidden = !api;
    self.currencyField.hidden = !api;
    lowBalanceLabel.hidden = !api;
    if (google) [self googleUsageChanged:nil];
    [self dateToggled:nil];
    return root;
}

- (void)googleUsageChanged:(id)sender {
    NSString *source = self.googleUsageField.selectedItem.representedObject;
    BOOL desktop = [source isEqual:@"antigravity"];
    self.googleUsageHint.hidden = desktop;
    self.googleUsageHint.stringValue = [source isEqual:@"antigravity-cli"] ? @"额度来自本机 agy 当前登录的账号。" :
                                                                             @"额度由 Chrome 扩展自动同步。";
    self.googleUsagePanel.hidden = !desktop;
    self.googleUsageAccess.hidden = self.store.demo;
    CGFloat spacing = desktop ? AntigravitySpacing : GoogleWebSpacing;
    NSSize size = NSMakeSize(EditorWidth, EditorHeight + spacing);
    if (self.editorWindow.contentView == self.editorContent) [self.editorWindow setContentSize:size];
    else [self.editorContent setFrameSize:size];
    [self.editorOptions setFrameOrigin:NSMakePoint(0, EditorOptionsTop + spacing)];
}

- (void)openAntigravityAccess:(id)sender {
    if (!AXIsProcessTrusted()) {
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    }
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)editorServiceChanged:(NSPopUpButton *)sender {
    self.editingProvider = sender.selectedItem.representedObject;
    [self installEditorView:[self editorView:nil]];
    [self.editorWindow makeFirstResponder:self.secretField ?: self.providerConnectButton];
}

- (void)dateToggled:(id)sender {
    BOOL enabled = self.hasDateField.state == NSControlStateValueOn;
    self.dateField.enabled = enabled;
    self.renewField.enabled = enabled;
}

- (void)setConnectionMessage:(NSString *)message error:(BOOL)error {
    self.providerConnectionMessage.textColor = error ? Warning() : Muted();
    self.providerConnectionMessage.stringValue = message;
}

- (TBPanel *)browserExtensionGuideView {
    CGFloat textWidth = ExtensionGuideWidth - 56;
    TBPanel *guide = Panel(nil, NSMakeRect(0, 0, ExtensionGuideWidth, 353), Surface(), 0);
    Text(guide, @"安装 Token Board 同步扩展", NSMakeRect(28, 20, textWidth, 38), 24, NSFontWeightSemibold, Primary());
    Text(guide, @"扩展随应用打包，在当前 Chrome 个人资料安装一次即可。",
         NSMakeRect(28, 62, textWidth, 26), 13, NSFontWeightRegular, Muted());
    Rule(guide, 28, 100, textWidth);
    Text(guide, @"1. 点下方按钮打开扩展页，文件夹路径会同时复制。",
         NSMakeRect(28, 112, textWidth, 28), 14, NSFontWeightMedium, Primary());
    Text(guide, @"2. 在 Chrome 打开「开发者模式」，点「加载未打包的扩展程序」。",
         NSMakeRect(28, 145, textWidth, 28), 14, NSFontWeightMedium, Primary());
    Text(guide, @"3. 在选取窗口按 ⌘⇧G，再按 ⌘V 粘贴路径，回车后点「打开」。",
         NSMakeRect(28, 178, textWidth, 28), 14, NSFontWeightMedium, Primary());
    Text(guide, @"4. 回到刚打开的服务标签页完成登录，Token Board 会继续连接。",
         NSMakeRect(28, 211, textWidth, 28), 14, NSFontWeightMedium, Primary());
    Text(guide, @"已安装旧版时，在「Token Board · 用量同步」卡片上点重新加载。",
         NSMakeRect(28, 248, textWidth, 24), 12, NSFontWeightRegular, Muted());
    Rule(guide, 28, 278, textWidth);
    TBButton *back = Button(guide, @"返回", self, @selector(closeBrowserExtensionGuide:),
                            NSMakeRect(ExtensionGuideWidth - 342, 293, 86, 42), NO);
    back.keyEquivalent = @"\033";
    TBButton *open = Button(guide, @"打开扩展页并复制路径", self, @selector(openBrowserExtensionSetup:),
                            NSMakeRect(ExtensionGuideWidth - 244, 293, 216, 42), YES);
    open.keyEquivalent = @"\r";
    self.editorWindow.defaultButtonCell = open.cell;
    return guide;
}

- (void)configureBrowserExtension:(id)sender {
    NSURL *store = TBChromeStoreURL();
    if (store && !self.store.demo) {
        if (!self.pendingBrowserID) [self startBrowserConnection:nil];
        if (self.pendingBrowserID) [self openInChrome:store.absoluteString];
        return;
    }
    self.editorWindow.title = @"安装 Chrome 扩展";
    [self installEditorView:[self browserExtensionGuideView]];
}

- (void)closeBrowserExtensionGuide:(id)sender {
    self.editorWindow.title = self.reconnectingID ?
        [NSString stringWithFormat:@"连接 %@", TBProvider(self.editingProvider)[@"name"]] : @"添加账号";
    [self.editorContent setFrameSize:NSMakeSize(EditorWidth, LoginSheetHeight + (self.cursorDashboardField ? 43 : 0))];
    [self installEditorView:self.editorContent];
    self.editorWindow.defaultButtonCell = self.providerConnectButton.cell;
}

- (void)openBrowserExtensionSetup:(id)sender {
    [self closeBrowserExtensionGuide:nil];
    if (!self.pendingBrowserID) [self startBrowserConnection:nil];
    if (!self.pendingBrowserID) return;
    NSURL *extension = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Browser Extension" isDirectory:YES];
    [self copyString:extension.path];
    [self setConnectionMessage:@"已复制扩展路径。加载完成后，在刚打开的服务标签页登录。" error:NO];
    [self openInChrome:@"chrome://extensions"];
}

- (void)startBrowserConnection:(id)sender {
    NSString *provider = self.editingProvider;
    BOOL workbuddy = [provider isEqual:@"workbuddy"];
    NSString *name = TBProvider(provider)[@"name"];
    BOOL cursor = [provider isEqual:@"cursor"];
    BOOL xSubscription = [self.cursorDashboardField.selectedItem.representedObject isEqual:@"x"];
    NSString *address = workbuddy ? @"https://www.workbuddy.cn/" : cursor ?
        (xSubscription ? @"https://grok.com/dashboard" : @"https://cursor.com/dashboard/spending") : @"https://gemini.google.com/usage";
    NSString *flow = self.pendingBrowserFlow ?: NSUUID.UUID.UUIDString;
    address = [address stringByAppendingFormat:@"#token-board=%@", flow];
    if (self.pendingBrowserID) {
        [self openInChrome:address];
        return;
    }
    NSDictionary *existing = [self.store account:self.reconnectingID];
    NSString *identifier = existing[@"id"] ?: NSUUID.UUID.UUIDString;
    NSString *code = TBText(existing[@"pairCode"]);
    if (!TBIsAccountID(code)) code = NSUUID.UUID.UUIDString;

    if (!self.store.demo) {
        NSError *error = nil;
        if (!TBInstallBrowserHost(&error) || !TBPrepareBrowserLink(provider, identifier, code, flow, &error)) {
            [self setConnectionMessage:error.localizedDescription ?: @"未能准备浏览器连接。" error:YES];
            return;
        }
    }
    self.pendingBrowserID = identifier;
    self.pendingBrowserCode = code;
    self.pendingBrowserFlow = flow;
    self.pendingBrowserExpiry = [NSDate dateWithTimeIntervalSinceNow:20 * 60];
    if (self.store.demo) {
        NSMutableDictionary *reading = workbuddy ?
            [TBSnapshot(@[], @[TBAmount(@"剩余积分", @"2480", @"积分")], @"标准版") mutableCopy] :
            [TBSnapshot(@[TBWindow(@"5 小时", 22, nil)], @[], @"Ultra 5X") mutableCopy];
        if (cursor) reading = [TBSnapshot(@[TBWindow(@"Cursor 模型", 24, @(NSDate.date.timeIntervalSince1970 + 86400))], @[], @"Pro") mutableCopy];
        reading[@"identity"] = workbuddy ? @"139****7890" : cursor ? @"cursor-demo@example.com" : @"gemini-demo@example.com";
        reading[@"accountType"] = @"personal";
        [self finishBrowserConnection:reading];
        return;
    }
    self.providerField.enabled = NO;
    self.cursorDashboardField.enabled = NO;
    self.providerConnectButton.title = [NSString stringWithFormat:@"重新打开 %@", name];
    [self.providerConnectButton setAccessibilityLabel:self.providerConnectButton.title];
    NSString *instruction = workbuddy ?
        @"等候 Chrome 扩展。登录 WorkBuddy 并打开「套餐与用量」后会自动同步。" :
        cursor ? @"登录后，在 Chrome 的 Token Board 扩展里点「授权并同步」。" :
                 @"等候 Chrome 扩展。登录 Gemini 后会自动同步账号和额度。";
    [self setConnectionMessage:instruction error:NO];
    [self openInChrome:address];
}

- (void)checkBrowserPairing {
    if (!self.pendingBrowserID) return;
    NSDictionary *reading = TBReadBrowserLink(self.editingProvider, self.pendingBrowserID, self.pendingBrowserCode);
    if (reading.count) {
        [self finishBrowserConnection:reading];
        return;
    }
    NSTimeInterval remaining = self.pendingBrowserExpiry.timeIntervalSinceNow;
    if (remaining <= 0) {
        [self closeBrowserPairing];
        self.providerField.enabled = !self.reconnectingID;
        self.cursorDashboardField.enabled = YES;
        self.providerConnectButton.title = [NSString stringWithFormat:@"连接 %@", TBProvider(self.editingProvider)[@"name"]];
        [self.providerConnectButton setAccessibilityLabel:self.providerConnectButton.title];
        [self setConnectionMessage:@"连接已过期，请重新开始。" error:YES];
        return;
    }
    NSString *state = TBReadBrowserLinkState(self.editingProvider, self.pendingBrowserID, self.pendingBrowserFlow);
    BOOL cursor = [self.editingProvider isEqual:@"cursor"];
    NSDictionary *messages = @{
        @"ready":@"Chrome 扩展已连接，正在等待用量页加载…",
        @"login":@"Chrome 扩展已连接。请在打开的标签页完成登录。",
        @"identity": cursor ? @"已读取 Cursor 用量。若账号核验未完成，请展开网页的用户菜单，再点扩展里的「同步当前用量」。" :
                            @"已找到用量页。请展开网页的头像菜单，方便识别当前账号。",
        @"invalid":@"当前网页账号无法绑定。请确认它是要连接的账号，或从列表重新连接。",
        @"usage":[self.editingProvider isEqual:@"workbuddy"] ? @"扩展已连接。请打开 WorkBuddy「个人中心 → 套餐与用量」。" :
            cursor ? @"扩展已连接。请在仪表盘打开「Spending」或「Usage」用量页。" :
                     @"Chrome 扩展已连接。请确认 Gemini 打开的是「使用量限制」页。"
    };
    NSString *message = messages[state];
    if (message) [self setConnectionMessage:message error:[state isEqual:@"invalid"]];
    else if (remaining < 20 * 60 - 14) {
        NSString *instruction = cursor ? @"在 Cursor 用量页打开 Chrome 的 Token Board 扩展，点「授权并同步」。" :
            TBChromeStoreURL() ? @"首次请安装同步扩展，然后在已打开的服务标签页完成登录。" :
            @"未收到 Chrome 扩展回传。请确认同步扩展已加载，并在服务标签页完成登录。";
        [self setConnectionMessage:instruction error:YES];
    }
}

- (NSMutableDictionary *)newAccount:(NSString *)identifier provider:(NSString *)provider {
    return [@{@"id":identifier, @"provider":provider, @"type":@"unclassified",
              @"visible":@YES, @"pinned":@NO} mutableCopy];
}

- (BOOL)saveConnectedAccount:(NSMutableDictionary *)account previous:(NSMutableDictionary *)existing snapshot:(NSDictionary *)reading {
    NSString *identifier = account[@"id"];
    account[@"authenticated"] = @YES;
    account[@"connectionRevision"] = NSUUID.UUID.UUIDString;
    NSUInteger index = existing ? [self.store.accounts indexOfObjectIdenticalTo:existing] : self.store.accounts.count;
    if (existing) self.store.accounts[index] = account;
    else [self.store.accounts addObject:account];
    NSError *error = nil;
    if (![self.store save:&error]) {
        if (existing) self.store.accounts[index] = existing;
        else [self.store.accounts removeLastObject];
        [self setConnectionMessage:error.localizedDescription ?: @"未能保存账号。" error:YES];
        return NO;
    }
    if (reading && ![self.store saveSnapshot:reading accountID:identifier error:&error]) {
        self.store.errors[identifier] = error.localizedDescription ?: @"首条读数待更新。";
    } else {
        [self.store.errors removeObjectForKey:identifier];
    }
    [self cancelEditor:nil];
    self.showPreferences = NO;
    [self rebuildSettings];
    if (self.boardPanel.isVisible) [self updatePopover];
    return YES;
}

- (void)finishBrowserConnection:(NSDictionary *)reading {
    NSString *identifier = self.pendingBrowserID;
    NSString *identity = TBText(reading[@"identity"]);
    if (!identifier || !identity.length) return;
    NSMutableDictionary *existing = [self.store account:identifier];
    NSMutableDictionary *account = existing ? [existing mutableCopy] : [self newAccount:identifier provider:self.editingProvider];
    account[@"identity"] = identity;
    account[@"pairCode"] = self.pendingBrowserCode;
    if (self.cursorDashboardField) account[@"dashboard"] = self.cursorDashboardField.selectedItem.representedObject;
    if (TBText(reading[@"plan"]).length) account[@"detectedPlan"] = reading[@"plan"];
    if (TBText(reading[@"accountType"]).length) account[@"type"] = reading[@"accountType"];
    [self saveConnectedAccount:account previous:existing snapshot:reading];
}

- (void)closeBrowserPairing {
    NSString *identifier = self.pendingBrowserID;
    if (identifier && !self.store.demo)
        TBClearBrowserLink(self.editingProvider, identifier, [self.store account:identifier] == nil);
    self.pendingBrowserID = nil;
    self.pendingBrowserCode = nil;
    self.pendingBrowserFlow = nil;
    self.pendingBrowserExpiry = nil;
}

- (void)startClaudeConnection:(id)sender {
    if (self.pendingClaudeID) return;
    NSString *identifier = self.reconnectingID ?: NSUUID.UUID.UUIDString;
    BOOL newAccount = !self.reconnectingID;
    self.pendingClaudeID = identifier;
    NSDictionary *draft = @{@"id":identifier};
    if (self.store.demo) {
        NSDictionary *profile = TBParseClaudeIdentity(@{@"loggedIn":@YES, @"authMethod":@"claude.ai",
            @"email":@"claude-demo@example.com", @"subscriptionType":@"max"}, nil);
        [self finishClaudeConnection:identifier newAccount:newAccount profile:profile error:nil];
        return;
    }
    self.providerField.enabled = NO;
    self.providerConnectButton.enabled = NO;
    [self setConnectionMessage:@"请在浏览器完成 Claude 登录…" error:NO];
    NSError *error = nil;
    self.pendingClaudeTask = TBLaunchClaudeLogin(draft, ^(NSError *failure) {
        if (failure || ![self.pendingClaudeID isEqual:identifier]) {
            [self finishClaudeConnection:identifier newAccount:newAccount profile:nil error:failure];
            return;
        }
        self.pendingClaudeTask = nil;
        [self setConnectionMessage:@"正在识别 Claude 账号和套餐…" error:NO];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSError *statusError = nil;
            NSDictionary *profile = TBReadClaudeIdentity(draft, &statusError);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishClaudeConnection:identifier newAccount:newAccount profile:profile error:statusError];
            });
        });
    }, &error);
    if (!self.pendingClaudeTask) [self finishClaudeConnection:identifier newAccount:newAccount profile:nil error:error];
}

- (void)finishClaudeConnection:(NSString *)identifier newAccount:(BOOL)newAccount profile:(NSDictionary *)profile error:(NSError *)error {
    BOOL active = [self.pendingClaudeID isEqual:identifier];
    if (active) {
        self.pendingClaudeID = nil;
        self.pendingClaudeTask = nil;
    }
    if (!active || !profile) {
        if (newAccount && !self.store.demo) TBDiscardClaudeDraft(identifier);
        if (active) [self resetClaudeConnection:error];
        return;
    }

    for (NSDictionary *record in self.store.accounts) {
        if ([record[@"id"] isEqual:identifier] || ![record[@"provider"] isEqual:@"claude"] ||
            ![record[@"identity"] isEqual:profile[@"identity"]] ||
            ![TBText(record[@"workspaceID"]) isEqual:TBText(profile[@"workspaceID"])]) continue;
        if (newAccount && !self.store.demo) TBDiscardClaudeDraft(identifier);
        [self resetClaudeConnection:TBError(@"此 Claude 账号已添加。可以从账号列表打开 Claude Code。")];
        return;
    }

    NSMutableDictionary *existing = [self.store account:identifier];
    NSMutableDictionary *account = existing ? [existing mutableCopy] : [self newAccount:identifier provider:@"claude"];
    [account addEntriesFromDictionary:profile];
    if (!self.store.demo && !TBPrepareClaude(account, &error)) {
        if (newAccount) TBDiscardClaudeDraft(identifier);
        [self resetClaudeConnection:error];
        return;
    }
    if (![self saveConnectedAccount:account previous:existing snapshot:nil]) {
        if (newAccount && !self.store.demo) TBDiscardClaudeDraft(identifier);
        [self resetClaudeConnection:nil];
    }
}

- (void)resetClaudeConnection:(NSError *)error {
    self.providerField.enabled = !self.reconnectingID;
    self.providerConnectButton.enabled = YES;
    if (error) [self setConnectionMessage:error.localizedDescription error:YES];
}

- (void)startDeepSeekConnection:(id)sender {
    NSString *key = [self trimmed:self.secretField];
    if (!key.length || [key rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) {
        [self setConnectionMessage:@"请输入有效的 DeepSeek API Key。" error:YES];
        [self.editorWindow makeFirstResponder:self.secretField];
        return;
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    self.pendingDeepSeekID = identifier;
    self.providerField.enabled = NO;
    self.secretField.enabled = NO;
    self.providerConnectButton.enabled = NO;
    [self setConnectionMessage:@"正在验证 API Key 并读取余额…" error:NO];
    if (self.store.demo) {
        NSDictionary *reading = TBSnapshot(@[], @[TBAmount(@"总余额", @"86.40", @"CNY")], @"预付费");
        [self finishDeepSeekConnection:identifier key:key reading:reading error:nil];
        return;
    }
    TBFetchDeepSeekBalance(key, ^(NSDictionary *reading, NSError *failure) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishDeepSeekConnection:identifier key:key reading:reading error:failure];
        });
    });
}

- (void)finishDeepSeekConnection:(NSString *)identifier key:(NSString *)key reading:(NSDictionary *)reading error:(NSError *)error {
    if (![self.pendingDeepSeekID isEqual:identifier]) return;
    self.pendingDeepSeekID = nil;
    if (reading && (self.store.demo || TBSecureSave(identifier, key, &error))) {
        NSMutableDictionary *account = [self newAccount:identifier provider:@"deepseek"];
        account[@"type"] = @"prepaid";
        NSString *currency = TBText(TBArray(reading[@"amounts"]).firstObject[@"unit"]);
        account[@"currency"] = currency.length ? currency : @"CNY";
        if ([self saveConnectedAccount:account previous:nil snapshot:reading]) return;
        if (!self.store.demo) TBSecureRemove(identifier);
    } else {
        [self setConnectionMessage:error.localizedDescription ?: @"无法读取余额，请重试。" error:YES];
    }
    self.providerField.enabled = YES;
    self.secretField.enabled = YES;
    self.providerConnectButton.enabled = YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self closeBrowserPairing];
    [self closeBoard];
    if (self.pendingClaudeTask.running) [self.pendingClaudeTask terminate];
    if (self.pendingCodexTask.running) [self.pendingCodexTask terminate];
}

- (void)cancelEditor:(id)sender {
    [self closeBrowserPairing];
    self.reconnectingID = nil;
    self.reconnectingProvider = nil;
    self.pendingDeepSeekID = nil;
    self.pendingClaudeID = nil;
    if (self.pendingClaudeTask.running) [self.pendingClaudeTask terminate];
    self.pendingClaudeTask = nil;
    if (self.pendingCodexAccountID) {
        self.pendingCodexAccountID = nil;
        if (self.pendingCodexTask.running) [self.pendingCodexTask terminate];
        self.pendingCodexTask = nil;
    }
    if (self.editorWindow.sheetParent) [self.settingsWindow endSheet:self.editorWindow];
    self.editorWindow = nil;
    self.editorContent = nil;
    self.editorOptions = nil;
    self.secretField = nil;
    self.editingID = nil;
    self.providerConnectButton = nil;
    self.providerConnectionMessage = nil;
}

- (void)startNewCodexLogin:(id)sender {
    if (self.loginPending.count) {
        self.providerConnectionMessage.stringValue = @"请先完成或关闭正在进行的 ChatGPT 登录。";
        return;
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    self.pendingCodexAccountID = identifier;
    [self.loginPending addObject:identifier];
    if (self.store.demo) {
        NSDictionary *example = TBParseCodexIdentity(@{
            @"account":@{@"type":@"chatgpt", @"email":@"new-demo@example.com", @"planType":@"plus"}
        }, nil);
        [self finishNewCodexLogin:identifier profile:example error:nil];
        return;
    }
    self.providerField.enabled = NO;
    self.providerConnectButton.enabled = NO;
    self.providerConnectionMessage.textColor = Muted();
    self.providerConnectionMessage.stringValue = @"请在浏览器完成 OpenAI 登录…";
    NSDictionary *draft = @{@"id":identifier};
    NSError *launchError = nil;
    self.pendingCodexTask = TBLaunchCodexLogin(draft, ^(NSError *failure) {
        if (failure || ![self.pendingCodexAccountID isEqual:identifier]) {
            [self finishNewCodexLogin:identifier profile:nil error:failure];
            return;
        }
        self.pendingCodexTask = nil;
        self.providerConnectionMessage.stringValue = @"正在识别账号和套餐…";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSError *error = nil;
            NSDictionary *profile = TBReadCodexIdentity(draft, &error);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishNewCodexLogin:identifier profile:profile error:error];
            });
        });
    }, &launchError);
    if (!self.pendingCodexTask) [self finishNewCodexLogin:identifier profile:nil error:launchError];
}

- (void)finishNewCodexLogin:(NSString *)identifier profile:(NSDictionary *)profile error:(NSError *)error {
    [self.loginPending removeObject:identifier];
    if (![self.pendingCodexAccountID isEqual:identifier]) {
        TBDiscardCodexDraft(identifier);
        return;
    }
    self.pendingCodexAccountID = nil;
    self.pendingCodexTask = nil;
    if (profile) {
        NSMutableDictionary *account = [profile mutableCopy];
        [account addEntriesFromDictionary:@{@"id":identifier, @"provider":@"chatgpt", @"visible":@YES,
                                            @"pinned":@NO, @"authenticated":@YES,
                                            @"connectionRevision":NSUUID.UUID.UUIDString}];
        [self.store.accounts addObject:account];
        if ([self.store save:&error]) {
            self.showPreferences = NO;
            [self cancelEditor:nil];
            [self rebuildSettings];
            [self refreshAccount:account];
            return;
        }
        [self.store.accounts removeLastObject];
    }
    TBDiscardCodexDraft(identifier);
    self.providerField.enabled = YES;
    self.providerConnectButton.enabled = YES;
    self.providerConnectionMessage.textColor = Warning();
    self.providerConnectionMessage.stringValue = error.localizedDescription ?: @"登录未完成，请重试。";
}

- (NSString *)trimmed:(NSTextField *)field {
    return [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)saveEditor:(id)sender {
    NSMutableDictionary *existing = [self.store account:self.editingID];
    if (!existing) return;
    NSMutableDictionary *account = [existing mutableCopy];
    NSString *identifier = account[@"id"];
    account[@"plan"] = [self trimmed:self.planField];
    account[@"visible"] = @(self.visibleField.state == NSControlStateValueOn);
    account[@"pinned"] = @(self.pinField.state == NSControlStateValueOn);
    NSString *renewal = self.hasDateField.state == NSControlStateValueOn && !self.hasDateField.hidden ?
        [DayFormat() stringFromDate:self.dateField.dateValue] : @"";
    account[@"renewal"] = renewal;
    account[@"autoRenew"] = @(self.renewField.state == NSControlStateValueOn && renewal.length > 0);
    if (self.googleUsageField) {
        account[@"usageSource"] = self.googleUsageField.selectedItem.representedObject;
        if (TBUsesAntigravityCLI(account)) {
            for (NSDictionary *other in self.store.accounts) {
                if (other != existing && TBUsesAntigravityCLI(other)) {
                    self.formErrorLabel.stringValue = @"本机 Antigravity CLI 登录已用于另一条账号记录。";
                    return;
                }
            }
        }
        if (![account[@"usageSource"] isEqual:existing[@"usageSource"] ?: @"gemini"]) account[@"connectionRevision"] = NSUUID.UUID.UUIDString;
    }

    NSError *error = nil;
    NSString *previousSecret = @"";
    BOOL api = [account[@"provider"] isEqual:@"deepseek"];
    NSString *credential = api ? [self trimmed:self.secretField] : @"";
    if (api) {
        NSString *threshold = [self trimmed:self.thresholdField];
        if (threshold.length && (!TBNumber(threshold) || [TBNumber(threshold) doubleValue] < 0)) {
            self.formErrorLabel.stringValue = @"请输入有效的非负余额阈值。";
            return;
        }
        if ([credential rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) {
            self.formErrorLabel.stringValue = @"API Key 中不能包含空格或换行。";
            return;
        }
        account[@"lowBalance"] = threshold;
        account[@"currency"] = self.currencyField.selectedItem.representedObject;
    }
    if (credential.length && !self.store.demo) {
        previousSecret = TBSecureRead(identifier);
        if (!TBSecureSave(identifier, credential, &error)) {
            self.formErrorLabel.stringValue = error.localizedDescription;
            return;
        }
        account[@"connectionRevision"] = NSUUID.UUID.UUIDString;
    }

    NSUInteger pos = [self.store.accounts indexOfObjectIdenticalTo:existing];
    self.store.accounts[pos] = account;
    if (![self.store save:&error]) {
        self.store.accounts[pos] = existing;
        if (credential.length && !self.store.demo) {
            if (previousSecret.length) TBSecureSave(identifier, previousSecret, nil);
            else TBSecureRemove(identifier);
        }
        self.formErrorLabel.stringValue = error.localizedDescription;
        return;
    }
    if (!self.store.demo && credential.length) {
        [self.store.snapshots removeObjectForKey:identifier];
        [NSFileManager.defaultManager removeItemAtURL:TBScopedDirectory(@"Snapshots", identifier) error:nil];
    }
    self.showPreferences = NO;
    [self cancelEditor:nil];
    [self rebuildSettings];
    [self refreshAccount:account];
}

- (void)confirmRemove:(id)sender {
    NSString *identifier = self.editingID;
    NSDictionary *account = [self.store account:identifier];
    if (!account) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"移除「%@」？", TBDisplayName(account)];
    alert.informativeText = @"Token Board 会停止刷新并清理这条本机记录。服务上的账号和订阅会保留。";
    [alert addButtonWithTitle:@"取消"];
    NSButton *remove = [alert addButtonWithTitle:@"移除账号"];
    remove.hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:self.editorWindow completionHandler:^(NSModalResponse reply) {
        if (reply != NSAlertSecondButtonReturn) return;
        NSError *error = nil;
        if (![self.store removeAccount:identifier error:&error]) {
            self.formErrorLabel.stringValue = error.localizedDescription;
            return;
        }
        if (!self.store.demo && [account[@"provider"] isEqual:@"deepseek"]) TBSecureRemove(identifier);
        [self cancelEditor:nil];
        [self rebuildSettings];
        if (self.boardPanel.isVisible) [self updatePopover];
    }];
}

- (void)connectAccount:(TBButton *)sender {
    NSDictionary *account = [self.store account:sender.payload];
    if (account) [self connectRecord:account];
}

- (void)menuConnect:(NSMenuItem *)sender {
    NSDictionary *account = [self.store account:sender.representedObject];
    if (account) [self connectRecord:account];
}

- (void)connectRecord:(NSDictionary *)account {
    if (self.store.demo) {
        [self showNotice:@"演示模式" body:@"这里使用示例读数。退出演示后可以连接自己的账号。"];
        return;
    }
    NSString *provider = account[@"provider"];
    NSString *identifier = account[@"id"];
    if (TBUsesAntigravityCLI(account)) {
        [self refreshAccount:account];
        return;
    }
    if (TBUsesAntigravity(account)) {
        [self openEditor:identifier];
        return;
    }
    if ([provider isEqual:@"deepseek"]) {
        if (!TBSecureRead(identifier).length) {
            [self openEditor:identifier];
        } else {
            [self refreshAccount:account];
        }
        return;
    }
    if ([provider isEqual:@"chatgpt"]) {
        if (self.loginPending.count) {
            [self showNotice:@"正在等待一个 Codex 登录" body:@"请完成或关闭当前授权后，再连接下一个账号。"];
            return;
        }
        [self.loginPending addObject:identifier];
        NSError *error = nil;
        TBStore *store = self.store;
        if (!TBLaunchCodexLogin(account, ^(NSError *failure) {
            [self.loginPending removeObject:identifier];
            if (self.store != store) return;
            NSDictionary *current = [self.store account:identifier];
            if (!current) return;
            if (failure) self.store.errors[identifier] = failure.localizedDescription;
            else [self refreshAccount:current];
            [self rebuildSettings];
            if (self.boardPanel.isVisible) [self updatePopover];
        }, &error)) {
            [self.loginPending removeObject:identifier];
            [self showNotice:@"无法启动 Codex 登录" body:error.localizedDescription];
        }
        [self rebuildSettings];
        return;
    }
    if ([provider isEqual:@"claude"] && ([account[@"authenticated"] boolValue] || [self.store snapshot:identifier].count)) {
        NSError *error = nil;
        NSString *command = TBPrepareClaude(account, &error);
        if (!command) { [self showNotice:@"无法打开 Claude Code" body:error.localizedDescription]; return; }
        NSURL *launcher = [TBScopedDirectory(@"Claude", identifier) URLByAppendingPathComponent:@"打开 Claude Code.command"];
        NSString *script = [NSString stringWithFormat:@"#!/bin/sh\nexec %@\n", command];
        NSFileManager *files = NSFileManager.defaultManager;
        if (![script writeToURL:launcher atomically:YES encoding:NSUTF8StringEncoding error:&error] ||
            ![files setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:launcher.path error:&error] ||
            ![NSWorkspace.sharedWorkspace openURL:launcher]) {
            [self copyString:command];
            [self showNotice:@"已复制 Claude Code 启动命令" body:@"请在终端粘贴并运行。"];
        }
        return;
    }
    if (!self.editorWindow) {
        self.reconnectingID = identifier;
        self.reconnectingProvider = provider;
        [self openEditor:nil];
    }
}

- (void)openInChrome:(NSString *)address {
    NSURL *chrome = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.google.Chrome"];
    NSURL *url = [NSURL URLWithString:address];
    if (!chrome) {
        [self showNotice:@"找不到 Google Chrome" body:@"浏览器同步需要安装 Chrome。"];
        return;
    }
    [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:chrome
        configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
}

- (void)present:(NSAlert *)alert response:(void (^)(NSModalResponse))completion {
    NSWindow *window = self.settingsWindow.isVisible ? self.settingsWindow : NSApp.keyWindow;
    if (window && !window.attachedSheet) [alert beginSheetModalForWindow:window completionHandler:completion];
    else {
        NSModalResponse response = [alert runModal];
        if (completion) completion(response);
    }
}

- (void)showNotice:(NSString *)title body:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = message ?: @"可以稍后重试。";
    [alert addButtonWithTitle:@"好"];
    [self present:alert response:nil];
}

- (void)copyString:(NSString *)text {
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}

- (void)refreshAll:(id)sender {
    if (self.store.demo) { if (self.boardPanel.isVisible) [self updatePopover]; return; }
    for (NSDictionary *account in [self.store.accounts copy]) [self refreshAccount:account requestCursor:YES];
    if (self.boardPanel.isVisible) [self updatePopover];
}

- (void)refreshOne:(TBButton *)sender {
    [self refreshAccount:[self.store account:sender.payload] requestCursor:YES];
    if (self.boardPanel.isVisible) [self updatePopover];
}
- (void)menuRefresh:(NSMenuItem *)sender {
    [self refreshAccount:[self.store account:sender.representedObject] requestCursor:YES];
    if (self.boardPanel.isVisible) [self updatePopover];
}

- (void)checkImports:(NSTimer *)timer {
    if (self.store.demo) return;
    [self checkBrowserPairing];
    for (NSDictionary *account in [self.store.accounts copy]) {
        if (!TBUsesAntigravity(account) && [@[@"gemini", @"workbuddy", @"claude", @"cursor"] containsObject:account[@"provider"]])
            [self refreshAccount:account];
        [self checkReminders:account snapshot:[self.store snapshot:account[@"id"]]];
    }
}

- (void)refreshAccount:(NSDictionary *)account {
    [self refreshAccount:account requestCursor:NO];
}

- (void)refreshAccount:(NSDictionary *)account requestCursor:(BOOL)requestCursor {
    if (!account || self.store.demo) return;
    NSString *accountID = account[@"id"];
    if ([self.pending containsObject:accountID] || [self.loginPending containsObject:accountID]) return;
    NSDictionary *requestAccount = [account copy];
    TBStore *requestStore = self.store;
    BOOL isCursor = [account[@"provider"] isEqual:@"cursor"];
    // Reading Chrome's cached output must not block a refresh requested by the user.
    BOOL cursorImport = isCursor && !requestCursor;
    if (!cursorImport) [self.pending addObject:accountID];
    TBSourceCompletion completion = ^(NSDictionary *snapshot, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cursorImport) {
                if ([self.pending containsObject:accountID]) return;
            } else {
                [self.pending removeObject:accountID];
            }
            if (self.store != requestStore) return;
            NSMutableDictionary *current = [self.store account:accountID];
            if (!current) return;
            BOOL showingDetail = self.boardPanel.isVisible && [self.overviewAccountID isEqual:accountID];
            if (![TBText(requestAccount[@"connectionRevision"]) isEqualToString:TBText(current[@"connectionRevision"])]) {
                [self refreshAccount:current];
                if (!cursorImport && showingDetail) [self updatePopover];
                return;
            }
            NSDictionary *before = [self.store snapshot:accountID];
            NSString *previousError = self.store.errors[accountID];
            if (cursorImport && ([snapshot isEqual:before] || [snapshot[@"time"] doubleValue] < [before[@"time"] doubleValue])) return;
            BOOL changed = NO;
            NSError *resolvedError = error;
            if (snapshot && ![snapshot isEqual:before]) {
                NSError *saveIssue = nil;
                if ([self.store saveSnapshot:snapshot accountID:accountID error:&saveIssue]) {
                    if ([current[@"provider"] isEqual:@"chatgpt"]) [self rememberCodexProfile:snapshot account:current];
                    [self checkReminders:current snapshot:snapshot];
                    changed = YES;
                } else if (saveIssue) {
                    resolvedError = saveIssue;
                }
            }
            self.store.errors[accountID] = resolvedError.localizedDescription;
            if (![TBText(previousError) isEqual:TBText(self.store.errors[accountID])]) changed = YES;
            if (self.boardPanel.isVisible && (changed || (!cursorImport && showingDetail))) [self updatePopover];
            if (changed && self.settingsWindow.isVisible && !self.settingsWindow.attachedSheet && !self.showPreferences) [self rebuildSettings];
        });
    };
    if (isCursor && requestCursor) TBRefreshCursor(requestAccount, completion);
    else TBFetchAccount(requestAccount, completion);
}

- (void)rememberCodexProfile:(NSDictionary *)snapshot account:(NSMutableDictionary *)account {
    NSDictionary *fields = @{@"identity":@"identity", @"userID":@"userID", @"workspaceID":@"workspaceID",
                             @"workspaceName":@"workspaceName", @"plan":@"detectedPlan", @"accountType":@"type"};
    BOOL changed = ![account[@"authenticated"] boolValue];
    account[@"authenticated"] = @YES;
    for (NSString *source in fields) {
        NSString *value = TBText(snapshot[source]);
        NSString *key = fields[source];
        if (value.length && ![value isEqual:account[key]]) {
            account[key] = value;
            changed = YES;
        }
    }
    if (changed) [self.store save:nil];
}

- (void)checkReminders:(NSDictionary *)account snapshot:(NSDictionary *)snapshot {
    if (![self.store.preferences[@"notify"] boolValue]) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval freshness = MAX(30., [self.store.preferences[@"refreshMinutes"] doubleValue] * 2) * 60;
    NSString *identifier = account[@"id"];
    NSString *today = [DayFormat() stringFromDate:NSDate.date];
    if (now - [snapshot[@"time"] doubleValue] <= freshness) {
        double limit = [self.store.preferences[@"lowPercent"] doubleValue];
        for (NSDictionary *window in TBArray(snapshot[@"windows"])) {
            double reset = [window[@"resetsAt"] doubleValue];
            if (reset > 0 && reset <= now) continue;
            if ([window[@"remaining"] doubleValue] >= limit) continue;
            NSString *key = [NSString stringWithFormat:@"%@/usage/%@/%@", identifier, window[@"label"], reset > 0 ? window[@"resetsAt"] : today];
            NSString *body = [NSString stringWithFormat:@"%@额度仅剩 %@。", window[@"label"], Percent(window[@"remaining"])];
            [self notifyOnce:key title:TBDisplayName(account) body:body];
        }
        NSNumber *threshold = TBNumber(account[@"lowBalance"]);
        for (NSDictionary *amount in TBArray(snapshot[@"amounts"])) {
            if (!threshold || ![amount[@"unit"] isEqual:account[@"currency"]] || ![amount[@"label"] isEqual:@"总余额"]) continue;
            if ([TBNumber(amount[@"value"]) doubleValue] < threshold.doubleValue)
                [self notifyOnce:[NSString stringWithFormat:@"%@/balance/%@", identifier, today]
                           title:TBDisplayName(account) body:[@"余额低于提醒阈值，当前 " stringByAppendingString:TBFormatAmount(amount)]];
        }
    }
    NSString *renewal = TBText(account[@"renewal"]);
    if (!renewal.length) renewal = TBText(snapshot[@"expiration"]);
    NSDate *date = [DayFormat() dateFromString:renewal];
    if (date) {
        NSInteger days = [NSCalendar.currentCalendar components:NSCalendarUnitDay
              fromDate:[NSCalendar.currentCalendar startOfDayForDate:NSDate.date] toDate:date options:0].day;
        if (days >= 0 && days <= [self.store.preferences[@"renewalDays"] integerValue])
            [self notifyOnce:[NSString stringWithFormat:@"%@/renewal/%@", identifier, renewal]
                       title:TBDisplayName(account) body:TBRenewalText(account, snapshot, YES)];
    }
}

- (void)notifyOnce:(NSString *)key title:(NSString *)title body:(NSString *)body {
    if ([self.notificationsThisSession containsObject:key]) return;
    NSURL *recordFile = [TBDataDirectory() URLByAppendingPathComponent:@"notifications.json"];
    NSMutableDictionary *record = [TBReadJSON(recordFile) mutableCopy];
    if (record[key]) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    [self.notificationsThisSession addObject:key];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = title;
    content.body = body;
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:key content:content trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:^(NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{ [self.notificationsThisSession removeObject:key]; });
        else dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableDictionary *latest = [TBReadJSON(recordFile) mutableCopy];
            for (NSString *obsolete in [latest.allKeys copy])
                if (now - [latest[obsolete] doubleValue] > 45 * 86400) [latest removeObjectForKey:obsolete];
            latest[key] = @(now);
            TBWriteJSON(latest, recordFile, nil);
        });
    }];
}

- (void)switchToDemo:(BOOL)demo {
    if (self.editorWindow || self.settingsWindow.attachedSheet || self.loginPending.count) return;
    self.store = [[TBStore alloc] initWithDemo:demo];
    self.overviewAccountID = nil;
    self.showPreferences = NO;
    [self setRefreshTimer];
    [self rebuildSettings];
    if (self.boardPanel.isVisible) [self updatePopover];
    [self refreshAll:nil];
}

- (void)enterDemo:(id)sender { [self switchToDemo:YES]; }
- (void)exitDemo:(id)sender { [self switchToDemo:NO]; }

static BOOL Capture(NSView *view, NSURL *url) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds
                                                  styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = view;
    [window setFrameOrigin:NSMakePoint(-9000, -9000)];
    [window orderBack:nil];
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    NSRect rect = view.bounds;
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
        pixelsWide:rect.size.width * 2 pixelsHigh:rect.size.height * 2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    bitmap.size = rect.size;
    [view cacheDisplayInRect:rect toBitmapImageRep:bitmap];
    NSData *image = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [window orderOut:nil];
    return [image writeToURL:url atomically:YES];
}

- (BOOL)captureDemoTo:(NSURL *)directory {
    if (![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]) return NO;
    NSAppearance *original = NSApp.appearance;
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    BOOL overview = Capture(BoardSurface([self boardView]), [directory URLByAppendingPathComponent:@"overview.png"]);
    BOOL settings = Capture([self settingsView], [directory URLByAppendingPathComponent:@"accounts.png"]);
    self.overviewAccountID = self.store.accounts[2][@"id"];
    BOOL detail = Capture(BoardSurface([self detailView]), [directory URLByAppendingPathComponent:@"detail.png"]);
    self.showPreferences = YES;
    BOOL preferences = Capture([self settingsView], [directory URLByAppendingPathComponent:@"preferences.png"]);
    self.showPreferences = NO;
    self.editingID = self.store.accounts.firstObject[@"id"];
    self.editingProvider = @"chatgpt";
    BOOL editor = Capture([self editorView:self.store.accounts.firstObject], [directory URLByAppendingPathComponent:@"edit.png"]);
    self.editingID = nil;
    BOOL login = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-chatgpt.png"]);
    self.editingProvider = @"gemini";
    NSMutableDictionary *googleAccount = [self.store.accounts[2] mutableCopy];
    googleAccount[@"identity"] = @"alex@example.com";
    googleAccount[@"usageSource"] = @"antigravity";
    NSView *googleEditor = [self editorView:googleAccount];
    self.googleUsageAccess.hidden = NO;
    BOOL antigravity = Capture(googleEditor, [directory URLByAppendingPathComponent:@"edit-antigravity.png"]);
    BOOL gemini = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-gemini.png"]);
    BOOL extension = Capture([self browserExtensionGuideView], [directory URLByAppendingPathComponent:@"install-extension.png"]);
    self.editingProvider = @"claude";
    BOOL claude = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-claude.png"]);
    self.editingProvider = @"workbuddy";
    BOOL workbuddy = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-workbuddy.png"]);
    self.editingProvider = @"deepseek";
    BOOL deepseek = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-deepseek.png"]);
    self.editingProvider = @"cursor";
    BOOL cursor = Capture([self editorView:nil], [directory URLByAppendingPathComponent:@"add-cursor.png"]);

    TBStore *sample = self.store;
    self.store = [[TBStore alloc] initWithDemo:YES];
    [self.store.accounts removeAllObjects];
    BOOL empty = Capture([self settingsView], [directory URLByAppendingPathComponent:@"empty-settings.png"]);
    self.store = sample;

    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = Capture(BoardSurface([self boardView]), [directory URLByAppendingPathComponent:@"overview-dark.png"]);
    NSApp.appearance = original;
    return overview && settings && detail && preferences && editor && login && antigravity && gemini && extension && claude &&
        workbuddy && deepseek && cursor && empty && dark;
}

@end
