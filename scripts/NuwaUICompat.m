// SPDX-License-Identifier: BSD-2-Clause-Patent
// SpringBoard-only UI & display compatibility layer for Xiaomi 13 Pro (nuwa, 1440x3200 @3x)
// on iOS 27.0.1 (24A446 / V57AP).
//
// Active modules:
//   1. Native fullscreen for third-party apps (bypass SBApplication classic mode letterboxing).
//   2. Uniform display corner radius matching ADT (136/3 pt = 45.33 pt, continuous squircle ~207.9 px footprint).
//   3. Landscape Notification Center (CoverSheet): hide misplaced portrait fakeStatusBar and SBStatusBarWindow (Option A).
//
// Boot-arg escape hatch: nuwa-ui-compat=0 disables injection in XNU kern_exec.c / mac_base.c.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dispatch/dispatch.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <fcntl.h>
#import <stdarg.h>
#import <stdio.h>
#import <string.h>
#import <unistd.h>

static const char kNuwaLogPath[] = "/tmp/nuwa-ui-compat.log";
static const CGFloat kNuwaFallbackCornerRadius = (136.0 / 3.0);

static void nuwaLog(const char *fmt, ...) __printflike(1, 2);
static void nuwaLog(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (n <= 0) {
        return;
    }
    size_t len = (size_t)n < sizeof(buf) ? (size_t)n : sizeof(buf) - 1;
    int fd = open(kNuwaLogPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        (void)write(fd, buf, len);
        (void)write(fd, "\n", 1);
        close(fd);
    }
}

static BOOL nuwaSwizzleInstance(const char *className, const char *selName, IMP newImp, IMP *origOut, BOOL *guard) {
    if (*guard) {
        return YES;
    }
    Class cls = objc_getClass(className);
    if (cls == Nil) {
        return NO;
    }
    SEL sel = sel_registerName(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        return NO;
    }
    *origOut = method_setImplementation(m, newImp);
    *guard = YES;
    nuwaLog("hooked -[%s %s] (orig=%p)", className, selName, (void *)*origOut);
    return YES;
}

static id nuwaGetObj(id obj, const char *selName) {
    if (obj == nil) {
        return nil;
    }
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static NSInteger nuwaGetInteger(id obj, const char *selName, NSInteger fallback) {
    if (obj == nil) {
        return fallback;
    }
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) {
        return fallback;
    }
    return ((NSInteger (*)(id, SEL))objc_msgSend)(obj, sel);
}

static CGRect nuwaGetRect(id obj, const char *selName) {
    if (obj == nil) {
        return CGRectZero;
    }
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) {
        return CGRectZero;
    }
    return ((CGRect (*)(id, SEL))objc_msgSend)(obj, sel);
}

static CGFloat nuwaGetCGFloat(id obj, const char *selName, CGFloat fallback) {
    if (obj == nil) {
        return fallback;
    }
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) {
        return fallback;
    }
    return ((CGFloat (*)(id, SEL))objc_msgSend)(obj, sel);
}

static void nuwaSetBOOL(id obj, const char *selName, BOOL val) {
    if (obj == nil) {
        return;
    }
    SEL sel = sel_registerName(selName);
    if ([obj respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, sel, val);
    }
}

static void nuwaSetCGFloat(id obj, const char *selName, CGFloat val) {
    if (obj == nil) {
        return;
    }
    SEL sel = sel_registerName(selName);
    if ([obj respondsToSelector:sel]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(obj, sel, val);
    }
}

static id nuwaGetIvarObj(id obj, const char *ivarName) {
    if (obj == nil) {
        return nil;
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(obj), ivarName);
    if (ivar == NULL) {
        return nil;
    }
    return object_getIvar(obj, ivar);
}

// ---------------------------------------------------------------------------
// Module 1: Third-party Apps Native Fullscreen (No Black Bars)
// ---------------------------------------------------------------------------
static BOOL gHookSBAppBypass = NO;
static IMP gOrigSBAppBypass = NULL;

