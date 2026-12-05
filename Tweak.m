#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "RuntimeHook.h"
#import "TopInsetMath.h"
#include <stdlib.h>

static const NSInteger WCDFauxGlassTag = 0x57434447; // 'WCDG'

static inline BOOL WCDIsBelowIOS26(void) {
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26;
}

// Visual switches
static IMP WCDOriginalLiquidGlassEnabled;
static IMP WCDOriginalLiquidGlassStateEnabled;
static IMP WCDOriginalCustomTabBarEnabled;
static IMP WCDOriginalLargeNavigationItem;
static IMP WCDOriginalFTSDuoNewStyleEnabled;
static IMP WCDOriginalUsesContactListSearchBarStyle;

// Navigation bar soft-edge backdrop (iOS < 26)
static Class WCDSoftEdgeViewClass;
static SEL WCDBackdropLayerSelector;
static IMP WCDOriginalSoftEdgeInit;
static IMP WCDOriginalSoftEdgeLayout;
static IMP WCDOriginalSoftEdgeRefresh;

// Article bottom glass view (iOS < 26)
static Class WCDBizGlassViewClass;
static SEL WCDBizGlassEffectViewSelector;
static IMP WCDOriginalBizGlassInit;
static IMP WCDOriginalBizGlassLayout;
static IMP WCDOriginalBizGlassSetFrame;

// Glass surfaces & navigation bar items
static Class WCDFallbackContainerClass;
static SEL WCDContentViewsSelector;
static IMP WCDOriginalFallbackLayout;
static IMP WCDOriginalGlassFactory;

static Class WCDBarItemCustomViewClass;
static IMP WCDOriginalBarItemLayout;
static IMP WCDOriginalBarItemDidMove;
static IMP WCDOriginalBarItemIntrinsicSize;
static IMP WCDOriginalBarItemSizeThatFits;

static Class WCDRightTopMenuBtnClass;
static IMP WCDOriginalRightTopMenuLayout;
static IMP WCDOriginalRightTopMenuDidMove;

static Class WCDTabBarClass;
static IMP WCDOriginalTabBarLayout;
static IMP WCDOriginalTabBarSetSelectedItem;
static const NSInteger WCDTabSelectedPillTag = 0x57435450; // 'WCTP'
static const NSInteger WCDTabBottomScrimTag = 0x57435453; // 'WCTS'
static const NSInteger WCDTabTintOverlayTag = 0x57435454; // 'WCTT'

// Third-party chat input button layout
static Class WCDInputToolViewBarClass;
static Class WCDInputToolViewClass;
static Class WCDDictationIconClass;
static IMP WCDOriginalInputToolBarLayout;
static IMP WCDOriginalNativeGlassLayout;
static IMP WCDOriginalInputToolBarAddSubview;
static IMP WCDOriginalUIButtonSetFrame;
static IMP WCDOriginalDictationSetFrame;
static IMP WCDOriginalLayoutDictationIcon;
static __thread BOOL WCDAdjustingInputButtons;

// Search bar layout
static Class WCDSearchBarClass;
static IMP WCDOriginalSearchBarLayout;
static IMP WCDOriginalAddFriendUpdateSearchBar;
static IMP WCDOriginalWebSearchBarLayout;
static IMP WCDOriginalWebSearchCapsuleEnabled;
static IMP WCDOriginalLegacySearchBarLayout;
static IMP WCDOriginalSearchScreenLayout;
static IMP WCDOriginalSearchLeftItem;
static IMP WCDOriginalBrandSearchHeader;
static IMP WCDOriginalSearchBackdropProgress;
static IMP WCDOriginalAddFriendNavigationColor;
static IMP WCDOriginalAddFriendListColor;
static IMP WCDOriginalNavBarLayout;
static IMP WCDOriginalSetRightBarButtonItems;
static IMP WCDOriginalSetRightBarButtonItem;
static IMP WCDOriginalMMUIVCLayout;
static IMP WCDOriginalTableViewLayout;


static IMP WCDOriginalContactsImportCellLayout;
static IMP WCDOriginalAddFriendSyncBackground;
static IMP WCDOriginalSidebarPush;
static IMP WCDOriginalSidebarSnapshot;
static IMP WCDOriginalMiniTaskPush;
static IMP WCDOriginalMiniTaskSnapshot;
typedef struct {
    __unsafe_unretained UIImage *page;
    CGRect navigationRect;
    CGRect tabBarRect;
} WCDSidebarCapture;
static __thread WCDSidebarCapture *WCDCurrentSidebarCapture;

// Table cell -text forwarding shim
static IMP WCDOriginalUIViewForwardingTarget;

// Top safe-area layout (iOS < 26)
static Class WCDUiUtil;
static BOOL WCDHasMainWindow;
static __thread void *WCDPageContext;
static __thread BOOL WCDMeasuringStatus;
static IMP WCDOriginalStatus, WCDOriginalContent, WCDOriginalSafeTop;
static IMP WCDOriginalTranslucent, WCDOriginalPageStatus;

#pragma mark - Glass Surface

@interface WCDFauxGlassView : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlay;
@property (nonatomic, strong) CAShapeLayer *borderLayer;
@property (nonatomic, assign) CGFloat glassCornerRadius;
@property (nonatomic, assign) BOOL usesNativeGlassEffect;
- (void)updateGlassAppearance;
@end

@implementation WCDFauxGlassView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = WCDFauxGlassTag;
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        UIVisualEffect *effect = nil;
        if (!WCDIsBelowIOS26()) {
            Class nativeGlassCls = NSClassFromString(@"UIGlassEffect");
            if (nativeGlassCls) {
                SEL factory = sel_registerName("effectWithStyle:");
                id nativeGlass = [nativeGlassCls respondsToSelector:factory]
                    ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(nativeGlassCls, factory, 0)
                    : nil;
                if ([nativeGlass isKindOfClass:UIVisualEffect.class]) {
                    effect = (UIVisualEffect *)nativeGlass;
                    _usesNativeGlassEffect = YES;
                }
            }
        }
        if (!effect) {
            effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
        }

        _blurView = [[UIVisualEffectView alloc] initWithEffect:effect];
        _blurView.userInteractionEnabled = NO;
        _blurView.clipsToBounds = YES;
        _blurView.layer.cornerCurve = kCACornerCurveContinuous;
        [self addSubview:_blurView];

        if (!_usesNativeGlassEffect) {
            _tintOverlay = [[UIView alloc] initWithFrame:CGRectZero];
            _tintOverlay.userInteractionEnabled = NO;
            _tintOverlay.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                    return [UIColor colorWithWhite:0.18 alpha:0.34];
                }
                return [UIColor colorWithWhite:1.0 alpha:0.46];
            }];
            [_blurView.contentView addSubview:_tintOverlay];

            _borderLayer = [CAShapeLayer layer];
            _borderLayer.fillColor = UIColor.clearColor.CGColor;
            [self.layer addSublayer:_borderLayer];
        }

        [self updateGlassAppearance];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (CGRectIsEmpty(bounds)) return;

    CGFloat radius = self.glassCornerRadius > 0.0
        ? MIN(self.glassCornerRadius, MIN(bounds.size.width, bounds.size.height) * 0.5)
        : MIN(bounds.size.width, bounds.size.height) * 0.5;

    _blurView.frame = bounds;
    if (_blurView.layer.cornerRadius != radius) {
        _blurView.layer.cornerRadius = radius;
        if (_usesNativeGlassEffect) {
            Class radiusClass = NSClassFromString(@"UICornerRadius");
            Class configurationClass = NSClassFromString(@"UICornerConfiguration");
            SEL makeRadius = sel_registerName("fixedRadius:");
            SEL makeConfiguration = sel_registerName("configurationWithRadius:");
            SEL setConfiguration = sel_registerName("setCornerConfiguration:");
            if ([radiusClass respondsToSelector:makeRadius] &&
                [configurationClass respondsToSelector:makeConfiguration] &&
                [_blurView respondsToSelector:setConfiguration]) {
                id fixed = ((id (*)(id, SEL, CGFloat))objc_msgSend)(radiusClass, makeRadius, radius);
                id configuration = ((id (*)(id, SEL, id))objc_msgSend)(configurationClass, makeConfiguration, fixed);
                if (configuration) ((void (*)(id, SEL, id))objc_msgSend)(_blurView, setConfiguration, configuration);
            }
        }
    }

    if (!_usesNativeGlassEffect) {
        _tintOverlay.frame = _blurView.bounds;

        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.25, 0.25)
                                                        cornerRadius:radius];
        _borderLayer.frame = bounds;
        _borderLayer.path = path.CGPath;
        _borderLayer.lineWidth = 1.0 / MAX(UIScreen.mainScreen.scale, 2.0);

        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius].CGPath;
    }
    [self updateGlassAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateGlassAppearance];
}

- (void)updateGlassAppearance {
    if (_usesNativeGlassEffect) return;
    BOOL isDark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    _borderLayer.strokeColor = isDark
        ? [UIColor colorWithWhite:1.0 alpha:0.20].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.82].CGColor;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = isDark ? 0.28f : 0.08f;
    self.layer.shadowRadius = 7.0;
    self.layer.shadowOffset = CGSizeMake(0.0, 2.0);
}

@end

static BOOL WCDContainsVisualEffectView(UIView *view, int depth) {
    if (!view || depth > 3 || view.hidden || view.alpha < 0.01) return NO;
    if ([view isKindOfClass:WCDFauxGlassView.class]) return YES;
    if ([view isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)view).effect) return YES;
    for (UIView *sub in view.subviews) {
        if (WCDContainsVisualEffectView(sub, depth + 1)) return YES;
    }
    return NO;
}

static WCDFauxGlassView *WCDOwnedGlass(UIView *host) {
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:WCDFauxGlassView.class] && child.tag == WCDFauxGlassTag) {
            return (WCDFauxGlassView *)child;
        }
    }
    return nil;
}

static WCDFauxGlassView *WCDAttachFauxGlassImpl(UIView *host, CGRect targetFrame, CGFloat cornerRadius, BOOL forceAttach) {
    if (!host || CGRectIsEmpty(targetFrame)) return nil;
    WCDFauxGlassView *glass = WCDOwnedGlass(host);
    if (!glass) {
        if (!forceAttach && WCDContainsVisualEffectView(host, 0)) return nil;
        glass = [[WCDFauxGlassView alloc] initWithFrame:targetFrame];
        [host insertSubview:glass atIndex:0];
    }
    if (glass.hidden) glass.hidden = NO;
    if (glass.alpha != 1.0) glass.alpha = 1.0;
    if (glass.glassCornerRadius != cornerRadius) {
        glass.glassCornerRadius = cornerRadius;
        [glass setNeedsLayout];
    }
    if (!CGRectEqualToRect(glass.frame, targetFrame)) {
        glass.frame = targetFrame;
    }
    if (host.subviews.firstObject != glass) {
        [host sendSubviewToBack:glass];
    }
    return glass;
}

static WCDFauxGlassView *WCDAttachFauxGlass(UIView *host, CGRect targetFrame, CGFloat cornerRadius) {
    return WCDAttachFauxGlassImpl(host, targetFrame, cornerRadius, NO);
}

#pragma mark - Visual Switches

static BOOL WCDHookReturnYES(id self, SEL selector) {
    return YES;
}

static BOOL WCDHookUsesContactListSearchBarStyle(id self, SEL selector) {
    if (WCDOriginalUsesContactListSearchBarStyle &&
        ((BOOL (*)(id, SEL))WCDOriginalUsesContactListSearchBarStyle)(self, selector)) {
        return YES;
    }
    SEL sbSel = sel_registerName("searchBar");
    if ([self respondsToSelector:sbSel]) {
        id sb = ((id (*)(id, SEL))objc_msgSend)(self, sbSel);
        if (sb) {
            SEL voiceSel = sel_registerName("voiceEntryStyle");
            if ([sb respondsToSelector:voiceSel]) {
                NSInteger voiceStyle = ((NSInteger (*)(id, SEL))objc_msgSend)(sb, voiceSel);
                if (voiceStyle != 0) return NO;
            }
        }
    }
    return YES;
}

#pragma mark - Navigation Bar Soft-Edge Fix (iOS < 26)

static void WCDDisableBrokenBackdrop(UIView *view) {
    if (!view || !WCDBackdropLayerSelector || ![view respondsToSelector:WCDBackdropLayerSelector]) return;
    id layerObj = ((id (*)(id, SEL))objc_msgSend)(view, WCDBackdropLayerSelector);
    if (![layerObj isKindOfClass:CALayer.class]) return;
    CALayer *backdrop = (CALayer *)layerObj;
    if (!backdrop.hidden) backdrop.hidden = YES;
    if (backdrop.opacity != 0.0f) backdrop.opacity = 0.0f;
    if (backdrop.filters.count > 0) backdrop.filters = nil;
}

static id WCDHookSoftEdgeInitWithFrame(id self, SEL selector, CGRect frame) {
    id instance = ((id (*)(id, SEL, CGRect))WCDOriginalSoftEdgeInit)(self, selector, frame);
    if (instance) WCDDisableBrokenBackdrop(instance);
    return instance;
}

static void WCDHookSoftEdgeLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSoftEdgeLayout)(self, selector);
    WCDDisableBrokenBackdrop(self);
}

static void WCDHookSoftEdgeRefreshBlur(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSoftEdgeRefresh)(self, selector);
    WCDDisableBrokenBackdrop(self);
}

#pragma mark - Article Bottom Glass Fix (iOS < 26)

static void WCDHideBizGlassView(UIView *view) {
    if (!view) return;
    if (!view.hidden) view.hidden = YES;
    if (view.alpha != 0.0) view.alpha = 0.0;
    if (WCDBizGlassEffectViewSelector && [view respondsToSelector:WCDBizGlassEffectViewSelector]) {
        id ev = ((id (*)(id, SEL))objc_msgSend)(view, WCDBizGlassEffectViewSelector);
        if ([ev isKindOfClass:UIView.class]) {
            UIView *effectView = (UIView *)ev;
            if (!effectView.hidden) effectView.hidden = YES;
            if (effectView.alpha != 0.0) effectView.alpha = 0.0;
        }
    }
}