static BOOL gHookSBAppClassicMode = NO;
static IMP gOrigSBAppClassicMode = NULL;

static BOOL gHookSBAppScaledFullScreen = NO;
static IMP gOrigSBAppScaledFullScreen = NULL;

static BOOL hook_SBApp_bypassesClassicMode(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return YES;
}

static NSInteger hook_SBApp_classicMode(id self, SEL _cmd) {
    NSInteger orig = gOrigSBAppClassicMode ? ((NSInteger (*)(id, SEL))gOrigSBAppClassicMode)(self, _cmd) : 0;
    return orig > 0 ? 0 : orig;
}

static BOOL hook_SBApp_isClassicAppScaledFullScreen(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return YES;
}

// ---------------------------------------------------------------------------
// Module 2: Uniform Corner Radius (136/3 pt = 45.33 pt from ADT across Portrait/Landscape)
// ---------------------------------------------------------------------------
static BOOL gHookUIScreenCornerIgnoringZoom = NO;
static IMP gOrigUIScreenCornerIgnoringZoom = NULL;

static BOOL gHookFluidSwitcherCorner = NO;
static IMP gOrigFluidSwitcherCorner = NULL;

static BOOL gHookPlatformMetricsCorner = NO;
static IMP gOrigPlatformMetricsCorner = NULL;

static BOOL gHookPlatformMetricsCornerIgnoringZoom = NO;
static IMP gOrigPlatformMetricsCornerIgnoringZoom = NULL;

static CGFloat nuwaTargetCornerRadius(void) {
    @try {
        Class screenCls = objc_getClass("UIScreen");
        if (screenCls != Nil) {
            SEL mainSel = sel_registerName("mainScreen");
            if (class_getClassMethod(screenCls, mainSel) != NULL) {
                id mainScreen = ((id (*)(Class, SEL))objc_msgSend)(screenCls, mainSel);
                CGFloat r = nuwaGetCGFloat(mainScreen, "_displayCornerRadius", 0.0);
                if (r > 0.0 && r < 50.0) {
                    return r;
                }
            }
        }
    } @catch (id exc) {
        (void)exc;
    }
    return kNuwaFallbackCornerRadius;
}

static CGFloat hook_UIScreen_displayCornerRadiusIgnoringZoom(id self, SEL _cmd) {
    CGFloat r = nuwaGetCGFloat(self, "_displayCornerRadius", 0.0);
    if (r > 0.0) {
        return r;
    }
    return gOrigUIScreenCornerIgnoringZoom ? ((CGFloat (*)(id, SEL))gOrigUIScreenCornerIgnoringZoom)(self, _cmd) : kNuwaFallbackCornerRadius;
}

static CGFloat hook_SBFluidSwitcher_displayCornerRadius(id self, SEL _cmd) {
    CGFloat orig = gOrigFluidSwitcherCorner ? ((CGFloat (*)(id, SEL))gOrigFluidSwitcherCorner)(self, _cmd) : 0.0;
    return orig > 0.0 ? nuwaTargetCornerRadius() : orig;
}

static CGFloat hook_SBSAPlatformMetrics_displayCornerRadius(id self, SEL _cmd) {
    CGFloat orig = gOrigPlatformMetricsCorner ? ((CGFloat (*)(id, SEL))gOrigPlatformMetricsCorner)(self, _cmd) : 0.0;
    return orig > 0.0 ? nuwaTargetCornerRadius() : orig;
}

static CGFloat hook_SBSAPlatformMetrics_displayCornerRadiusIgnoringZoom(id self, SEL _cmd) {
    CGFloat orig = gOrigPlatformMetricsCornerIgnoringZoom ? ((CGFloat (*)(id, SEL))gOrigPlatformMetricsCornerIgnoringZoom)(self, _cmd) : 0.0;
    return orig > 0.0 ? nuwaTargetCornerRadius() : orig;
}