static id WCDHookBizGlassInit(id self, SEL selector) {
    id instance = ((id (*)(id, SEL))WCDOriginalBizGlassInit)(self, selector);
    if (instance) WCDHideBizGlassView(instance);
    return instance;
}

static void WCDHookBizGlassLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBizGlassLayout)(self, selector);
    WCDHideBizGlassView(self);
}

static void WCDHookBizGlassSetFrame(id self, SEL selector, CGRect frame) {
    ((void (*)(id, SEL, CGRect))WCDOriginalBizGlassSetFrame)(self, selector, frame);
    WCDHideBizGlassView(self);
}

#pragma mark - Glass Containers & Navigation Bar Items

static void WCDEnhanceFallbackContainer(UIView *container) {
    if (!container || !WCDContentViewsSelector || ![container respondsToSelector:WCDContentViewsSelector]) return;
    id viewsObj = ((id (*)(id, SEL))objc_msgSend)(container, WCDContentViewsSelector);
    if (![viewsObj isKindOfClass:NSArray.class]) return;
    for (id item in (NSArray *)viewsObj) {
        if (![item isKindOfClass:UIView.class]) continue;
        UIView *itemView = (UIView *)item;
        CGRect bounds = itemView.bounds;
        if (itemView.hidden || itemView.alpha < 0.01 || bounds.size.width < 28.0 || bounds.size.height < 28.0) continue;
        itemView.clipsToBounds = NO;
        CGFloat radius = itemView.layer.cornerRadius > 0.0
            ? itemView.layer.cornerRadius
            : MIN(bounds.size.width, bounds.size.height) * 0.5;
        WCDAttachFauxGlass(itemView, bounds, radius);
    }
}

static void WCDAdjustThirdPartyInputButtons(UIView *inputBar);

static void WCDHookFallbackLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalFallbackLayout)(self, selector);
    WCDEnhanceFallbackContainer(self);
    UIView *sv = [(UIView *)self superview];
    if (sv && WCDInputToolViewBarClass && [sv isKindOfClass:WCDInputToolViewBarClass]) {
        WCDAdjustThirdPartyInputButtons(sv);
    }
}

static UIView *WCDHookGlassEffectFactory(id self, SEL selector, UIView *contentView,
                                         NSUInteger style, CGFloat cornerRadius,
                                         UIColor *tintColor, BOOL interactive) {
    UIView *result = ((UIView *(*)(id, SEL, UIView *, NSUInteger, CGFloat, UIColor *, BOOL))WCDOriginalGlassFactory)(
        self, selector, contentView, style, cornerRadius, tintColor, interactive);
    if (contentView) {
        NSString *cCls = NSStringFromClass(contentView.class);
        if ([cCls containsString:@"TitleView"] || [cCls containsString:@"BadgeView"]) {
            return result;
        }
    }
    if ([result isKindOfClass:UIView.class] && !WCDContainsVisualEffectView(result, 0)) {
        CGRect b = result.bounds;
        WCDFauxGlassView *glass = [[WCDFauxGlassView alloc] initWithFrame:b];
        glass.glassCornerRadius = cornerRadius;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [result insertSubview:glass atIndex:0];
    }
    return result;
}

static UINavigationBar *WCDContainingNavBar(UIView *view) {
    UIView *cur = view.superview;
    int depth = 0;
    while (cur && depth < 16) {
        if ([cur isKindOfClass:UINavigationBar.class]) return (UINavigationBar *)cur;
        cur = cur.superview;
        depth++;
    }
    return nil;
}

static UIViewController *WCDTopVCForNavBar(UINavigationBar *navBar) {
    if (!navBar) return nil;
    id delegate = navBar.delegate;
    if ([delegate isKindOfClass:UINavigationController.class]) {
        return [(UINavigationController *)delegate topViewController];
    }
    return nil;
}

static BOOL WCDIsRootMainTabNavBar(UINavigationBar *navBar) {
    if (!navBar) return NO;
    id delegate = navBar.delegate;
    if (![delegate isKindOfClass:UINavigationController.class]) return NO;
    UINavigationController *nav = (UINavigationController *)delegate;
    return (nav.viewControllers.count == 1 && nav.tabBarController != nil);
}

static NSInteger WCDCountRealBarButtonItems(NSArray<UIBarButtonItem *> *items) {
    NSInteger count = 0;
    for (UIBarButtonItem *item in items) {
        if (!item) continue;
        if (item.customView) {
            UIView *cv = item.customView;
            if (!cv.hidden && cv.alpha >= 0.01) count++;
        } else if (item.image || item.title.length > 0) {
            count++;
        }
    }
    return count;
}

static BOOL WCDNavBarHasWideRightNativePillWalk(UIView *view, UINavigationBar *navBar, CGRect itemInNav, int depth) {
    if (!view || depth > 6 || view.hidden || view.alpha < 0.01) return NO;
    if (view.tag == WCDFauxGlassTag || [view isKindOfClass:WCDFauxGlassView.class]) return NO;
    BOOL isGlassLayer = ([view isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)view).effect != nil) ||
                        [NSStringFromClass(view.class) containsString:@"WCGlassEffectView"];
    if (isGlassLayer) {
        CGRect r = [view convertRect:view.bounds toView:navBar];
        // Strictly match a multi-icon shared pill (width 68..155pt), NEVER full-width navBar background (~390pt)
        if (r.size.width >= 68.0 && r.size.width <= 155.0 &&
            r.size.height >= 28.0 && r.size.height <= 56.0 &&
            CGRectGetMidX(r) > navBar.bounds.size.width * 0.55) {
            CGRect inter = CGRectIntersection(r, itemInNav);
            if (!CGRectIsNull(inter) && inter.size.width >= 10.0 && inter.size.height >= 10.0) {
                return YES;
            }
        }
    }
    for (UIView *sub in view.subviews) {
        if (WCDNavBarHasWideRightNativePillWalk(sub, navBar, itemInNav, depth + 1)) return YES;
    }
    return NO;
}

static BOOL WCDIsInScrolledMultiButtonGroup(UIView *barItem) {
    UINavigationBar *navBar = WCDContainingNavBar(barItem);
    if (!navBar || navBar.bounds.size.width < 200.0) return NO;
    CGRect itemInNav = [barItem convertRect:barItem.bounds toView:navBar];
    if (CGRectIsEmpty(itemInNav)) return NO;
    if (CGRectGetMidX(itemInNav) <= navBar.bounds.size.width * 0.55) return NO;

    UIViewController *topVC = WCDTopVCForNavBar(navBar);
    if (topVC) {
        NSArray<UIBarButtonItem *> *rightItems = topVC.navigationItem.rightBarButtonItems;
        if (WCDCountRealBarButtonItems(rightItems) >= 2) {
            return YES;
        }
    }
    if (WCDNavBarHasWideRightNativePillWalk(navBar, navBar, itemInNav, 0)) {
        return YES;
    }
    return NO;
}

static BOOL WCDIsInsideNavigationButtonBar(UIView *view) {
    if (!view || !view.superview) return NO;
    if (WCDRightTopMenuBtnClass && [view isKindOfClass:WCDRightTopMenuBtnClass]) return YES;
    NSString *selfCls = NSStringFromClass(view.class);
    if ([selfCls containsString:@"TitleView"] || [selfCls containsString:@"TitleControl"]) return NO;
    BOOL inButtonBar = NO;
    BOOL inNavBar = NO;
    UIView *cur = view.superview;
    int depth = 0;
    while (cur && depth < 14) {
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"TitleControl"] ||
            [cls containsString:@"TitleView"] ||
            [cls containsString:@"SearchBar"]) return NO;
        if ([cls isEqualToString:@"_UIButtonBarStackView"] ||
            [cls containsString:@"ButtonBar"] ||
            [cls containsString:@"BarButton"] ||
            [cls containsString:@"NavigationBarContent"]) {
            inButtonBar = YES;
        }
        if ([cur isKindOfClass:UINavigationBar.class]) {
            inNavBar = YES;
            break;
        }
        cur = cur.superview;
        depth++;
    }
    return inNavBar && (inButtonBar || !WCDIsBelowIOS26());
}

static BOOL WCDNavItemHasTextTitle(UIView *view) {
    if ([view isKindOfClass:UIButton.class]) {
        NSString *title = [(UIButton *)view titleForState:UIControlStateNormal];
        if (title.length > 0) return YES;
    }
    SEL btnSel = sel_registerName("barButton");
    if ([view respondsToSelector:btnSel]) {
        id btn = ((id (*)(id, SEL))objc_msgSend)(view, btnSel);
        if ([btn isKindOfClass:UIButton.class]) {
            NSString *title = [(UIButton *)btn titleForState:UIControlStateNormal];
            if (title.length > 0) return YES;
        }
    }
    return NO;
}

static BOOL WCDNavItemHasBadge(UIView *view, int depth) {
    if (!view || depth > 3 || view.hidden || view.alpha < 0.01) return NO;
    if (depth > 0) {
        NSString *cls = NSStringFromClass(view.class);
        if ([cls containsString:@"Badge"] || [cls containsString:@"Unread"]) {
            if (view.bounds.size.width >= 12.0 && view.bounds.size.height >= 12.0) return YES;
        }
        if ([view isKindOfClass:UILabel.class]) {
            NSString *txt = [(UILabel *)view text];
            if (txt.length > 0) return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (sub.tag == WCDFauxGlassTag) continue;
        if (WCDNavItemHasBadge(sub, depth + 1)) return YES;
    }
    return NO;
}

static CGSize WCDPadNavButtonSize(UIView *view, CGSize orig) {
    if (!WCDIsInsideNavigationButtonBar(view)) return orig;
    NSString *cls = NSStringFromClass(view.class);
    if ([cls containsString:@"TitleView"]) return orig;
    if (orig.width < 8.0 || orig.height < 12.0 || orig.width > 120.0) return orig;
    if (!WCDNavItemHasTextTitle(view) && !WCDNavItemHasBadge(view, 0) && orig.width <= 44.0) {
        return CGSizeMake(36.0, 36.0);
    }
    CGFloat w = MAX(36.0, orig.width + 12.0);
    return CGSizeMake(w, 36.0);
}

static CGSize WCDHookBarItemIntrinsicContentSize(id self, SEL selector) {
    CGSize orig = ((CGSize (*)(id, SEL))WCDOriginalBarItemIntrinsicSize)(self, selector);
    return WCDPadNavButtonSize(self, orig);
}

static CGSize WCDHookBarItemSizeThatFits(id self, SEL selector, CGSize size) {
    CGSize orig = ((CGSize (*)(id, SEL, CGSize))WCDOriginalBarItemSizeThatFits)(self, selector, size);
    return WCDPadNavButtonSize(self, orig);
}

static void WCDRemoveOwnedGlassRecursive(UIView *view, int depth) {
    if (!view || depth > 5) return;
    WCDFauxGlassView *oldGlass = WCDOwnedGlass(view);
    if (oldGlass) {
        [oldGlass removeFromSuperview];
    }
    for (UIView *sub in view.subviews) {
        WCDRemoveOwnedGlassRecursive(sub, depth + 1);
    }
}

static BOOL WCDDescendantHasOwnedGlass(UIView *view, int depth) {
    if (!view || depth > 4) return NO;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:WCDFauxGlassView.class] && sub.tag == WCDFauxGlassTag) return YES;
        if (WCDDescendantHasOwnedGlass(sub, depth + 1)) return YES;
    }
    return NO;
}

static void WCDEnhanceBarItemView(UIView *barItem) {
    if (!barItem) return;
    if (barItem.hidden || barItem.alpha < 0.01 ||
        !WCDIsInsideNavigationButtonBar(barItem) ||
        WCDIsInScrolledMultiButtonGroup(barItem)) {
        WCDFauxGlassView *oldGlass = WCDOwnedGlass(barItem);
        if (oldGlass) [oldGlass removeFromSuperview];
        return;
    }
    for (UIView *anc = barItem.superview; anc && ![anc isKindOfClass:UINavigationBar.class]; anc = anc.superview) {
        if (WCDOwnedGlass(anc)) {
            WCDFauxGlassView *oldGlass = WCDOwnedGlass(barItem);
            if (oldGlass) [oldGlass removeFromSuperview];
            return;
        }
    }

    CGRect bounds = barItem.bounds;
    if (bounds.size.width < 8.0 || bounds.size.height < 12.0 || bounds.size.width > 140.0) return;

    barItem.clipsToBounds = NO;
    if (barItem.superview && ![barItem.superview isKindOfClass:UINavigationBar.class]) {
        barItem.superview.clipsToBounds = NO;
    }

    UINavigationBar *navBar = WCDContainingNavBar(barItem);
    BOOL forceAttach = (WCDRightTopMenuBtnClass && [barItem isKindOfClass:WCDRightTopMenuBtnClass]) ||
                       WCDIsRootMainTabNavBar(navBar);

    BOOL hasText = WCDNavItemHasTextTitle(barItem);
    BOOL hasBadge = WCDNavItemHasBadge(barItem, 0);
    if (!hasText && !hasBadge && bounds.size.width <= 54.0) {
        CGFloat side = 36.0;
        CGRect pillFrame = CGRectMake(floor((bounds.size.width - side) * 0.5),
                                      floor((bounds.size.height - side) * 0.5),
                                      side, side);
        WCDAttachFauxGlassImpl(barItem, pillFrame, side * 0.5, forceAttach);
        for (UIView *sub in barItem.subviews) {
            if (sub.tag == WCDFauxGlassTag || sub.hidden) continue;
            NSString *sCls = NSStringFromClass(sub.class);
            if ([sCls containsString:@"Badge"] || [sCls containsString:@"RedDot"]) continue;
            CGRect sf = sub.frame;
            if (sf.size.width < 14.0 && sf.size.height < 14.0) continue;
            if (sf.size.width > 0 && sf.size.height > 0 &&
                (sf.size.width < bounds.size.width - 1.0 || sf.size.height < bounds.size.height - 1.0)) {
                sf.origin.x = floor((bounds.size.width - sf.size.width) * 0.5);
                sf.origin.y = floor((bounds.size.height - sf.size.height) * 0.5);
                if (!CGRectEqualToRect(sub.frame, sf)) sub.frame = sf;
            }
        }
    } else if (bounds.size.width >= 35.0 && bounds.size.height >= 35.0) {
        CGFloat pillH = MIN(bounds.size.height, 36.0);
        CGRect pillFrame = CGRectMake(0.0, floor((bounds.size.height - pillH) * 0.5), bounds.size.width, pillH);
        WCDAttachFauxGlassImpl(barItem, pillFrame, pillH * 0.5, forceAttach);
        if (!hasBadge) {
            for (UIView *sub in barItem.subviews) {
                if (sub.tag == WCDFauxGlassTag || sub.hidden) continue;
                NSString *sCls = NSStringFromClass(sub.class);
                if ([sCls containsString:@"Badge"] || [sCls containsString:@"RedDot"]) continue;
                CGRect sf = sub.frame;
                if (sf.size.width < 14.0 && sf.size.height < 14.0) continue;
                if (sf.size.width > 0 && sf.size.height > 0 &&
                    (sf.size.width < bounds.size.width - 1.0 || sf.size.height < bounds.size.height - 1.0)) {
                    sf.origin.x = floor((bounds.size.width - sf.size.width) * 0.5);
                    sf.origin.y = floor((bounds.size.height - sf.size.height) * 0.5);
                    if (!CGRectEqualToRect(sub.frame, sf)) sub.frame = sf;
                }
            }
        }
    } else {
        CGFloat pillH = 36.0;
        CGFloat pillW = (bounds.size.width <= 28.0 && !hasBadge) ? 36.0 : (bounds.size.width + 16.0);
        CGRect pillFrame = CGRectMake(floor((bounds.size.width - pillW) * 0.5),
                                      floor((bounds.size.height - pillH) * 0.5),
                                      pillW, pillH);
        WCDAttachFauxGlassImpl(barItem, pillFrame, pillH * 0.5, forceAttach);
    }
}