// ---------------------------------------------------------------------------
// Module 3: Landscape Notification Center (CoverSheet, Option A)
// ---------------------------------------------------------------------------
static BOOL gHookCSViewLayoutFakeStatusBar = NO;
static IMP gOrigCSViewLayoutFakeStatusBar = NULL;

static BOOL gHookCSVCUpdateStatusBar = NO;
static IMP gOrigCSVCUpdateStatusBar = NULL;

static BOOL gHookCSVCIsFakeStatusBarEnabled = NO;
static IMP gOrigCSVCIsFakeStatusBarEnabled = NULL;

static BOOL gHookCSVCViewWillDisappear = NO;
static IMP gOrigCSVCViewWillDisappear = NULL;

static BOOL gHookCSVCViewDidDisappear = NO;
static IMP gOrigCSVCViewDidDisappear = NULL;

static BOOL gNuwaHidStatusBarWindow = NO;
static int gSBWinLogCount = 0;
static BOOL gLoggedLandscapeSnapshot = NO;

static BOOL nuwaIsLandscapeOrientation(NSInteger o) {
    return (o == 3 || o == 4);
}

static BOOL nuwaIsLandscapeView(id view) {
    if (view == nil) {
        return NO;
    }
    CGRect bounds = nuwaGetRect(view, "bounds");
    if (CGRectGetWidth(bounds) > CGRectGetHeight(bounds)) {
        return YES;
    }
    id win = nuwaGetObj(view, "window");
    if (win != nil) {
        if (nuwaIsLandscapeOrientation(nuwaGetInteger(win, "interfaceOrientation", 0))) {
            return YES;
        }
        id scene = nuwaGetObj(win, "windowScene");
        if (nuwaIsLandscapeOrientation(nuwaGetInteger(scene, "interfaceOrientation", 0))) {
            return YES;
        }
    }
    return NO;
}

static void nuwaLogLandscapeSnapshotOnce(id coverSheetView, id fakeSB, id fakeWrapper) {
    if (gLoggedLandscapeSnapshot) {
        return;
    }
    gLoggedLandscapeSnapshot = YES;
    CGRect csBounds = nuwaGetRect(coverSheetView, "bounds");
    id win = nuwaGetObj(coverSheetView, "window");
    NSInteger winOrient = nuwaGetInteger(win, "interfaceOrientation", -1);
    id scene = nuwaGetObj(win, "windowScene");
    NSInteger sceneOrient = nuwaGetInteger(scene, "interfaceOrientation", -1);
    CGRect sbFrame = nuwaGetRect(fakeSB, "frame");
    CGRect wrapFrame = nuwaGetRect(fakeWrapper, "frame");
    nuwaLog("landscape CoverSheet snapshot: bounds={%.1f,%.1f %.1fx%.1f} winOrient=%ld sceneOrient=%ld fakeSB=%s{%.1f,%.1f %.1fx%.1f} wrapper=%s{%.1f,%.1f %.1fx%.1f}",
            csBounds.origin.x, csBounds.origin.y, csBounds.size.width, csBounds.size.height,
            (long)winOrient, (long)sceneOrient,
            fakeSB ? object_getClassName(fakeSB) : "nil",
            sbFrame.origin.x, sbFrame.origin.y, sbFrame.size.width, sbFrame.size.height,
            fakeWrapper ? object_getClassName(fakeWrapper) : "nil",
            wrapFrame.origin.x, wrapFrame.origin.y, wrapFrame.size.width, wrapFrame.size.height);

    Class appCls = objc_getClass("UIApplication");
    if (appCls == Nil) {
        return;
    }
    SEL sharedSel = sel_registerName("sharedApplication");
    if (class_getClassMethod(appCls, sharedSel) == NULL) {
        return;
    }
    id app = ((id (*)(Class, SEL))objc_msgSend)(appCls, sharedSel);
    id windows = nuwaGetObj(app, "windows");
    if (![windows isKindOfClass:[NSArray class]]) {
        return;
    }
    for (id w in (NSArray *)windows) {
        BOOL hidden = NO;
        SEL hiddenSel = sel_registerName("isHidden");
        if ([w respondsToSelector:hiddenSel]) {
            hidden = ((BOOL (*)(id, SEL))objc_msgSend)(w, hiddenSel);
        }
        if (hidden) {
            continue;
        }
        CGRect wf = nuwaGetRect(w, "frame");
        CGFloat wl = nuwaGetCGFloat(w, "windowLevel", 0.0);
        NSInteger wo = nuwaGetInteger(w, "interfaceOrientation", -1);
        nuwaLog("  visible window: %s frame={%.1f,%.1f %.1fx%.1f} level=%.1f orient=%ld",
                object_getClassName(w), wf.origin.x, wf.origin.y, wf.size.width, wf.size.height,
                wl, (long)wo);
    }
}

static void nuwaSetStatusBarWindowHidden(BOOL hide) {
    @try {
        if (!hide && !gNuwaHidStatusBarWindow) {
            return;
        }
        Class appCls = objc_getClass("UIApplication");
        if (appCls == Nil) {
            return;
        }
        SEL sharedSel = sel_registerName("sharedApplication");
        if (class_getClassMethod(appCls, sharedSel) == NULL) {
            return;
        }
        id app = ((id (*)(Class, SEL))objc_msgSend)(appCls, sharedSel);
        id windows = nuwaGetObj(app, "windows");
        if (![windows isKindOfClass:[NSArray class]]) {
            return;
        }
        if (hide) {
            BOOL hidAny = NO;
            for (id w in (NSArray *)windows) {
                const char *clsName = object_getClassName(w);
                if (clsName != NULL && strcmp(clsName, "SBStatusBarWindow") == 0) {
                    NSInteger orient = nuwaGetInteger(w, "interfaceOrientation", -1);
                    if (orient == 1) {
                        nuwaSetCGFloat(w, "setAlpha:", 0.0);
                        hidAny = YES;
                    }
                }
            }
            if (hidAny && !gNuwaHidStatusBarWindow) {
                gNuwaHidStatusBarWindow = YES;
                if (gSBWinLogCount < 4) {
                    gSBWinLogCount++;
                    nuwaLog("hid portrait SBStatusBarWindow in landscape CoverSheet");
                }
            }
        } else {
            for (id w in (NSArray *)windows) {
                const char *clsName = object_getClassName(w);
                if (clsName != NULL && strcmp(clsName, "SBStatusBarWindow") == 0) {
                    nuwaSetCGFloat(w, "setAlpha:", 1.0);
                }
            }
            gNuwaHidStatusBarWindow = NO;
            if (gSBWinLogCount < 4) {
                gSBWinLogCount++;
                nuwaLog("restored SBStatusBarWindow alpha=1.0");
            }
        }
    } @catch (id exc) {
        nuwaLog("exception in nuwaSetStatusBarWindowHidden(%d): %p", hide ? 1 : 0, (__bridge void *)exc);
    }
}

static void nuwaApplyFakeStatusBarVisibility(id coverSheetView, BOOL isLandscape) {
    if (coverSheetView == nil) {
        return;
    }
    @try {
        id fakeSB = nuwaGetIvarObj(coverSheetView, "_fakeStatusBar");
        if (fakeSB == nil) {
            fakeSB = nuwaGetObj(coverSheetView, "fakeStatusBar");
        }
        id fakeWrapper = nuwaGetIvarObj(coverSheetView, "_fakeStatusBarWrapperView");

        if (isLandscape) {
            nuwaLogLandscapeSnapshotOnce(coverSheetView, fakeSB, fakeWrapper);
            if (fakeSB != nil) {
                nuwaSetBOOL(fakeSB, "setHidden:", YES);
                nuwaSetCGFloat(fakeSB, "setAlpha:", 0.0);
            }
            if (fakeWrapper != nil) {
                nuwaSetBOOL(fakeWrapper, "setHidden:", YES);
            }
        } else {
            if (fakeSB != nil) {
                nuwaSetBOOL(fakeSB, "setHidden:", NO);
                nuwaSetCGFloat(fakeSB, "setAlpha:", 1.0);
            }
            if (fakeWrapper != nil) {
                nuwaSetBOOL(fakeWrapper, "setHidden:", NO);
            }
        }
        nuwaSetStatusBarWindowHidden(isLandscape);
    } @catch (id exc) {
        nuwaLog("exception in fakeStatusBar visibility: %p", (__bridge void *)exc);
    }
}