static BOOL WCDViewContainsIconImage(UIView *view, int depth) {
    if (!view || depth > 3 || view.hidden || view.alpha < 0.01) return NO;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image != nil) return YES;
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)view;
        if (b.currentImage || b.configuration.image) return YES;
    }
    for (UIView *sub in view.subviews) {
        if (sub.tag == WCDFauxGlassTag) continue;
        if (WCDViewContainsIconImage(sub, depth + 1)) return YES;
    }
    return NO;
}

static void WCDSyncNavBarRightButtonsWalk(UIView *view, UINavigationBar *navBar, CGFloat navW, BOOL multiRight, int depth) {
    if (!view || depth > 7 || view.hidden || view.alpha < 0.01) return;
    NSString *cls = NSStringFromClass(view.class);
    if ([cls containsString:@"TitleView"] || [cls containsString:@"TitleControl"] || [cls containsString:@"SearchBar"]) return;

    if (multiRight) {
        CGRect r = [view convertRect:view.bounds toView:navBar];
        if (CGRectGetMidX(r) > navW * 0.55) {
            WCDFauxGlassView *g = WCDOwnedGlass(view);
            if (g) [g removeFromSuperview];
        }
    } else {
        BOOL isKnownBarItem = (WCDBarItemCustomViewClass && [view isKindOfClass:WCDBarItemCustomViewClass]) ||
                              (WCDRightTopMenuBtnClass && [view isKindOfClass:WCDRightTopMenuBtnClass]);
        if (isKnownBarItem) {
            WCDEnhanceBarItemView(view);
            return;
        }

        if (WCDIsRootMainTabNavBar(navBar)) {
            CGRect r = [view convertRect:view.bounds toView:navBar];
            BOOL isRightSlot = (CGRectGetMidX(r) > navW * 0.72 &&
                                r.size.width >= 18.0 && r.size.width <= 64.0 &&
                                r.size.height >= 18.0 && r.size.height <= 56.0);
            BOOL isBtnCandidate = ([view isKindOfClass:UIControl.class] ||
                                   [cls containsString:@"ButtonBarButton"] ||
                                   [cls containsString:@"BarButtonItemView"]);
            if (isRightSlot && isBtnCandidate && WCDViewContainsIconImage(view, 0)) {
                BOOL wrapsKnown = NO;
                for (UIView *sub in view.subviews) {
                    if ((WCDBarItemCustomViewClass && [sub isKindOfClass:WCDBarItemCustomViewClass]) ||
                        (WCDRightTopMenuBtnClass && [sub isKindOfClass:WCDRightTopMenuBtnClass]) ||
                        [sub isKindOfClass:UIControl.class]) {
                        wrapsKnown = YES;
                        break;
                    }
                }
                if (!wrapsKnown && !WCDDescendantHasOwnedGlass(view, 0)) {
                    WCDEnhanceBarItemView(view);
                    return;
                }
            }
        }
    }

    for (UIView *sub in view.subviews) {
        if (sub.tag == WCDFauxGlassTag) continue;
        WCDSyncNavBarRightButtonsWalk(sub, navBar, navW, multiRight, depth + 1);
    }
}

static void WCDHookNavigationBarLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalNavBarLayout)(self, selector);
    UINavigationBar *navBar = (UINavigationBar *)self;
    if (!navBar.window || navBar.hidden || navBar.bounds.size.width < 200.0) return;

    UIViewController *topVC = WCDTopVCForNavBar(navBar);
    NSArray<UIBarButtonItem *> *rightItems = topVC.navigationItem.rightBarButtonItems;
    if (rightItems.count == 0 && topVC.navigationItem.rightBarButtonItem) {
        rightItems = @[topVC.navigationItem.rightBarButtonItem];
    }
    BOOL multiRight = (WCDCountRealBarButtonItems(rightItems) >= 2);

    for (UIBarButtonItem *item in rightItems) {
        if (item.customView && [item.customView isDescendantOfView:navBar]) {
            if (multiRight) {
                WCDRemoveOwnedGlassRecursive(item.customView, 0);
            } else {
                WCDEnhanceBarItemView(item.customView);
            }
        }
    }
    WCDSyncNavBarRightButtonsWalk(navBar, navBar, navBar.bounds.size.width, multiRight, 0);
}

static BOOL WCDItemsContainMainRightMenu(NSArray<UIBarButtonItem *> *items) {
    if (!WCDRightTopMenuBtnClass) return NO;
    for (UIBarButtonItem *item in items) {
        UIView *cv = item.customView;
        if (!cv) continue;
        if ([cv isKindOfClass:WCDRightTopMenuBtnClass]) return YES;
        for (UIView *sub in cv.subviews) {
            if ([sub isKindOfClass:WCDRightTopMenuBtnClass]) return YES;
        }
    }
    return NO;
}

static void WCDHookSetRightBarButtonItems(id self, SEL selector, NSArray<UIBarButtonItem *> *items, BOOL animated) {
    UINavigationItem *navItem = (UINavigationItem *)self;
    BOOL touchesMainPlus = WCDItemsContainMainRightMenu(navItem.rightBarButtonItems) ||
                           WCDItemsContainMainRightMenu(items);
    if (touchesMainPlus && animated) {
        // Prevent iOS 26/27 Liquid Glass group transition from hiding '+' for 0.6s when scrolling back up.
        [UIView performWithoutAnimation:^{
            ((void (*)(id, SEL, NSArray<UIBarButtonItem *> *, BOOL))WCDOriginalSetRightBarButtonItems)(self, selector, items, NO);
        }];
        return;
    }
    ((void (*)(id, SEL, NSArray<UIBarButtonItem *> *, BOOL))WCDOriginalSetRightBarButtonItems)(self, selector, items, animated);
}

static void WCDHookSetRightBarButtonItem(id self, SEL selector, UIBarButtonItem *item, BOOL animated) {
    UINavigationItem *navItem = (UINavigationItem *)self;
    NSArray<UIBarButtonItem *> *incoming = item ? @[item] : @[];
    BOOL touchesMainPlus = WCDItemsContainMainRightMenu(navItem.rightBarButtonItems) ||
                           WCDItemsContainMainRightMenu(incoming);
    if (touchesMainPlus && animated) {
        [UIView performWithoutAnimation:^{
            ((void (*)(id, SEL, UIBarButtonItem *, BOOL))WCDOriginalSetRightBarButtonItem)(self, selector, item, NO);
        }];
        return;
    }
    ((void (*)(id, SEL, UIBarButtonItem *, BOOL))WCDOriginalSetRightBarButtonItem)(self, selector, item, animated);
}

static void WCDHookBarItemLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBarItemLayout)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookBarItemDidMoveToSuperview(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBarItemDidMove)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookRightTopMenuLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalRightTopMenuLayout)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookRightTopMenuDidMove(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalRightTopMenuDidMove)(self, selector);
    WCDEnhanceBarItemView(self);
}

#pragma mark - Floating Glass Tab Bar (iOS < 26)

static void WCDEnhanceTabBar(UITabBar *tabBar) {
    if (![tabBar isKindOfClass:UITabBar.class] || tabBar.hidden) return;
    CGRect bounds = tabBar.bounds;
    if (bounds.size.width < 200.0 || bounds.size.height < 48.0) return;

    for (UIView *sub in tabBar.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"_UIBarBackground"] ||
            (sub.class == UIView.class && sub.tag != WCDFauxGlassTag &&
             fabs(sub.frame.size.width - bounds.size.width) < 2.0 &&
             fabs(sub.frame.size.height - bounds.size.height) < 2.0)) {
            if (!sub.hidden) sub.hidden = YES;
        }
    }

    tabBar.clipsToBounds = NO;
    CGFloat insetX = 16.0;
    CGFloat pillH = 56.0;
    CGFloat pillY = -2.0;
    CGRect pillFrame = CGRectMake(insetX, pillY, bounds.size.width - insetX * 2.0, pillH);
    WCDFauxGlassView *glass = WCDAttachFauxGlass(tabBar, pillFrame, pillH * 0.5);
    if (!glass) return;

    NSArray<UITabBarItem *> *items = tabBar.items;
    NSUInteger count = items.count;
    CGFloat pad = 4.0;
    if (count > 0) {
        CGFloat innerX = insetX + pad;
        CGFloat slotW = (pillFrame.size.width - pad * 2.0) / (CGFloat)count;

        NSMutableArray<UIView *> *customItems = [NSMutableArray array];
        NSMutableArray<UIView *> *sysButtons = [NSMutableArray array];
        for (UIView *sub in tabBar.subviews) {
            if (sub.hidden) continue;
            NSString *cls = NSStringFromClass(sub.class);
            if ([cls isEqualToString:@"MMTabBarItemView"]) {
                [customItems addObject:sub];
            } else if ([cls isEqualToString:@"UITabBarButton"]) {
                [sysButtons addObject:sub];
            }
        }
        NSComparator byX = ^NSComparisonResult(UIView *a, UIView *b) {
            if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
            if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
            return NSOrderedSame;
        };
        [customItems sortUsingComparator:byX];
        [sysButtons sortUsingComparator:byX];

        for (NSUInteger idx = 0; idx < customItems.count && idx < count; idx++) {
            UIView *itemView = customItems[idx];
            CGRect f = CGRectMake(innerX + slotW * (CGFloat)idx, 0.0, slotW, bounds.size.height);
            if (!CGRectEqualToRect(itemView.frame, f)) {
                itemView.frame = f;
            }
            for (UIView *child in itemView.subviews) {
                NSString *cCls = NSStringFromClass(child.class);
                if ([child isKindOfClass:UILabel.class]) {
                    CGRect lf = child.frame;
                    lf.origin.x = 0.0;
                    lf.size.width = slotW;
                    if (!CGRectEqualToRect(child.frame, lf)) child.frame = lf;
                } else if ([cCls containsString:@"ImageView"] && ![cCls containsString:@"Badge"]) {
                    CGRect imf = child.frame;
                    imf.origin.x = floor((slotW - imf.size.width) * 0.5);
                    if (!CGRectEqualToRect(child.frame, imf)) child.frame = imf;
                }
            }
        }
        for (NSUInteger idx = 0; idx < sysButtons.count && idx < count; idx++) {
            UIView *btn = sysButtons[idx];
            CGRect f = CGRectMake(innerX + slotW * (CGFloat)idx, 0.0, slotW, bounds.size.height);
            if (!CGRectEqualToRect(btn.frame, f)) {
                btn.frame = f;
            }
        }
    }

    NSUInteger selectedIdx = (tabBar.selectedItem && count > 0) ? [items indexOfObject:tabBar.selectedItem] : NSNotFound;
    UIView *selPill = [glass viewWithTag:WCDTabSelectedPillTag];
    if (selectedIdx != NSNotFound && count > 0) {
        if (!selPill) {
            selPill = [[UIView alloc] initWithFrame:CGRectZero];
            selPill.tag = WCDTabSelectedPillTag;
            selPill.userInteractionEnabled = NO;
            selPill.layer.cornerCurve = kCACornerCurveContinuous;
            selPill.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                    return [UIColor colorWithWhite:1.0 alpha:0.14];
                }
                return [UIColor colorWithWhite:0.0 alpha:0.06];
            }];
            [glass.blurView.contentView addSubview:selPill];
        }
        CGFloat slotW = (pillFrame.size.width - pad * 2.0) / (CGFloat)count;
        CGFloat innerH = pillFrame.size.height - pad * 2.0;
        CGRect target = CGRectMake(pad + slotW * (CGFloat)selectedIdx, pad, slotW, innerH);
        selPill.layer.cornerRadius = innerH * 0.5;
        if (CGRectIsEmpty(selPill.frame)) {
            selPill.frame = target;
        } else if (!CGRectEqualToRect(selPill.frame, target)) {
            [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                selPill.frame = target;
            } completion:nil];
        }
    }
}

@interface WCDTabBottomScrimView : UIView
@property (nonatomic, strong) CAGradientLayer *scrimLayer;
- (void)updateScrimColors;
@end

@implementation WCDTabBottomScrimView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = WCDTabBottomScrimTag;
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        _scrimLayer = [CAGradientLayer layer];
        _scrimLayer.locations = @[@0.0, @0.40, @0.72, @1.0];
        [self.layer addSublayer:_scrimLayer];
        [self updateScrimColors];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _scrimLayer.frame = self.bounds;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateScrimColors];
}
- (void)updateScrimColors {
    BOOL isDark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *base = isDark ? [UIColor colorWithRed:25.0 / 255.0 green:25.0 / 255.0 blue:25.0 / 255.0 alpha:1.0]
                           : [UIColor colorWithWhite:0.97 alpha:1.0];
    _scrimLayer.colors = @[
        (__bridge id)[base colorWithAlphaComponent:0.0].CGColor,
        (__bridge id)[base colorWithAlphaComponent:0.75].CGColor,
        (__bridge id)base.CGColor,
        (__bridge id)base.CGColor
    ];
}
@end