static void hook_CSCoverSheetView_layoutFakeStatusBar(id self, SEL _cmd) {
    if (gOrigCSViewLayoutFakeStatusBar) {
        ((void (*)(id, SEL))gOrigCSViewLayoutFakeStatusBar)(self, _cmd);
    }
    @try {
        nuwaApplyFakeStatusBarVisibility(self, nuwaIsLandscapeView(self));
    } @catch (id exc) {
        (void)exc;
    }
}

static void hook_CSCoverSheetVC_updateStatusBar(id self, SEL _cmd) {
    if (gOrigCSVCUpdateStatusBar) {
        ((void (*)(id, SEL))gOrigCSVCUpdateStatusBar)(self, _cmd);
    }
    @try {
        id csView = nuwaGetObj(self, "viewIfLoaded");
        if (csView != nil) {
            BOOL landscape = nuwaIsLandscapeView(csView) ||
                             nuwaIsLandscapeOrientation(nuwaGetInteger(self, "interfaceOrientation", 0));
            nuwaApplyFakeStatusBarVisibility(csView, landscape);
        }
    } @catch (id exc) {
        (void)exc;
    }
}

static BOOL hook_CSCoverSheetVC_isFakeStatusBarEnabled(id self, SEL _cmd) {
    BOOL orig = gOrigCSVCIsFakeStatusBarEnabled ? ((BOOL (*)(id, SEL))gOrigCSVCIsFakeStatusBarEnabled)(self, _cmd) : NO;
    if (!orig) {
        return NO;
    }
    @try {
        if (nuwaIsLandscapeOrientation(nuwaGetInteger(self, "interfaceOrientation", 0))) {
            return NO;
        }
        id csView = nuwaGetObj(self, "viewIfLoaded");
        if (csView != nil && nuwaIsLandscapeView(csView)) {
            return NO;
        }
    } @catch (id exc) {
        (void)exc;
    }
    return YES;
}

static void hook_CSCoverSheetVC_viewWillDisappear(id self, SEL _cmd, BOOL animated) {
    if (gOrigCSVCViewWillDisappear) {
        ((void (*)(id, SEL, BOOL))gOrigCSVCViewWillDisappear)(self, _cmd, animated);
    }
    @try {
        nuwaSetStatusBarWindowHidden(NO);
    } @catch (id exc) {
        (void)exc;
    }
}

static void hook_CSCoverSheetVC_viewDidDisappear(id self, SEL _cmd, BOOL animated) {
    if (gOrigCSVCViewDidDisappear) {
        ((void (*)(id, SEL, BOOL))gOrigCSVCViewDidDisappear)(self, _cmd, animated);
    }
    @try {
        nuwaSetStatusBarWindowHidden(NO);
    } @catch (id exc) {
        (void)exc;
    }
}

static void nuwaInstallAllHooks(const char *phase) {
    @try {
        BOOL a = nuwaSwizzleInstance("SBApplication", "_bypassesClassicMode",
                                     (IMP)hook_SBApp_bypassesClassicMode, &gOrigSBAppBypass, &gHookSBAppBypass);
        BOOL b = nuwaSwizzleInstance("SBApplication", "_classicMode",
                                     (IMP)hook_SBApp_classicMode, &gOrigSBAppClassicMode, &gHookSBAppClassicMode);
        BOOL c = nuwaSwizzleInstance("SBApplication", "isClassicAppScaledWithAspectRatioCloseEnoughToBeTreatedAsFullScreen",
                                     (IMP)hook_SBApp_isClassicAppScaledFullScreen, &gOrigSBAppScaledFullScreen, &gHookSBAppScaledFullScreen);

        BOOL d = nuwaSwizzleInstance("UIScreen", "_displayCornerRadiusIgnoringZoom",
                                     (IMP)hook_UIScreen_displayCornerRadiusIgnoringZoom, &gOrigUIScreenCornerIgnoringZoom, &gHookUIScreenCornerIgnoringZoom);
        BOOL e = nuwaSwizzleInstance("SBFluidSwitcherViewController", "displayCornerRadius",
                                     (IMP)hook_SBFluidSwitcher_displayCornerRadius, &gOrigFluidSwitcherCorner, &gHookFluidSwitcherCorner);
        BOOL f = nuwaSwizzleInstance("SBSAPlatformMetricsContext", "displayCornerRadius",
                                     (IMP)hook_SBSAPlatformMetrics_displayCornerRadius, &gOrigPlatformMetricsCorner, &gHookPlatformMetricsCorner);
        BOOL g = nuwaSwizzleInstance("SBSAPlatformMetricsContext", "displayCornerRadiusIgnoringZoom",
                                     (IMP)hook_SBSAPlatformMetrics_displayCornerRadiusIgnoringZoom, &gOrigPlatformMetricsCornerIgnoringZoom, &gHookPlatformMetricsCornerIgnoringZoom);

        BOOL h = nuwaSwizzleInstance("CSCoverSheetView", "_layoutFakeStatusBar",
                                     (IMP)hook_CSCoverSheetView_layoutFakeStatusBar, &gOrigCSViewLayoutFakeStatusBar, &gHookCSViewLayoutFakeStatusBar);
        BOOL i = nuwaSwizzleInstance("CSCoverSheetViewController", "_updateStatusBar",
                                     (IMP)hook_CSCoverSheetVC_updateStatusBar, &gOrigCSVCUpdateStatusBar, &gHookCSVCUpdateStatusBar);
        BOOL j = nuwaSwizzleInstance("CSCoverSheetViewController", "_isFakeStatusBarEnabled",
                                     (IMP)hook_CSCoverSheetVC_isFakeStatusBarEnabled, &gOrigCSVCIsFakeStatusBarEnabled, &gHookCSVCIsFakeStatusBarEnabled);
        BOOL k = nuwaSwizzleInstance("CSCoverSheetViewController", "viewWillDisappear:",
                                     (IMP)hook_CSCoverSheetVC_viewWillDisappear, &gOrigCSVCViewWillDisappear, &gHookCSVCViewWillDisappear);
        BOOL l = nuwaSwizzleInstance("CSCoverSheetViewController", "viewDidDisappear:",
                                     (IMP)hook_CSCoverSheetVC_viewDidDisappear, &gOrigCSVCViewDidDisappear, &gHookCSVCViewDidDisappear);

        os_log(OS_LOG_DEFAULT, "[nuwa-ui-compat] install(%{public}s): SBApp=%d/%d/%d corner=%d/%d/%d/%d coverSheet=%d/%d/%d/%d/%d targetRadius=%.2f",
               phase, a, b, c, d, e, f, g, h, i, j, k, l, nuwaTargetCornerRadius());
        nuwaLog("install(%s): SBApp=%d/%d/%d corner=%d/%d/%d/%d coverSheet=%d/%d/%d/%d/%d targetRadius=%.2f",
                phase, a, b, c, d, e, f, g, h, i, j, k, l, nuwaTargetCornerRadius());
    } @catch (id exc) {
        nuwaLog("exception in install(%s): %p", phase, (__bridge void *)exc);
    }
}

__attribute__((constructor))
static void nuwaUICompatInit(void) {
    const char *prog = getprogname();
    if (prog == NULL || strcmp(prog, "SpringBoard") != 0) {
        return;
    }
    nuwaLog("loaded into %s (pid=%d)", prog, (int)getpid());
    dispatch_async(dispatch_get_main_queue(), ^{
        nuwaInstallAllHooks("main");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        nuwaInstallAllHooks("delayed-2s");
    });
}