static UIVisualEffectView *WCDFindFloatingTabGlass(UIView *view, CGFloat barW, int depth) {
    if (!view || depth > 5 || view.hidden || view.alpha < 0.01) return nil;
    if ([view isKindOfClass:UIVisualEffectView.class] &&
        view.bounds.size.width >= barW * 0.65 &&
        view.bounds.size.height >= 40.0 &&
        view.bounds.size.height <= 80.0) {
        return (UIVisualEffectView *)view;
    }
    for (UIView *sub in view.subviews) {
        UIVisualEffectView *found = WCDFindFloatingTabGlass(sub, barW, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void WCDRefineNativeTabBar(UITabBar *tabBar) {
    if (![tabBar isKindOfClass:UITabBar.class] || tabBar.hidden) return;
    CGRect bounds = tabBar.bounds;
    if (bounds.size.width < 200.0 || bounds.size.height < 48.0) return;

    tabBar.clipsToBounds = NO;
    WCDTabBottomScrimView *scrim = nil;
    for (UIView *sub in tabBar.subviews) {
        if ([sub isKindOfClass:WCDTabBottomScrimView.class] && sub.tag == WCDTabBottomScrimTag) {
            scrim = (WCDTabBottomScrimView *)sub;
            break;
        }
    }
    CGFloat scrimTop = floor(bounds.size.height * 0.15);
    CGRect scrimFrame = CGRectMake(0.0, scrimTop, bounds.size.width, bounds.size.height - scrimTop + 44.0);
    if (!scrim) {
        scrim = [[WCDTabBottomScrimView alloc] initWithFrame:scrimFrame];
        [tabBar insertSubview:scrim atIndex:0];
    }
    if (!CGRectEqualToRect(scrim.frame, scrimFrame)) scrim.frame = scrimFrame;
    if (tabBar.subviews.firstObject != scrim) [tabBar sendSubviewToBack:scrim];

    UIVisualEffectView *glassEffect = WCDFindFloatingTabGlass(tabBar, bounds.size.width, 0);
    if (glassEffect) {
        UIView *tint = [glassEffect.contentView viewWithTag:WCDTabTintOverlayTag];
        if (!tint) {
            tint = [[UIView alloc] initWithFrame:glassEffect.contentView.bounds];
            tint.tag = WCDTabTintOverlayTag;
            tint.userInteractionEnabled = NO;
            tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            tint.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                    return [UIColor colorWithWhite:0.10 alpha:0.46];
                }
                return [UIColor colorWithWhite:1.0 alpha:0.22];
            }];
            [glassEffect.contentView insertSubview:tint atIndex:0];
        }
        if (!CGRectEqualToRect(tint.frame, glassEffect.contentView.bounds)) {
            tint.frame = glassEffect.contentView.bounds;
        }
        if (glassEffect.contentView.subviews.firstObject != tint) {
            [glassEffect.contentView sendSubviewToBack:tint];
        }
    }
}

static void WCDHookTabBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalTabBarLayout)(self, selector);
    if (WCDIsBelowIOS26()) {
        WCDEnhanceTabBar(self);
    } else {
        WCDRefineNativeTabBar(self);
    }
}

static void WCDHookTabBarSetSelectedItem(id self, SEL selector, UITabBarItem *item) {
    ((void (*)(id, SEL, UITabBarItem *))WCDOriginalTabBarSetSelectedItem)(self, selector, item);
    if (WCDIsBelowIOS26()) {
        WCDEnhanceTabBar(self);
    } else {
        WCDRefineNativeTabBar(self);
    }
}

#pragma mark - Chat Input Bar Compatibility

static void WCDFindInputBarComponentsWalk(UIView *view, int depth, UIView **outGrowText, UIView **outMic) {
    if (!view || depth > 10) return;
    NSString *cls = NSStringFromClass(view.class);
    if (outGrowText && !*outGrowText && [cls isEqualToString:@"MMGrowTextView"]) {
        *outGrowText = view;
        return;
    }
    if (outMic && !*outMic && [cls isEqualToString:@"MMGrowDictationIconView"]) {
        *outMic = view;
        return;
    }
    for (UIView *sub in view.subviews) {
        WCDFindInputBarComponentsWalk(sub, depth + 1, outGrowText, outMic);
        if ((!outGrowText || *outGrowText) && (!outMic || *outMic)) return;
    }
}

static UIView *WCDFindCenterCapsuleFallback(UIView *view, UIView *inputBar, int depth) {
    if (!view || view.hidden || depth > 8) return nil;
    CGFloat barW = inputBar.bounds.size.width;
    if (view != inputBar) {
        CGRect r = [view convertRect:view.bounds toView:inputBar];
        if (r.size.width >= 120.0 && r.size.width < barW - 30.0 &&
            r.size.height >= 32.0 && r.size.height <= 180.0 &&
            r.origin.x >= 20.0) {
            return view;
        }
    }
    for (UIView *sub in view.subviews) {
        UIView *found = WCDFindCenterCapsuleFallback(sub, inputBar, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void WCDFindInputBarComponents(UIView *inputBar, UIView **outTextPill,
                                      UIView **outGrowText, UIView **outMic) {
    UIView *growText = nil;
    UIView *mic = nil;
    WCDFindInputBarComponentsWalk(inputBar, 0, &growText, &mic);
    if (outGrowText) *outGrowText = growText;
    if (outMic) *outMic = mic;
    if (outTextPill) {
        CGFloat barW = inputBar.bounds.size.width;
        if (growText) {
            UIView *cur = growText.superview;
            while (cur && cur != inputBar) {
                if (cur.bounds.size.width >= 120.0 && cur.bounds.size.width < barW - 30.0 &&
                    cur.bounds.size.height >= 32.0) {
                    *outTextPill = cur;
                    break;
                }
                cur = cur.superview;
            }
        }
        if (!*outTextPill) {
            *outTextPill = WCDFindCenterCapsuleFallback(inputBar, inputBar, 0);
        }
    }
}

static BOOL WCDIsThirdPartyInputButton(UIView *sub, CGSize size) {
    if (!sub || sub.hidden || sub.alpha < 0.01) return NO;
    if (sub.class != UIButton.class) return NO;
    return (size.width >= 16.0 && size.width <= 44.0 &&
            size.height >= 16.0 && size.height <= 44.0);
}

static void WCDAdjustThirdPartyInputButtons(UIView *inputBar) {
    if (!inputBar || inputBar.hidden || WCDAdjustingInputButtons) return;
    CGRect barBounds = inputBar.bounds;
    if (barBounds.size.width < 220.0 || barBounds.size.height < 36.0) return;

    UIView *textPill = nil;
    UIView *growTextView = nil;
    UIView *micView = nil;
    WCDFindInputBarComponents(inputBar, &textPill, &growTextView, &micView);
    if (!textPill) return;

    CGRect pillRectInBar = [textPill convertRect:textPill.bounds toView:inputBar];
    if (CGRectIsEmpty(pillRectInBar)) return;

    NSMutableArray<UIButton *> *extraBtns = [NSMutableArray array];
    for (UIView *sub in inputBar.subviews) {
        if (WCDIsThirdPartyInputButton(sub, sub.frame.size)) {
            [extraBtns addObject:(UIButton *)sub];
        }
    }
    if (extraBtns.count == 0) return;

    WCDAdjustingInputButtons = YES;
    @try {
        // Place injected buttons between dictation mic (left) and emoji icon (starts at pillW - 38).
        CGFloat pillW = CGRectGetWidth(textPill.bounds);
        CGFloat cursorInPill = pillW - 38.0 - 4.0;
        for (UIButton *btn in extraBtns) {
            CGRect bf = btn.frame;
            CGFloat xInPill = floor(cursorInPill - bf.size.width);
            CGFloat xInBar = pillRectInBar.origin.x + xInPill;
            CGFloat yInBar = floor((barBounds.size.height - bf.size.height) * 0.5);
            CGRect target = CGRectMake(xInBar, yInBar, bf.size.width, bf.size.height);
            if (!CGRectEqualToRect(bf, target)) {
                [UIView performWithoutAnimation:^{
                    if (WCDOriginalUIButtonSetFrame) {
                        ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(btn, @selector(setFrame:), target);
                    } else {
                        btn.frame = target;
                    }
                }];
            }
            if (extraBtns.count == 1) {
                if (inputBar.subviews.lastObject != btn) [inputBar bringSubviewToFront:btn];
            } else {
                [inputBar bringSubviewToFront:btn];
            }
            cursorInPill = xInPill - 4.0;
        }

        if (micView && !micView.hidden && micView.alpha >= 0.01) {
            CGRect mf = micView.frame;
            CGFloat targetMicX = floor([textPill convertPoint:CGPointMake(cursorInPill, 0)
                                                        toView:micView.superview].x - mf.size.width);
            if (fabs(mf.origin.x - targetMicX) > 0.5) {
                mf.origin.x = targetMicX;
                [UIView performWithoutAnimation:^{
                    if (WCDOriginalDictationSetFrame) {
                        ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(micView, @selector(setFrame:), mf);
                    } else {
                        micView.frame = mf;
                    }
                }];
            }
            cursorInPill = [micView.superview convertPoint:CGPointMake(targetMicX, 0)
                                                  toView:textPill].x - 4.0;
        }

        if (growTextView) {
            CGRect gf = growTextView.frame;
            CGFloat rightEdge = [textPill convertPoint:CGPointMake(cursorInPill, 0)
                                               toView:growTextView.superview].x;
            CGFloat maxAllowedWidth = rightEdge - gf.origin.x - 2.0;
            if (maxAllowedWidth > 60.0 && gf.size.width > maxAllowedWidth) {
                gf.size.width = floor(maxAllowedWidth);
                growTextView.frame = gf;
            }
        }
    } @finally {
        WCDAdjustingInputButtons = NO;
    }
}

static void WCDHookUIButtonSetFrame(id self, SEL selector, CGRect frame) {
    if (!WCDAdjustingInputButtons && WCDInputToolViewBarClass && [(id)self class] == UIButton.class) {
        UIView *btn = (UIView *)self;
        UIView *sv = btn.superview;
        if (sv && [sv isKindOfClass:WCDInputToolViewBarClass] &&
            frame.size.width >= 16.0 && frame.size.width <= 44.0 &&
            frame.size.height >= 16.0 && frame.size.height <= 44.0) {
            UIView *textPill = nil;
            WCDFindInputBarComponents(sv, &textPill, NULL, NULL);
            if (textPill && sv.bounds.size.width >= 220.0 && sv.bounds.size.height >= 36.0) {
                CGRect pillRectInBar = [textPill convertRect:textPill.bounds toView:sv];
                if (!CGRectIsEmpty(pillRectInBar)) {
                    CGFloat pillW = CGRectGetWidth(textPill.bounds);
                    CGFloat xInPill = floor(pillW - 38.0 - 4.0 - frame.size.width);
                    CGRect target = CGRectMake(pillRectInBar.origin.x + xInPill,
                                               floor((sv.bounds.size.height - frame.size.height) * 0.5),
                                               frame.size.width, frame.size.height);
                    [UIView performWithoutAnimation:^{
                        ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(self, selector, target);
                    }];
                    WCDAdjustThirdPartyInputButtons(sv);
                    return;
                }
            }
        }
    }
    ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(self, selector, frame);
}

static UIView *WCDContainingInputToolBar(UIView *view) {
    if (!WCDInputToolViewBarClass) return nil;
    UIView *cur = view.superview;
    int depth = 0;
    while (cur && depth < 10) {
        if ([cur isKindOfClass:WCDInputToolViewBarClass]) return cur;
        cur = cur.superview;
        depth++;
    }
    return nil;
}

static void WCDHookNativeGlassLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalNativeGlassLayout)(self, selector);
    UIView *inputBar = WCDContainingInputToolBar(self);
    if (inputBar) WCDAdjustThirdPartyInputButtons(inputBar);
}

static void WCDHookDictationSetFrame(id self, SEL selector, CGRect frame) {
    if (!WCDAdjustingInputButtons && !CGRectIsEmpty(frame)) {
        UIView *mic = (UIView *)self;
        UIView *inputBar = WCDContainingInputToolBar(mic);
        if (inputBar && !inputBar.hidden && inputBar.bounds.size.width >= 220.0) {
            UIView *textPill = nil;
            WCDFindInputBarComponents(inputBar, &textPill, NULL, NULL);
            if (textPill && mic.superview == textPill) {
                CGFloat cursorInPill = CGRectGetWidth(textPill.bounds) - 38.0 - 4.0;
                BOOL hasExtra = NO;
                for (UIView *sub in inputBar.subviews) {
                    if (WCDIsThirdPartyInputButton(sub, sub.frame.size)) {
                        hasExtra = YES;
                        cursorInPill = floor(cursorInPill - sub.frame.size.width) - 4.0;
                    }
                }
                if (hasExtra) {
                    CGFloat targetMicX = floor(cursorInPill - frame.size.width);
                    if (targetMicX > 60.0) {
                        frame.origin.x = targetMicX;
                    }
                    [UIView performWithoutAnimation:^{
                        ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(self, selector, frame);
                    }];
                    return;
                }
            }
        }
    }
    ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(self, selector, frame);
}

static void WCDHookLayoutDictationIcon(id self, SEL selector, id growTextView, id dictationIconView) {
    ((void (*)(id, SEL, id, id))WCDOriginalLayoutDictationIcon)(self, selector, growTextView, dictationIconView);
    if (!WCDInputToolViewBarClass || ![self isKindOfClass:UIView.class]) return;
    UIView *toolView = (UIView *)self;
    for (UIView *sub in toolView.subviews) {
        if ([sub isKindOfClass:WCDInputToolViewBarClass]) {
            WCDAdjustThirdPartyInputButtons(sub);
            return;
        }
    }
}

static void WCDHookInputToolBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalInputToolBarLayout)(self, selector);
    WCDAdjustThirdPartyInputButtons(self);
}

static void WCDHookInputToolBarAddSubview(id self, SEL selector, UIView *subview) {
    ((void (*)(id, SEL, UIView *))WCDOriginalInputToolBarAddSubview)(self, selector, subview);
    if (subview && subview.class == UIButton.class) {
        WCDAdjustThirdPartyInputButtons(self);
    }
}

#pragma mark - Search Bar Layout

static id WCDObjectProperty(id object, const char *name) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(object_getClass(object), selector);
    if (!WCDMethodMatches(method, @encode(id), 2, NULL)) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static UIView *WCDViewProperty(id object, const char *name) {
    id value = WCDObjectProperty(object, name);
    if ([value isKindOfClass:UIBarButtonItem.class]) value = [(UIBarButtonItem *)value customView];
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static BOOL WCDViewIsVisibleIn(UIView *view, UIView *ancestor) {
    for (UIView *current = view; current; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) return NO;
        if (current == ancestor) return YES;
    }
    return NO;
}

static void WCDMountWechatCapsule(UIView *view) {
    if (!view || CGRectIsEmpty(view.bounds)) return;
    if (!WCDIsBelowIOS26()) {
        Class corners = NSClassFromString(@"WCCornerConfiguration");
        id capsule = WCDObjectProperty(corners, "capsuleConfiguration");
        id configuration = WCDObjectProperty(capsule, "uiCornerConfiguration");
        SEL apply = sel_registerName("setCornerConfiguration:");
        if (configuration && WCDMethodMatches(class_getInstanceMethod(object_getClass(view), apply),
                                              @encode(void), 3, @encode(id))) {
            id previous = WCDObjectProperty(view, "cornerConfiguration");
            if (![previous isEqual:configuration]) {
                ((void (*)(id, SEL, id))objc_msgSend)(view, apply, configuration);
            }
            return;
        }
    }
    // This is WeChat's capsule compatibility implementation for older UIKit.
    Class stylerClass = NSClassFromString(@"MpNativeGlassView");
    SEL apply = sel_registerName("applyCapsuleTo:");
    if (![stylerClass isSubclassOfClass:UIView.class] ||
        !WCDMethodMatches(class_getInstanceMethod(stylerClass, apply), @encode(void), 3, @encode(id))) return;
    static UIView *styler;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ styler = [[stylerClass alloc] initWithFrame:CGRectZero]; });
    ((void (*)(id, SEL, id))objc_msgSend)(styler, apply, view);
}

static BOOL WCDIsSearchBackAction(NSString *action) {
    return [@[@"onNavigationBackItemClick:", @"onNavigationBackItemClick", @"onLeftBarButtonClick:",
              @"onBackButtonClick:", @"onBackButtonClick", @"backButtonClicked", @"backButtonClicked:",
              @"onVerticalBarBackClicked", @"onLeftBackButtonClick:", @"onBackBtnClick:",
              @"onBackBtnClick"] containsObject:action];
}

static UIControl *WCDFindSearchBackControl(UIView *view, NSUInteger depth, BOOL skipSearchBars) {
    if (!view || view.hidden || view.alpha < 0.01 || depth == 0) return nil;
    if (skipSearchBars && ([view isKindOfClass:WCDSearchBarClass] || [view isKindOfClass:UISearchBar.class])) return nil;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        for (id target in control.allTargets) {
            UIControlEvents events[] = {UIControlEventTouchUpInside, UIControlEventPrimaryActionTriggered};
            for (NSUInteger index = 0; index < sizeof(events) / sizeof(events[0]); index++) {
                for (NSString *action in [control actionsForTarget:target forControlEvent:events[index]]) {
                    if (WCDIsSearchBackAction(action)) return control;
                }
            }
        }
    }
    for (UIView *subview in view.subviews) {
        UIControl *control = WCDFindSearchBackControl(subview, depth - 1, skipSearchBars);
        if (control) return control;
    }
    return nil;
}

static void WCDMountSearchBackGlass(UIView *item, UIView *bar) {
    if (!WCDViewIsVisibleIn(item, bar) || CGRectIsEmpty(item.bounds)) return;
    UIView *host = item;

    UIView *stockPlate = [host viewWithTag:0x57434c47];
    if (stockPlate && stockPlate.superview == host) {
        stockPlate.hidden = YES;
        stockPlate.alpha = 0.0;
    }
    Class wcGlassCls = NSClassFromString(@"WCGlassEffectView");
    for (UIView *sub in host.subviews) {
        if (sub.tag == WCDFauxGlassTag || [sub isKindOfClass:WCDFauxGlassView.class]) continue;
        if ((wcGlassCls && [sub isKindOfClass:wcGlassCls]) || [sub isKindOfClass:UIVisualEffectView.class]) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }

    host.clipsToBounds = NO;
    if (host.superview && host.superview != bar) {
        host.superview.clipsToBounds = NO;
    }

    CGRect b = host.bounds;
    CGFloat side = 36.0;
    CGFloat centerX = CGRectGetMidX(b);
    CGFloat centerY = CGRectGetMidY(b);

    UIView *box = WCDViewProperty(bar, "searchBoxContainer");
    if (WCDViewIsVisibleIn(box, bar)) {
        CGRect boxInHost = [box convertRect:box.bounds toView:host];
        if (boxInHost.size.height >= 28.0 && boxInHost.size.height <= 56.0) {
            centerY = CGRectGetMidY(boxInHost);
            side = MIN(MAX(boxInHost.size.height - 2.0, 36.0), 40.0);
        }
        if (bar.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft) {
            CGFloat maxRight = CGRectGetMinX(boxInHost) - 6.0;
            if (centerX + side * 0.5 > maxRight && maxRight - side >= -10.0) {
                centerX = maxRight - side * 0.5;
            }
        }
    }

    CGRect circleFrame = CGRectMake(floor(centerX - side * 0.5),
                                    floor(centerY - side * 0.5),
                                    side, side);
    WCDAttachFauxGlassImpl(host, circleFrame, side * 0.5, YES);

    if ([host isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)host;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        btn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        btn.contentEdgeInsets = UIEdgeInsetsZero;
        btn.imageEdgeInsets = UIEdgeInsetsZero;
        UIImageView *iv = btn.imageView;
        if (iv && iv.superview == host && !CGRectIsEmpty(iv.frame)) {
            CGRect ivf = iv.frame;
            ivf.origin.x = floor(CGRectGetMidX(circleFrame) - ivf.size.width * 0.5);
            ivf.origin.y = floor(CGRectGetMidY(circleFrame) - ivf.size.height * 0.5);
            if (!CGRectEqualToRect(iv.frame, ivf)) iv.frame = ivf;
        }
    }
    for (UIView *sub in host.subviews) {
        if (sub.tag == WCDFauxGlassTag || sub.tag == 0x57434c47 || sub.hidden || sub.alpha < 0.01) continue;
        if ([sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIButton.class]) {
            CGRect sf = sub.frame;
            if (sf.size.width > 0.0 && sf.size.height > 0.0 &&
                sf.size.width <= side + 4.0 && sf.size.height <= side + 4.0) {
                sf.origin.x = floor(CGRectGetMidX(circleFrame) - sf.size.width * 0.5);
                sf.origin.y = floor(CGRectGetMidY(circleFrame) - sf.size.height * 0.5);
                if (!CGRectEqualToRect(sub.frame, sf)) sub.frame = sf;
            }
        }
    }
}

static UIView *WCDSearchBackBeforeBox(UIView *view, UIView *bar, UIView *box, NSUInteger depth) {
    if (!view || view == box || view.hidden || view.alpha < 0.01 || depth == 0) return nil;
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        CGRect buttonRect = [button convertRect:button.bounds toView:bar];
        CGRect boxRect = [box convertRect:box.bounds toView:bar];
        BOOL rightToLeft = bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        BOOL before = rightToLeft ? CGRectGetMinX(buttonRect) >= CGRectGetMaxX(boxRect) - 1.0
                                  : CGRectGetMaxX(buttonRect) <= CGRectGetMinX(boxRect) + 1.0;
        if (before && CGRectGetWidth(buttonRect) > 0 && CGRectGetHeight(buttonRect) > 0 &&
            CGRectGetMidY(buttonRect) >= CGRectGetMinY(boxRect) && CGRectGetMidY(buttonRect) <= CGRectGetMaxY(boxRect) &&
            (button.currentImage || button.configuration.image) && button.currentTitle.length == 0 &&
            button.configuration.title.length == 0 && button.configuration.attributedTitle.length == 0) return button;
    }
    for (UIView *subview in view.subviews) {
        UIView *button = WCDSearchBackBeforeBox(subview, bar, box, depth - 1);
        if (button) return button;
    }
    return nil;
}

static void WCDStyleSearchBar(UIView *bar) {
    UIView *box = WCDViewProperty(bar, "searchBoxContainer");
    if (WCDViewIsVisibleIn(box, bar)) WCDMountWechatCapsule(box);

    UIView *back = WCDViewProperty(bar, "leftBarButtonItem");
    if (!WCDViewIsVisibleIn(back, bar)) back = WCDFindSearchBackControl(bar, 6, NO);
    if (!back && WCDViewIsVisibleIn(box, bar)) back = WCDSearchBackBeforeBox(bar, bar, box, 6);
    WCDMountSearchBackGlass(back, bar);
}

static CGFloat WCDHookSearchBackdropProgress(id self, SEL selector) {
    return 0.0;
}

static UIView *WCDHookBrandSearchHeader(id self, SEL selector, UIViewController *owner) {
    UIView *header = ((UIView *(*)(id, SEL, UIViewController *))WCDOriginalBrandSearchHeader)(self, selector, owner);
    if (![owner isKindOfClass:NSClassFromString(@"BrandSessionViewController")] ||
        ![header isKindOfClass:WCDSearchBarClass]) return header;

    SEL apply = sel_registerName("applyLiquidGlassRedesignMainTabStyle");
    if (WCDMethodMatches(class_getInstanceMethod(object_getClass(header), apply), @encode(void), 2, NULL)) {
        ((void (*)(id, SEL))objc_msgSend)(header, apply);
    }
    return header;
}

static UIColor *WCDResolveOpaqueColor(UIColor *color, UITraitCollection *tc) {
    if (!color) return nil;
    UIColor *resolved = tc ? [color resolvedColorWithTraitCollection:tc] : color;
    CGFloat alpha = 0.0;
    if ([resolved getWhite:NULL alpha:&alpha] || [resolved getRed:NULL green:NULL blue:NULL alpha:&alpha]) {
        if (alpha >= 0.95) return resolved;
    }
    return nil;
}

static BOOL WCDIsContactsTabVC(UIViewController *vc) {
    if (!vc) return NO;
    UITabBarController *tbc = vc.tabBarController;
    UINavigationController *nav = vc.navigationController;
    if (tbc && nav && nav.viewControllers.firstObject == vc && tbc.viewControllers.count >= 2) {
        if (tbc.viewControllers[1] == nav || tbc.viewControllers[1] == vc) {
            return YES;
        }
    }
    return NO;
}

static UIViewController *WCDOwningViewController(UIView *view) {
    for (UIResponder *r = view.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            return (UIViewController *)r;
        }
    }
    return nil;
}

static UITableView *WCDFindFirstTableView(UIView *view, int depth) {
    if (!view || depth > 5 || view.hidden) return nil;
    if ([view isKindOfClass:UITableView.class] && view.bounds.size.width >= 200.0) {
        return (UITableView *)view;
    }
    for (UIView *sub in view.subviews) {
        UITableView *found = WCDFindFirstTableView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIView *WCDFindFirstSearchBar(UIView *view, int depth) {
    if (!view || depth > 5 || view.hidden) return nil;
    if ((WCDSearchBarClass && [view isKindOfClass:WCDSearchBarClass]) || [view isKindOfClass:UISearchBar.class]) {
        return view;
    }
    for (UIView *sub in view.subviews) {
        UIView *found = WCDFindFirstSearchBar(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIColor *WCDDetectContactsCellColor(UITableView *table) {
    if (!table) return nil;
    UITraitCollection *tc = table.traitCollection;
    for (UITableViewCell *cell in table.visibleCells) {
        UIColor *c = WCDResolveOpaqueColor(cell.contentView.backgroundColor, tc)
            ?: WCDResolveOpaqueColor(cell.backgroundColor, tc)
            ?: WCDResolveOpaqueColor(cell.backgroundView.backgroundColor, tc);
        if (c) return c;
        for (UIView *sub in cell.contentView.subviews) {
            if (sub.bounds.size.width >= table.bounds.size.width * 0.8 &&
                sub.bounds.size.height >= 36.0) {
                UIColor *sc = WCDResolveOpaqueColor(sub.backgroundColor, tc);
                if (sc) return sc;
            }
        }
    }
    if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
        id wc = WCDObjectProperty(NSClassFromString(@"WCColor"), "BG_Layer_2");
        if ([wc isKindOfClass:UIColor.class]) return (UIColor *)wc;
        return [UIColor colorWithRed:25.0 / 255.0 green:25.0 / 255.0 blue:25.0 / 255.0 alpha:1.0];
    }
    return WCDResolveOpaqueColor(table.backgroundColor, tc);
}

static BOOL WCDViewHasVisibleTextOrImage(UIView *view, int depth) {
    if (!view || depth > 3 || view.hidden || view.alpha < 0.01) return NO;
    if ([view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length > 0) return YES;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image != nil) return YES;
    for (UIView *sub in view.subviews) {
        if (WCDViewHasVisibleTextOrImage(sub, depth + 1)) return YES;
    }
    return NO;
}

static void WCDCleanContactsHeaderTree(UIView *view, CGFloat rootW, UIView *searchBox, UIColor *cellColor, int depth) {
    if (!view || depth > 6 || view == searchBox) return;
    if (view.tag == WCDFauxGlassTag ||
        [view isKindOfClass:WCDFauxGlassView.class] ||
        [view isKindOfClass:UIVisualEffectView.class] ||
        [view isKindOfClass:UITextField.class] ||
        [view isKindOfClass:UITableViewCell.class]) return;

    CGRect b = view.bounds;
    if (b.size.width >= rootW * 0.7 && b.size.height > 0.0 && b.size.height <= 16.0 &&
        !WCDViewHasVisibleTextOrImage(view, 0)) {
        if (b.size.height <= 2.5) {
            if (!view.hidden) view.hidden = YES;
            if (view.alpha != 0.0) view.alpha = 0.0;
        } else if (cellColor) {
            if (![view.backgroundColor isEqual:cellColor]) view.backgroundColor = cellColor;
        }
        for (UIView *sub in view.subviews) {
            if (sub.bounds.size.width >= rootW * 0.7 && sub.bounds.size.height <= 2.5) {
                sub.hidden = YES;
                sub.alpha = 0.0;
            } else if (cellColor && sub.bounds.size.height <= 16.0 && !WCDViewHasVisibleTextOrImage(sub, 0)) {
                sub.backgroundColor = cellColor;
            }
        }
        return;
    }

    if (cellColor && view.layer.cornerRadius < 4.0 &&
        fabs(b.size.width - rootW) <= 4.0 && b.size.height >= 12.0) {
        if (WCDResolveOpaqueColor(view.backgroundColor, view.traitCollection) &&
            ![view.backgroundColor isEqual:cellColor]) {
            view.backgroundColor = cellColor;
        }
        for (CALayer *layer in view.layer.sublayers) {
            if (layer.delegate == nil &&
                layer.bounds.size.width >= rootW * 0.7 &&
                layer.bounds.size.height > 0.0 &&
                layer.bounds.size.height <= 16.0) {
                if (!layer.hidden) layer.hidden = YES;
                if (layer.opacity != 0.0f) layer.opacity = 0.0f;
            }
        }
    }

    for (UIView *sub in view.subviews) {
        WCDCleanContactsHeaderTree(sub, rootW, searchBox, cellColor, depth + 1);
    }
}

static void WCDFixContactsTable(UITableView *table, UIView *root) {
    if (!table || !table.window || table.hidden) return;
    CGFloat tableW = table.bounds.size.width;
    if (tableW < 200.0) return;

    UIColor *cellColor = WCDDetectContactsCellColor(table);
    if (!cellColor) return;

    if (![table.backgroundColor isEqual:cellColor]) table.backgroundColor = cellColor;
    if (table.backgroundView && ![table.backgroundView.backgroundColor isEqual:cellColor]) {
        table.backgroundView.backgroundColor = cellColor;
    }
    if (root && WCDResolveOpaqueColor(root.backgroundColor, root.traitCollection) &&
        ![root.backgroundColor isEqual:cellColor]) {
        root.backgroundColor = cellColor;
    }

    UIView *searchBar = root ? WCDFindFirstSearchBar(root, 0) : WCDFindFirstSearchBar(table, 0);
    UIView *searchBox = searchBar ? WCDViewProperty(searchBar, "searchBoxContainer") : nil;

    if (table.tableHeaderView) {
        WCDCleanContactsHeaderTree(table.tableHeaderView, tableW, searchBox, cellColor, 0);
    }
    if (searchBar) {
        WCDCleanContactsHeaderTree(searchBar, tableW, searchBox, cellColor, 0);
    }

    // Recolor/hide plain UIView section-0 spacing headers & thin black strips sitting directly inside table.subviews!
    for (UIView *sub in table.subviews) {
        if ([sub isKindOfClass:UITableViewCell.class] || sub == table.tableHeaderView || sub == table.backgroundView) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"Index"] || [cls containsString:@"ScrollIndicator"]) continue;
        CGRect f = sub.frame;
        if (f.size.width >= tableW * 0.7 && f.size.height > 0.0 && f.size.height <= 16.0 &&
            !WCDViewHasVisibleTextOrImage(sub, 0)) {
            if (f.size.height <= 2.5) {
                sub.hidden = YES;
                sub.alpha = 0.0;
            } else {
                if (![sub.backgroundColor isEqual:cellColor]) sub.backgroundColor = cellColor;
                for (UIView *inner in sub.subviews) {
                    if (inner.bounds.size.height <= 2.5) {
                        inner.hidden = YES;
                        inner.alpha = 0.0;
                    } else if (!WCDViewHasVisibleTextOrImage(inner, 0)) {
                        inner.backgroundColor = cellColor;
                    }
                }
            }
        }
    }
}

static void WCDHookMMUIVCLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalMMUIVCLayout)(self, selector);
    UIViewController *vc = (UIViewController *)self;
    if (!WCDIsContactsTabVC(vc)) return;
    UIView *root = vc.viewIfLoaded;
    if (!root || !root.window) return;
    UITableView *table = WCDFindFirstTableView(root, 0);
    if (table) WCDFixContactsTable(table, root);
}

static void WCDHookTableViewLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalTableViewLayout)(self, selector);
    UITableView *table = (UITableView *)self;
    if (!table.window || table.hidden || table.bounds.size.width < 200.0) return;
    UIViewController *vc = WCDOwningViewController(table);
    if (WCDIsContactsTabVC(vc)) {
        WCDFixContactsTable(table, vc.viewIfLoaded);
    }
}

static void WCDHookSearchBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSearchBarLayout)(self, selector);
    if (WCDIsBelowIOS26() && object_getClass(self) == WCDSearchBarClass) {
        SEL unified = sel_registerName("setUnifiedSearchBarVisualStyleEnabled:");
        if (WCDMethodMatches(class_getInstanceMethod(WCDSearchBarClass, unified), @encode(void), 3, @encode(BOOL))) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, unified, YES);
        }
    }
    WCDStyleSearchBar(self);
    UIViewController *vc = WCDOwningViewController(self);
    if (WCDIsContactsTabVC(vc)) {
        UITableView *table = WCDFindFirstTableView(vc.viewIfLoaded, 0);
        if (table) WCDFixContactsTable(table, vc.viewIfLoaded);
    }
}

static void WCDHookSearchLeftItem(id self, SEL selector, UIBarButtonItem *item) {
    ((void (*)(id, SEL, UIBarButtonItem *))WCDOriginalSearchLeftItem)(self, selector, item);
    [self setNeedsLayout];
}

static void WCDHookSearchScreenLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSearchScreenLayout)(self, selector);
    UIView *container = WCDViewProperty(self, "navBarContainerView");
    if (!container.window || container.hidden) return;

    UIView *back = WCDFindSearchBackControl(container, 6, YES);
    UIView *icon = WCDViewProperty(self, "backIconView");
    if (!back && WCDViewIsVisibleIn(icon, container)) {
        for (UIView *host = icon; host && host != container; host = host.superview) {
            if ([host isKindOfClass:WCDSearchBarClass] || [host isKindOfClass:UISearchBar.class]) break;
            if ([host isKindOfClass:UIControl.class] ||
                (host.userInteractionEnabled && host.gestureRecognizers.count > 0)) {
                back = host;
                break;
            }
        }
    }
    WCDMountSearchBackGlass(back, container);
}

static void WCDHookLegacySearchBarLayout(id self, SEL selector) {
    SEL capsule = sel_registerName("setCapsuleStyleEnabled:");
    if (WCDMethodMatches(class_getInstanceMethod(object_getClass(self), capsule),
                         @encode(void), 3, @encode(BOOL))) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self, capsule, YES);
    }
    ((void (*)(id, SEL))WCDOriginalLegacySearchBarLayout)(self, selector);
    UIView *field = WCDViewProperty(self, "getTextField");
    if (WCDViewIsVisibleIn(field, self)) {
        Class util = NSClassFromString(@"ContactUIUtil");
        SEL appearance = sel_registerName("layoutDuoSearchBarAppearance:");
        if (WCDMethodMatches(class_getClassMethod(util, appearance), @encode(void), 3, @encode(id))) {
            ((void (*)(id, SEL, id))objc_msgSend)(util, appearance, self);
        }
        WCDMountWechatCapsule(field);
    }

    UIView *back = WCDFindSearchBackControl(self, 6, NO);
    WCDMountSearchBackGlass(back, self);
}

static void WCDHookWebSearchBarLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalWebSearchBarLayout)(self, selector);
    WCDStyleSearchBar(self);
}

static BOOL WCDHookWebSearchCapsuleEnabled(id self, SEL selector) {
    return YES;
}

static void WCDHookContactsImportCellLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalContactsImportCellLayout)(self, selector);
    UIView *button = WCDViewProperty(self, "addButton");
    if (WCDViewIsVisibleIn(button, self)) WCDMountWechatCapsule(button);
}

static UIColor *WCDAddFriendDarkBackground(UIViewController *controller) {
    if (controller.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark) return nil;
    id color = WCDObjectProperty(NSClassFromString(@"WCColor"), "BG_Layer_2");
    return [color isKindOfClass:UIColor.class] ? color : nil;
}

static void WCDHookAddFriendUpdateSearchBar(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalAddFriendUpdateSearchBar)(self, selector);
    UIViewController *controller = self;
    UIColor *background = WCDAddFriendDarkBackground(controller);
    if (!background) return;

    controller.viewIfLoaded.backgroundColor = background;
    WCDViewProperty(self, "realView").backgroundColor = background;
    WCDViewProperty(self, "extendedContentView").backgroundColor = background;

    Ivar infoIvar = class_getInstanceVariable(object_getClass(self), "m_tableViewInfo");
    id info = infoIvar ? object_getIvar(self, infoIvar) : nil;
    UIView *table = WCDViewProperty(info, "getTableView");
    table.backgroundColor = background;
    if ([table isKindOfClass:UITableView.class]) ((UITableView *)table).backgroundView.backgroundColor = background;

    id state = WCDObjectProperty(self, "duoAdaptationState");
    WCDViewProperty(state, "redesignSearchBar").backgroundColor = background;
}

static UIColor *WCDHookAddFriendListColor(id self, SEL selector) {
    return WCDAddFriendDarkBackground(self) ?:
        ((UIColor *(*)(id, SEL))WCDOriginalAddFriendListColor)(self, selector);
}

static UIColor *WCDHookAddFriendNavigationColor(id self, SEL selector) {
    return WCDAddFriendDarkBackground(self) ?:
        ((UIColor *(*)(id, SEL))WCDOriginalAddFriendNavigationColor)(self, selector);
}

#pragma mark - Table Cell Forwarding Shim

@interface WCDNilTextShim : NSObject
+ (instancetype)shared;
- (NSString *)text;
@end

@implementation WCDNilTextShim
+ (instancetype)shared {
    static WCDNilTextShim *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[WCDNilTextShim alloc] init]; });
    return instance;
}
- (NSString *)text { return nil; }
@end

static id WCDHookUIViewForwardingTarget(id self, SEL selector, SEL aSelector) {
    if (aSelector == @selector(text)) {
        UIView *cur = [(UIView *)self superview];
        int depth = 0;
        while (cur && depth < 5) {
            if ([cur isKindOfClass:UITableViewCell.class]) {
                return [WCDNilTextShim shared];
            }
            cur = cur.superview;
            depth++;
        }
    }
    return ((id (*)(id, SEL, SEL))WCDOriginalUIViewForwardingTarget)(self, selector, aSelector);
}

#pragma mark - Sidebar Snapshot (iOS < 26)

static CGRect WCDSidebarCropRect(UIView *view, UIWindow *window, CGRect pageRect) {
    if (!WCDViewIsVisibleIn(view, window)) return CGRectNull;
    CGRect rect = [view convertRect:view.bounds toView:window];
    if (CGRectIsEmpty(rect) || !CGRectContainsRect(pageRect, rect)) return CGRectNull;
    return CGRectOffset(rect, -pageRect.origin.x, -pageRect.origin.y);
}

static UIImage *WCDCaptureSidebarPage(id<UIViewControllerContextTransitioning> transition,
                                      WCDSidebarCapture *capture) {
    if (!NSThread.isMainThread) return nil;
    UIViewController *from = [transition viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *owner = from.tabBarController ?: from.navigationController ?: from;
    UIView *source = owner.viewIfLoaded;
    UIWindow *window = source.window;
    if (!window || !WCDViewIsVisibleIn(source, window)) return nil;

    CGRect rect = [source convertRect:source.bounds toView:window];
    if (CGRectIsEmpty(rect) || !CGRectContainsRect(window.bounds, rect)) return nil;

    UITabBarController *tabs = [owner isKindOfClass:UITabBarController.class] ? (UITabBarController *)owner : nil;
    UINavigationController *nav = [from isKindOfClass:UINavigationController.class]
        ? (UINavigationController *)from : from.navigationController;
    if (!nav && [tabs.selectedViewController isKindOfClass:UINavigationController.class]) {
        nav = (UINavigationController *)tabs.selectedViewController;
    }
    capture->navigationRect = WCDSidebarCropRect(nav.navigationBar, window, rect);
    capture->tabBarRect = WCDSidebarCropRect(tabs.tabBar, window, rect);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = window.screen.scale;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:rect.size format:format];
    __block BOOL drawn = NO;
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor.systemBackgroundColor resolvedColorWithTraitCollection:source.traitCollection] setFill];
        UIRectFill((CGRect){CGPointZero, rect.size});
        CGRect windowFrame = CGRectOffset(window.bounds, -rect.origin.x, -rect.origin.y);
        drawn = [window drawViewHierarchyInRect:windowFrame afterScreenUpdates:NO];
    }];
    return drawn ? image : nil;
}

static void WCDRunSidebarPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition,
                              IMP original, BOOL usePreset) {
    WCDSidebarCapture capture = {.navigationRect = CGRectNull, .tabBarRect = CGRectNull};
    __attribute__((objc_precise_lifetime)) UIImage *page = WCDCaptureSidebarPage(transition, &capture);
    capture.page = page;
    WCDSidebarCapture *previous = WCDCurrentSidebarCapture;
    WCDCurrentSidebarCapture = &capture;
    id preset = usePreset ? WCDObjectProperty(self, "presetSnapshotImage") : nil;
    SEL setPreset = sel_registerName("setPresetSnapshotImage:");
    BOOL replacePreset = page && [preset isKindOfClass:UIImage.class] &&
        fabs(page.size.width - ((UIImage *)preset).size.width) * page.scale <= 1.0 &&
        fabs(page.size.height - ((UIImage *)preset).size.height) * page.scale <= 1.0 &&
        WCDMethodMatches(class_getInstanceMethod(object_getClass(self), setPreset), @encode(void), 3, @encode(id));
    @try {
        if (replacePreset) ((void (*)(id, SEL, id))objc_msgSend)(self, setPreset, page);
        ((void (*)(id, SEL, id))original)(self, selector, transition);
    } @finally {
        WCDCurrentSidebarCapture = previous;
        if (replacePreset) ((void (*)(id, SEL, id))objc_msgSend)(self, setPreset, preset);
    }
}

static void WCDHookSidebarPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition) {
    WCDRunSidebarPush(self, selector, transition, WCDOriginalSidebarPush, NO);
}

static void WCDHookMiniTaskPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition) {
    WCDRunSidebarPush(self, selector, transition, WCDOriginalMiniTaskPush, YES);
}

static UIImage *WCDCropSidebarBar(UIImage *page, CGRect rect, UIImage *original) {
    if (!page.CGImage || !original || CGRectIsNull(rect)) return original;
    CGFloat scale = page.scale;
    if (fabs(rect.size.width - original.size.width) * scale > 1.0 ||
        fabs(rect.size.height - original.size.height) * scale > 1.0) return original;
    CGRect pixels = CGRectApplyAffineTransform(rect, CGAffineTransformMakeScale(scale, scale));
    CGImageRef crop = CGImageCreateWithImageInRect(page.CGImage, pixels);
    if (!crop) return original;
    UIImage *image = [UIImage imageWithCGImage:crop scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(crop);
    return image;
}

static UIImage *WCDHookSidebarSnapshot(id self, SEL selector, UIImage *content, UIImage *navigation,
                                       CGRect navigationFrame, UIImage *tabBar, CGFloat width, CGFloat height) {
    WCDSidebarCapture *capture = WCDCurrentSidebarCapture;
    UIImage *page = capture ? capture->page : nil;
    if (page && fabs(page.size.width - width) * page.scale < 1.0 &&
        fabs(page.size.height - height) * page.scale < 1.0) {
        return page;
    }
    if (page) {
        navigation = WCDCropSidebarBar(page, capture->navigationRect, navigation);
        tabBar = WCDCropSidebarBar(page, capture->tabBarRect, tabBar);
    }
    return ((UIImage *(*)(id, SEL, UIImage *, UIImage *, CGRect, UIImage *, CGFloat, CGFloat))
            WCDOriginalSidebarSnapshot)(self, selector, content, navigation, navigationFrame, tabBar, width, height);
}

static UIImage *WCDHookMiniTaskSnapshot(id self, SEL selector, UIImage *content, UIImage *tabBar,
                                        BOOL autoNav, CGSize canvas) {
    WCDSidebarCapture *capture = WCDCurrentSidebarCapture;
    UIImage *page = capture ? capture->page : nil;
    CGSize size = canvas.width > 0 && canvas.height > 0 ? canvas : content.size;
    if (page && fabs(page.size.width - size.width) * page.scale < 1.0 &&
        fabs(page.size.height - size.height) * page.scale < 1.0) {
        return page;
    }
    if (page) tabBar = WCDCropSidebarBar(page, capture->tabBarRect, tabBar);
    return ((UIImage *(*)(id, SEL, UIImage *, UIImage *, BOOL, CGSize))WCDOriginalMiniTaskSnapshot)
        (self, selector, content, tabBar, autoNav, canvas);
}

#pragma mark - Existing View Sweep

static void WCDCleanExistingViews(UIView *view) {
    if (!view) return;
    if (WCDBarItemCustomViewClass && [view isKindOfClass:WCDBarItemCustomViewClass]) {
        WCDEnhanceBarItemView(view);
    }
    if (WCDRightTopMenuBtnClass && [view isKindOfClass:WCDRightTopMenuBtnClass]) {
        WCDEnhanceBarItemView(view);
    }
    if ([view isKindOfClass:UINavigationBar.class]) {
        UINavigationBar *nb = (UINavigationBar *)view;
        UIViewController *topVC = WCDTopVCForNavBar(nb);
        BOOL multiRight = (WCDCountRealBarButtonItems(topVC.navigationItem.rightBarButtonItems) >= 2);
        WCDSyncNavBarRightButtonsWalk(nb, nb, nb.bounds.size.width, multiRight, 0);
    }
    if (WCDTabBarClass && [view isKindOfClass:WCDTabBarClass]) {
        if (WCDIsBelowIOS26()) {
            WCDEnhanceTabBar((UITabBar *)view);
        } else {
            WCDRefineNativeTabBar((UITabBar *)view);
        }
    }
    if (WCDIsBelowIOS26()) {
        if (WCDSoftEdgeViewClass && [view isKindOfClass:WCDSoftEdgeViewClass]) {
            WCDDisableBrokenBackdrop(view);
        }
        if (WCDBizGlassViewClass && [view isKindOfClass:WCDBizGlassViewClass]) {
            WCDHideBizGlassView(view);
        }
        if (WCDFallbackContainerClass && [view isKindOfClass:WCDFallbackContainerClass]) {
            WCDEnhanceFallbackContainer(view);
        }
    }
    for (UIView *subview in view.subviews) {
        WCDCleanExistingViews(subview);
    }
}

#pragma mark - Top Safe-Area Fix (iOS < 26)

static UIWindow *WCDMainWindow(void) {
    if (WCDHasMainWindow) {
        id window = ((id (*)(id, SEL))objc_msgSend)(WCDUiUtil, NSSelectorFromString(@"mainWindow"));
        if ([window isKindOfClass:UIWindow.class] && ![window isHidden]) return window;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && !window.hidden && window.windowLevel == UIWindowLevelNormal) return window;
        }
    }
    return nil;
}

static UINavigationBar *WCDNavigationBar(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    UIWindow *window = view.window;
    UINavigationController *nav = controller.navigationController;
    UINavigationBar *bar = nav.navigationBar;
    if (!window || !UIInterfaceOrientationIsPortrait(window.windowScene.interfaceOrientation) ||
        controller.prefersStatusBarHidden || nav.navigationBarHidden || bar.hidden ||
        !bar || bar.alpha <= 0 || bar.window != window) return nil;
    return bar;
}

static CGFloat WCDCorrectStatusHeight(CGFloat original, UIInterfaceOrientation requested) {
    if (!NSThread.isMainThread || WCDMeasuringStatus ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return original;
    WCDMeasuringStatus = YES;
    @try {
        UIViewController *controller = (__bridge id)WCDPageContext;
        UIWindow *window = controller.viewIfLoaded.window ?: WCDMainWindow();
        if (!window || !UIInterfaceOrientationIsPortrait(window.windowScene.interfaceOrientation) ||
            controller.prefersStatusBarHidden) return original;
        UIStatusBarManager *manager = window.windowScene.statusBarManager;
        if (!manager || (manager.statusBarHidden && !WCDNavigationBar(controller))) return original;
        UIView *navigationView = controller.navigationController.viewIfLoaded;
        if (navigationView.window == window) {
            CGRect navigationFrame = [navigationView convertRect:navigationView.bounds toView:window];
            if (fabs(CGRectGetMinY(navigationFrame) - CGRectGetMinY(window.bounds)) >
                1.0 / window.screen.scale) return original;
        }
        UIInterfaceOrientation current = window.windowScene.interfaceOrientation;
        if (requested != UIInterfaceOrientationUnknown && requested != current) return original;
        CGFloat statusTop = 0;
        if (!manager.statusBarHidden && !CGRectIsEmpty(manager.statusBarFrame)) {
            CGRect frame = [window convertRect:manager.statusBarFrame
                           fromCoordinateSpace:window.windowScene.coordinateSpace];
            CGRect overlap = CGRectIntersection(window.bounds, frame);
            if (!CGRectIsNull(overlap) && !CGRectIsEmpty(overlap)) {
                statusTop = CGRectGetMaxY(overlap) - CGRectGetMinY(window.bounds);
            }
        }
        return WCDStatusFloor(original, window.safeAreaInsets.top, statusTop);
    } @finally {
        WCDMeasuringStatus = NO;
    }
}

static CGFloat WCDStatusHeight(id self, SEL selector, NSInteger orientation) {
    CGFloat original = ((CGFloat (*)(id, SEL, NSInteger))WCDOriginalStatus)(self, selector, orientation);
    return WCDCorrectStatusHeight(original, (UIInterfaceOrientation)orientation);
}

static CGFloat WCDPageHeight(UIViewController *controller, SEL selector, IMP implementation,
                             BOOL isStatusHeight) {
    if (!NSThread.isMainThread) return ((CGFloat (*)(id, SEL))implementation)(controller, selector);
    void *previous = WCDPageContext;
    WCDPageContext = (__bridge void *)controller;
    @try {
        CGFloat original = ((CGFloat (*)(id, SEL))implementation)(controller, selector);
        if (isStatusHeight) return WCDCorrectStatusHeight(original, UIInterfaceOrientationUnknown);
        if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone ||
            !(controller.edgesForExtendedLayout & UIRectEdgeTop)) return original;
        UINavigationBar *bar = WCDNavigationBar(controller);
        if (!bar || (!bar.translucent && !controller.extendedLayoutIncludesOpaqueBars)) return original;
        UIView *view = controller.viewIfLoaded;
        CGRect frame = [bar convertRect:bar.bounds toView:view];
        if (CGRectIsEmpty(CGRectIntersection(view.bounds, frame))) return original;
        return WCDContentFloor(original, CGRectGetMinY(frame), CGRectGetMaxY(frame),
                               CGRectGetMinY(view.bounds), CGRectGetMaxY(view.bounds));
    } @finally {
        WCDPageContext = previous;
    }
}

static CGFloat WCDContentHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalContent, NO);
}
static CGFloat WCDSafeTopHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalSafeTop, NO);
}
static CGFloat WCDTranslucentHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalTranslucent, NO);
}
static CGFloat WCDPageStatusHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalPageStatus, YES);
}

static void WCDInvalidateLayout(UIViewController *controller) {
    [controller.viewIfLoaded setNeedsLayout];
    for (UIViewController *child in controller.childViewControllers) WCDInvalidateLayout(child);
    if (controller.presentedViewController) WCDInvalidateLayout(controller.presentedViewController);
}

#pragma mark - Hook Installation

static unsigned WCDInstallVisualSwitchHooks(void) {
    unsigned installed = 0;
    Class uiConfig = NSClassFromString(@"WCUIConfig");
    if (uiConfig) {
        Class uiConfigMeta = object_getClass(uiConfig);
        installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isLiquidGlassRedesignEnabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLiquidGlassEnabled,
                                      @encode(BOOL), 2, NULL);
        installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isLargeNavigationItem"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLargeNavigationItem,
                                      @encode(BOOL), 2, NULL);
        if (!WCDIsBelowIOS26()) {
            installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isCustomTabBarEnabled"),
                                          (IMP)WCDHookReturnYES, &WCDOriginalCustomTabBarEnabled,
                                          @encode(BOOL), 2, NULL);
        }
    }
    Class glassState = NSClassFromString(@"WCLiquidGlassRedesignState");
    if (glassState) {
        installed += WCDInstallMethod(glassState, sel_registerName("enabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLiquidGlassStateEnabled,
                                      @encode(BOOL), 2, NULL);
    }
    Class ftsSearchMgr = NSClassFromString(@"FTSWebSearchMgr");
    if (ftsSearchMgr) {
        installed += WCDInstallMethod(object_getClass(ftsSearchMgr), sel_registerName("isDuoNewStyleEnabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalFTSDuoNewStyleEnabled,
                                      @encode(BOOL), 2, NULL);
    }
    Class mainFrameVC = NSClassFromString(@"NewMainFrameViewController");
    if (mainFrameVC) {
        installed += WCDInstallMethod(mainFrameVC, sel_registerName("usesContactListSearchBarStyle"),
                                      (IMP)WCDHookUsesContactListSearchBarStyle, &WCDOriginalUsesContactListSearchBarStyle,
                                      @encode(BOOL), 2, NULL);
    }
    return installed;
}

static unsigned WCDInstallSoftEdgeHooks(void) {
    if (!WCDIsBelowIOS26()) return 0;
    unsigned installed = 0;
    WCDSoftEdgeViewClass = NSClassFromString(@"MMNavigationBarSoftEdgeEffectView");
    if (!WCDSoftEdgeViewClass) return 0;
    WCDBackdropLayerSelector = sel_registerName("backdropLayer");
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, @selector(initWithFrame:),
                                  (IMP)WCDHookSoftEdgeInitWithFrame, &WCDOriginalSoftEdgeInit,
                                  @encode(id), 3, @encode(CGRect));
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, @selector(layoutSubviews),
                                  (IMP)WCDHookSoftEdgeLayoutSubviews, &WCDOriginalSoftEdgeLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, sel_registerName("refreshBlurEffect"),
                                  (IMP)WCDHookSoftEdgeRefreshBlur, &WCDOriginalSoftEdgeRefresh,
                                  @encode(void), 2, NULL);
    return installed;
}

static unsigned WCDInstallLowIOSGlassHooks(void) {
    unsigned installed = 0;

    // Cross-version UI hooks (iOS 26+ uses native UIGlassEffect, iOS < 26 uses faux glass)
    WCDBarItemCustomViewClass = NSClassFromString(@"MMBarItemCustomView");
    if (WCDBarItemCustomViewClass) {
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(intrinsicContentSize),
                                      (IMP)WCDHookBarItemIntrinsicContentSize, &WCDOriginalBarItemIntrinsicSize,
                                      @encode(CGSize), 2, NULL);
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(sizeThatFits:),
                                      (IMP)WCDHookBarItemSizeThatFits, &WCDOriginalBarItemSizeThatFits,
                                      @encode(CGSize), 3, @encode(CGSize));
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(layoutSubviews),
                                      (IMP)WCDHookBarItemLayoutSubviews, &WCDOriginalBarItemLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(didMoveToSuperview),
                                      (IMP)WCDHookBarItemDidMoveToSuperview, &WCDOriginalBarItemDidMove,
                                      @encode(void), 2, NULL);
    }
    WCDRightTopMenuBtnClass = NSClassFromString(@"NewMainFrameRightTopMenuBtn");
    if (WCDRightTopMenuBtnClass) {
        installed += WCDInstallMethod(WCDRightTopMenuBtnClass, @selector(layoutSubviews),
                                      (IMP)WCDHookRightTopMenuLayout, &WCDOriginalRightTopMenuLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDRightTopMenuBtnClass, @selector(didMoveToSuperview),
                                      (IMP)WCDHookRightTopMenuDidMove, &WCDOriginalRightTopMenuDidMove,
                                      @encode(void), 2, NULL);
    }
    WCDInputToolViewBarClass = NSClassFromString(@"InputToolViewBar");
    if (WCDInputToolViewBarClass) {
        installed += WCDInstallMethod(WCDInputToolViewBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookInputToolBarLayoutSubviews, &WCDOriginalInputToolBarLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDInputToolViewBarClass, @selector(addSubview:),
                                      (IMP)WCDHookInputToolBarAddSubview, &WCDOriginalInputToolBarAddSubview,
                                      @encode(void), 3, @encode(id));
        installed += WCDInstallMethod(UIButton.class, @selector(setFrame:),
                                      (IMP)WCDHookUIButtonSetFrame, &WCDOriginalUIButtonSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }
    WCDInputToolViewClass = NSClassFromString(@"MMInputToolView");
    if (WCDInputToolViewClass) {
        installed += WCDInstallMethod(WCDInputToolViewClass, sel_registerName("growTextView:layoutDictationIconView:"),
                                      (IMP)WCDHookLayoutDictationIcon, &WCDOriginalLayoutDictationIcon,
                                      @encode(void), 4, NULL);
    }
    WCDDictationIconClass = NSClassFromString(@"MMGrowDictationIconView");
    if (WCDDictationIconClass) {
        installed += WCDInstallMethod(WCDDictationIconClass, @selector(setFrame:),
                                      (IMP)WCDHookDictationSetFrame, &WCDOriginalDictationSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }
    WCDSearchBarClass = NSClassFromString(@"WCSearchBar");
    if (WCDSearchBarClass) {
        installed += WCDInstallMethod(WCDSearchBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookSearchBarLayoutSubviews, &WCDOriginalSearchBarLayout,
                                      @encode(void), 2, NULL);
    }
    Class addFriendVC = NSClassFromString(@"AddFriendEntryViewController");
    if (addFriendVC) {
        installed += WCDInstallMethod(addFriendVC, sel_registerName("layoutDuoAdaptation"),
                                      (IMP)WCDHookAddFriendUpdateSearchBar, &WCDOriginalAddFriendUpdateSearchBar,
                                      @encode(void), 2, NULL);
    }
    if (addFriendVC) {
        installed += WCDInstallMethod(addFriendVC, sel_registerName("shouldSyncBackgroundColorToExtendedContentView"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalAddFriendSyncBackground,
                                      @encode(BOOL), 2, NULL);
    }
    struct { NSString *name; IMP replacement; IMP *original; } layoutHooks[] = {
        {@"WCWebSearchBar", (IMP)WCDHookWebSearchBarLayout, &WCDOriginalWebSearchBarLayout},
        {@"MMUISearchBar", (IMP)WCDHookLegacySearchBarLayout, &WCDOriginalLegacySearchBarLayout},
        {@"ContactsImportTableViewCell", (IMP)WCDHookContactsImportCellLayout, &WCDOriginalContactsImportCellLayout},
    };
    for (NSUInteger index = 0; index < sizeof(layoutHooks) / sizeof(layoutHooks[0]); index++) {
        installed += WCDInstallMethod(NSClassFromString(layoutHooks[index].name), @selector(layoutSubviews),
                                      layoutHooks[index].replacement, layoutHooks[index].original,
                                      @encode(void), 2, NULL);
    }
    installed += WCDInstallMethod(NSClassFromString(@"WCWebSearchBar"),
                                  sel_registerName("duoCardCapsuleStyleEnabled"),
                                  (IMP)WCDHookWebSearchCapsuleEnabled, &WCDOriginalWebSearchCapsuleEnabled,
                                  @encode(BOOL), 2, NULL);
    installed += WCDInstallMethod(WCDSearchBarClass, sel_registerName("setLeftBarButtonItem:"),
                                  (IMP)WCDHookSearchLeftItem, &WCDOriginalSearchLeftItem,
                                  @encode(void), 3, @encode(id));
    installed += WCDInstallMethod(NSClassFromString(@"WCSearchViewController"), @selector(viewDidLayoutSubviews),
                                  (IMP)WCDHookSearchScreenLayout, &WCDOriginalSearchScreenLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(UINavigationBar.class, @selector(layoutSubviews),
                                  (IMP)WCDHookNavigationBarLayout, &WCDOriginalNavBarLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(UINavigationItem.class, @selector(setRightBarButtonItems:animated:),
                                  (IMP)WCDHookSetRightBarButtonItems, &WCDOriginalSetRightBarButtonItems,
                                  @encode(void), 4, NULL);
    installed += WCDInstallMethod(UINavigationItem.class, @selector(setRightBarButtonItem:animated:),
                                  (IMP)WCDHookSetRightBarButtonItem, &WCDOriginalSetRightBarButtonItem,
                                  @encode(void), 4, NULL);
    installed += WCDInstallMethod(NSClassFromString(@"MMUIViewController"), @selector(viewDidLayoutSubviews),
                                  (IMP)WCDHookMMUIVCLayout, &WCDOriginalMMUIVCLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(UITableView.class, @selector(layoutSubviews),
                                  (IMP)WCDHookTableViewLayout, &WCDOriginalTableViewLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(NSClassFromString(@"VerticalWebSearch"), sel_registerName("associateSearchBarWith:"),
                                  (IMP)WCDHookBrandSearchHeader, &WCDOriginalBrandSearchHeader,
                                  @encode(id), 3, @encode(id));
    installed += WCDInstallMethod(WCDSearchBarClass, sel_registerName("searchBoxGlassProgressValue"),
                                  (IMP)WCDHookSearchBackdropProgress, &WCDOriginalSearchBackdropProgress,
                                  @encode(CGFloat), 2, NULL);
    installed += WCDInstallMethod(addFriendVC, sel_registerName("redesignListBackgroundColor"),
                                  (IMP)WCDHookAddFriendListColor, &WCDOriginalAddFriendListColor,
                                  @encode(id), 2, NULL);
    installed += WCDInstallMethod(addFriendVC, sel_registerName("navigationBarBackgroundColor"),
                                  (IMP)WCDHookAddFriendNavigationColor, &WCDOriginalAddFriendNavigationColor,
                                  @encode(id), 2, NULL);
    installed += WCDInstallMethod(UIView.class, @selector(forwardingTargetForSelector:),
                                  (IMP)WCDHookUIViewForwardingTarget, &WCDOriginalUIViewForwardingTarget,
                                  @encode(id), 3, @encode(SEL));

    WCDTabBarClass = NSClassFromString(@"MMTabBar");
    if (WCDTabBarClass) {
        installed += WCDInstallMethod(WCDTabBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookTabBarLayoutSubviews, &WCDOriginalTabBarLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDTabBarClass, @selector(setSelectedItem:),
                                      (IMP)WCDHookTabBarSetSelectedItem, &WCDOriginalTabBarSetSelectedItem,
                                      @encode(void), 3, @encode(id));
    }

    if (!WCDIsBelowIOS26()) {
        installed += WCDInstallMethod(NSClassFromString(@"WCGlassEffectView"), @selector(layoutSubviews),
                                      (IMP)WCDHookNativeGlassLayout, &WCDOriginalNativeGlassLayout,
                                      @encode(void), 2, NULL);
        return installed;
    }

    Class sidebarHelper = object_getClass(NSClassFromString(@"ChatBotTransitionAnimatorHelper"));
    SEL snapshot = sel_registerName("buildFakeSnapshotImageWithContent:navBarSnapshot:navBarFrame:tabBarSnapshot:pageWidth:pageHeight:");
    Method snapshotMethod = class_getInstanceMethod(sidebarHelper, snapshot);
    if (WCDMethodMatches(snapshotMethod, @encode(id), 8, NULL)) {
        const char *types[] = {@encode(id), @encode(id), @encode(CGRect), @encode(id), @encode(CGFloat), @encode(CGFloat)};
        BOOL matches = YES;
        for (unsigned index = 0; index < sizeof(types) / sizeof(types[0]); index++) {
            char actual[128];
            method_getArgumentType(snapshotMethod, index + 2, actual, sizeof(actual));
            if (strcmp(actual, types[index])) matches = NO;
        }
        if (matches) {
            installed += WCDInstallMethod(sidebarHelper, snapshot, (IMP)WCDHookSidebarSnapshot,
                                          &WCDOriginalSidebarSnapshot, @encode(id), 8, NULL);
        }
    }
    if (WCDOriginalSidebarSnapshot) {
        installed += WCDInstallMethod(NSClassFromString(@"ChatBotPushAnimator"), @selector(animateTransition:),
                                      (IMP)WCDHookSidebarPush, &WCDOriginalSidebarPush,
                                      @encode(void), 3, @encode(id));
    }

    Class miniTaskUtil = object_getClass(NSClassFromString(@"MiniTaskUIUtil"));
    SEL combine = sel_registerName("combineViewSnapshotImage:withTabBarSnapshot:withAutoGenFakeNavBar:canvasSize:");
    Method combineMethod = class_getInstanceMethod(miniTaskUtil, combine);
    if (WCDMethodMatches(combineMethod, @encode(id), 6, NULL)) {
        const char *types[] = {@encode(id), @encode(id), @encode(BOOL), @encode(CGSize)};
        BOOL matches = YES;
        for (unsigned index = 0; index < sizeof(types) / sizeof(types[0]); index++) {
            char actual[128];
            method_getArgumentType(combineMethod, index + 2, actual, sizeof(actual));
            if (strcmp(actual, types[index])) matches = NO;
        }
        if (matches) {
            installed += WCDInstallMethod(miniTaskUtil, combine, (IMP)WCDHookMiniTaskSnapshot,
                                          &WCDOriginalMiniTaskSnapshot, @encode(id), 6, NULL);
        }
    }
    if (WCDOriginalMiniTaskSnapshot) {
        installed += WCDInstallMethod(NSClassFromString(@"MiniTaskListVCPushAnimiatedTransitioning"),
                                      @selector(animateTransition:), (IMP)WCDHookMiniTaskPush,
                                      &WCDOriginalMiniTaskPush, @encode(void), 3, @encode(id));
    }

    // iOS < 26 fallback glass surfaces
    WCDFallbackContainerClass = NSClassFromString(@"WCGlassEffectFallbackContainerView");
    if (WCDFallbackContainerClass) {
        WCDContentViewsSelector = sel_registerName("contentViews");
        installed += WCDInstallMethod(WCDFallbackContainerClass, @selector(layoutSubviews),
                                      (IMP)WCDHookFallbackLayoutSubviews, &WCDOriginalFallbackLayout,
                                      @encode(void), 2, NULL);
    }

    SEL factorySel = sel_registerName("glassEffectViewWithContentView:style:cornerRadius:tintColor:interactive:");
    installed += WCDInstallMethod(object_getClass(UIView.class), factorySel,
                                  (IMP)WCDHookGlassEffectFactory, &WCDOriginalGlassFactory,
                                  @encode(id), 7, NULL);

    WCDBizGlassViewClass = NSClassFromString(@"BizLiquidGlassBGView");
    if (WCDBizGlassViewClass) {
        WCDBizGlassEffectViewSelector = sel_registerName("effectView");
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(init),
                                      (IMP)WCDHookBizGlassInit, &WCDOriginalBizGlassInit,
                                      @encode(id), 2, NULL);
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(layoutSubviews),
                                      (IMP)WCDHookBizGlassLayout, &WCDOriginalBizGlassLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(setFrame:),
                                      (IMP)WCDHookBizGlassSetFrame, &WCDOriginalBizGlassSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }

    return installed;
}

static unsigned WCDInstallLayoutHooks(void) {
    if (!WCDIsBelowIOS26()) return 0;
    unsigned installed = 0;
    WCDUiUtil = NSClassFromString(@"UiUtil");
    if (WCDUiUtil) {
        WCDHasMainWindow = WCDMethodMatches(class_getClassMethod(WCDUiUtil, sel_registerName("mainWindow")),
                                            @encode(id), 2, NULL);
        installed += WCDInstallMethod(object_getClass(WCDUiUtil), sel_registerName("statusBarHeight:"),
                                      (IMP)WCDStatusHeight, &WCDOriginalStatus,
                                      @encode(CGFloat), 3, @encode(NSInteger));
    }
    Class base = NSClassFromString(@"MMUIViewController");
    if (base) {
        struct { const char *name; IMP replacement; IMP *original; } hooks[] = {
            {"getContentViewY", (IMP)WCDContentHeight, &WCDOriginalContent},
            {"getSafeTopInset", (IMP)WCDSafeTopHeight, &WCDOriginalSafeTop},
            {"getContentViewYforTranslucentNaviBar", (IMP)WCDTranslucentHeight, &WCDOriginalTranslucent},
            {"statusBarHeight", (IMP)WCDPageStatusHeight, &WCDOriginalPageStatus},
        };
        for (unsigned i = 0; i < sizeof(hooks) / sizeof(hooks[0]); i++) {
            installed += WCDInstallMethod(base, sel_registerName(hooks[i].name), hooks[i].replacement,
                                          hooks[i].original, @encode(CGFloat), 2, NULL);
        }
    }
    return installed;
}

static void WCDInstallAllHooks(void) {
    unsigned visualCount = WCDInstallVisualSwitchHooks();
    unsigned softEdgeCount = WCDInstallSoftEdgeHooks();
    unsigned glassCount = WCDInstallLowIOSGlassHooks();
    unsigned layoutCount = WCDInstallLayoutHooks();
    if (visualCount || softEdgeCount || glassCount || layoutCount) {
        NSLog(@"[WCDuoStyle] installed hooks: visual=%u softEdge=%u lowIOSGlass=%u layout=%u",
              visualCount, softEdgeCount, glassCount, layoutCount);
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                WCDCleanExistingViews(window);
                WCDInvalidateLayout(window.rootViewController);
            }
        }
    }
}

__attribute__((constructor)) static void WCDStart(void) {
    if (strcmp(getprogname(), "WeChat")) return;
    @autoreleasepool {
        WCDInstallVisualSwitchHooks();
        WCDInstallSoftEdgeHooks();
        WCDInstallLowIOSGlassHooks();
        WCDInstallLayoutHooks();

        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                                          UIApplicationDidBecomeActiveNotification]) {
            [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                            usingBlock:^(__unused NSNotification *notification) { WCDInstallAllHooks(); }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateInactive) {
                WCDInstallAllHooks();
            }
        });
    }
}
