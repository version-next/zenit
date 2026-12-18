// In-process AppKit regression: no global CGEvents, input-source changes, or
// timing sleeps. The real bridge/pump runs against a deterministic input
// context; the client document is advanced only at the SDK dispatch boundary.
#import "../window_bridge.m"
#include "empty_a11y.inc"
#include "no_render_copy.inc"
#include <assert.h>
#import <objc/runtime.h>

// The one thing this test takes from outside its process is application activation. Real
// NSEvents are routed by it: AppKit swallows the first click on an inactive application and
// no window of it is key. Activation belongs to the GUI session, so another application, a
// system alert or a second GUI test can take it at any moment (the native tests therefore run
// one at a time, see build.zig). It is a precondition, kept apart from the assertions about
// the bridge: each section first makes sure the application is active, and an assertion that
// fails while it is not says so.
static NSString *frontmostApplicationName(void) {
    return NSWorkspace.sharedWorkspace.frontmostApplication.localizedName ?: @"unknown";
}
static void failedAssertion(const char *expression, const char *function, int line) {
    fprintf(stderr, "Assertion failed: (%s), function %s, file input_pump_test.m, line %d.\n", expression, function, line);
    if (NSApp && !NSApp.active)
        fprintf(stderr, "NOTE: this application was not active at that point (frontmost: %s). Real-event routing "
                        "needs activation; this is the GUI session's state, not the bridge's.\n",
                frontmostApplicationName().UTF8String);
    abort();
}
#undef assert
#define assert(e) ((e) ? (void)0 : failedAssertion(#e, __func__, __LINE__))

static void requireActiveApplication(const char *section) {
    if (NSApp.active) return;
    [[NSRunningApplication currentApplication] activateWithOptions:
        NSApplicationActivateIgnoringOtherApps | NSApplicationActivateAllWindows];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!NSApp.active && deadline.timeIntervalSinceNow > 0) pumpAppEventsWithTimeout(10);
    if (NSApp.active) return;
    fprintf(stderr, "FAIL: OS activation precondition before %s: the GUI session keeps %s frontmost\n",
            section, frontmostApplicationName().UTF8String);
    exit(2);
}
#define SECTION(call) do { requireActiveApplication(#call); call; } while (0)

static NSMutableString *document;
static BOOL liveFrameEnabled;
static BOOL textOffsetsUnavailable;
static BOOL reverseTextOffsetsUnavailable;
static NSRect liveFrame;
static uint32_t queriedStart, queriedEnd;
uint64_t zenit_text_input_length(uint32_t wid) { return document.length; }
int zenit_text_input_copy(uint32_t wid, uint64_t start, char *buf, int len) {
    NSData *bytes = [document dataUsingEncoding:NSUTF8StringEncoding];
    if (start > bytes.length) return 0;
    NSUInteger count = MIN((NSUInteger)len, bytes.length - start);
    memcpy(buf, (const char *)bytes.bytes + start, count);
    return (int)count;
}
int zenit_text_input_selection(uint32_t wid, uint32_t *start, uint32_t *end, uint32_t *caret) {
    *start = *end = *caret = (uint32_t)document.length;
    return 1;
}
int zenit_text_input_frame(uint32_t wid, uint32_t start, uint32_t end,
                           float *x, float *y, float *width, float *height) {
    if (!liveFrameEnabled) return 0;
    queriedStart = start;
    queriedEnd = end;
    *x = liveFrame.origin.x; *y = liveFrame.origin.y;
    *width = liveFrame.size.width; *height = liveFrame.size.height;
    return 1;
}
int zenit_text_input_range_at_point(uint32_t wid, float x, float y,
                                    uint32_t *start, uint32_t *end) { return 0; }
uint64_t zenit_text_input_utf16_for_utf8(uint32_t wid, uint64_t offset) { return reverseTextOffsetsUnavailable ? ZENIT_TEXT_OFFSET_INVALID : offset; }
uint64_t zenit_text_input_utf8_for_utf16(uint32_t wid, uint64_t offset) { return textOffsetsUnavailable ? ZENIT_TEXT_OFFSET_INVALID : offset; }

@interface PumpInputContext : NSTextInputContext
@property NSUInteger calls;
@property BOOL compose;
@property (strong) NSMutableArray<NSNumber *> *selections;
@end
@implementation PumpInputContext
- (BOOL)handleEvent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) return NO;
    self.calls++;
    [self.selections addObject:@(self.client.selectedRange.location)];
    if (self.compose) {
        [self.client setMarkedText:event.characters selectedRange:NSMakeRange(1, 0)
                  replacementRange:NSMakeRange(NSNotFound, 0)];
    } else {
        [self.client insertText:event.characters replacementRange:NSMakeRange(NSNotFound, 0)];
    }
    return YES;
}
@end

static NSEvent *key(WindowWrapper *w, NSString *text, unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:w.window.windowNumber context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
}
static NSEvent *click(WindowWrapper *w, NSEventType type) {
    return [NSEvent mouseEventWithType:type location:NSMakePoint(120, 120)
        modifierFlags:0 timestamp:0 windowNumber:w.window.windowNumber context:nil
        eventNumber:0 clickCount:1 pressure:1];
}
static NSEvent *systemKey(unsigned short code) {
    // IMK consumes the low-level keyboard payload. keyEventWithType: alone
    // has no CGEvent and exercises AppKit's literal fallback instead.
    CGEventRef raw = CGEventCreateKeyboardEvent(NULL, code, true);
    CGEventSetFlags(raw, 0);
    NSEvent *event = [NSEvent eventWithCGEvent:raw];
    CFRelease(raw);
    return event;
}
static void enqueue(NSArray<NSEvent *> *events) {
    for (NSEvent *event in events.reverseObjectEnumerator) [NSApp postEvent:event atStart:YES];
}
static void dispatchToClient(WindowWrapper *w) {
    // This models SDK -> Cx: clicking enables the logical text client, and
    // applying text updates the selection queried by the next native key.
    if (w.mouseButtonQueue.count) macos_set_text_input_enabled((__bridge void *)w, 1);
    for (ZenitTextEventPacket *packet in w.inputTextQueue) [document appendString:packet.text];
    [w.mouseButtonQueue removeAllObjects];
    [w.mouseMoveQueue removeAllObjects];
    [w.keyEventQueue removeAllObjects];
    [w.inputTextQueue removeAllObjects];
    [w.imePreeditQueue removeAllObjects];
    [w.imeCommitQueue removeAllObjects];
    w.hasImePreedit = w.hasImeCommit = NO;
}

// AppKit can publish the new source only after handling its first composing
// key. The next key must not discard that already accepted first letter.
@interface SourceTransitionInputContext : NSTextInputContext
@property (nonatomic, copy) NSString *reportedSource;
@property NSUInteger calls;
@end
@implementation SourceTransitionInputContext
- (NSString *)selectedKeyboardInputSource { return self.reportedSource; }
- (BOOL)handleEvent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) return NO;
    self.calls++;
    MetalView *view = (MetalView *)self.client;
    NSString *text = [view.markedTextStorage.string stringByAppendingString:event.characters];
    [view setMarkedText:text selectedRange:NSMakeRange(text.length, 0)
       replacementRange:NSMakeRange(NSNotFound, 0)];
    self.reportedSource = @"com.apple.inputmethod.SCIM.ITABC";
    return YES;
}
@end

static void verifySourceTransitionPreservesFirstLetter(WindowWrapper *w, BOOL publishBeforeKey) {
    NSTextInputContext *previous = w.metalView.zenitInputContext;
    SourceTransitionInputContext *context = [[SourceTransitionInputContext alloc] initWithClient:w.metalView];
    context.reportedSource = @"com.apple.keylayout.ABC";
    w.metalView.zenitInputContext = context;
    w.lastKeyboardInputSource = context.selectedKeyboardInputSource;
    // Both event orders occur: the source may change before the first key,
    // or only become observable after that key's setMarkedText callback.
    if (publishBeforeKey) context.reportedSource = @"com.apple.inputmethod.SCIM.ITABC";
    macos_set_text_input_enabled((__bridge void *)w, 1);
    NSResponder *responder = w.window.firstResponder;
    enqueue(@[key(w, @"n", 45)]);
    for (int i = 0; i < 16 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
    assert(w.metalView.zenitInputContext == context);
    assert(context.calls == 1 && [w.metalView.markedTextStorage.string isEqualToString:@"n"]);
    dispatchToClient(w);
    enqueue(@[key(w, @"i", 34)]);
    for (int i = 0; i < 16 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
    assert(w.metalView.zenitInputContext == context);
    assert(w.window.firstResponder == responder);
    assert(context.calls == 2 && [w.metalView.markedTextStorage.string isEqualToString:@"ni"]);
    assert([w.imePreeditQueue.lastObject.text isEqualToString:@"ni"]);
    assert([w.lastKeyboardInputSource isEqualToString:context.reportedSource]);
    macos_ime_discard((__bridge void *)w);
    dispatchToClient(w);
    w.metalView.zenitInputContext = previous;
    w.lastKeyboardInputSource = previous.selectedKeyboardInputSource;
    fprintf(stderr, "PASS: %s input-source publication preserves first composing letter and context\n",
            publishBeforeKey ? "early" : "delayed");
}

// Drag motion is drained in one bounded batch like hover motion; the key
// that follows it is still interpreted by the same pump, after the motion.
static void verifyDragMotionBatch(WindowWrapper *w) {
    macos_set_text_input_enabled((__bridge void *)w, 0);
    dispatchToClient(w);
    NSMutableArray<NSEvent *> *events = [NSMutableArray array];
    for (int i = 0; i < 6; i++) {
        [events addObject:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
            location:NSMakePoint(100 + i * 5, 100) modifierFlags:0 timestamp:0
            windowNumber:w.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    }
    [events addObject:key(w, @"d", 2)];
    w.leftButtonPressed = YES; // Model a press already delivered to Zig.
    enqueue(events);
    pumpAppEventsWithTimeout(0);
    assert(w.mouseMoveQueue.count > 0);
    assert(w.keyEventQueue.count == 1);
    w.leftButtonPressed = NO;
    dispatchToClient(w);
    fprintf(stderr, "PASS: queued drag motion drains in one native batch before the next key\n");
}

static void verifyResizeCursors(WindowWrapper *w) {
    NSCursor *nwse = diagonalResizeFallback(YES), *nesw = diagonalResizeFallback(NO);
    assert(nwse == diagonalResizeFallback(YES) && nesw == diagonalResizeFallback(NO));
    assert(![nwse.image.TIFFRepresentation isEqual:nesw.image.TIFFRepresentation]);
    assert(![nwse.image.TIFFRepresentation isEqual:NSCursor.arrowCursor.image.TIFFRepresentation]);
    assert(NSEqualPoints(nwse.hotSpot, NSMakePoint(nwse.image.size.width / 2, nwse.image.size.height / 2)));
    assert(NSEqualPoints(nesw.hotSpot, nwse.hotSpot));
    const int shapes[] = {7, 8, 9, 10, 11, 12, 1};
    NSCursor *expected[] = {NSCursor.openHandCursor, NSCursor.closedHandCursor,
        NSCursor.resizeLeftRightCursor, NSCursor.resizeUpDownCursor,
        diagonalResizeCursor(YES), diagonalResizeCursor(NO), NSCursor.arrowCursor};
    for (NSUInteger i = 0; i < sizeof(shapes) / sizeof(shapes[0]); i++) {
        macos_set_cursor_shape((__bridge void *)w, shapes[i]);
        assert([w.metalView.zenitDesiredCursor.image.TIFFRepresentation isEqual:expected[i].image.TIFFRepresentation]);
    }
    assert(![diagonalResizeCursor(YES).image.TIFFRepresentation isEqual:diagonalResizeCursor(NO).image.TIFFRepresentation]);
    fprintf(stderr, "PASS: grab, grabbing, four resize axes, reset and cached macOS 14 diagonal artwork\n");
}

// Keep titlebar probes non-blocking while exercising the real hit policy.
@interface TitlebarProbeWindow : ZenitWindow
@property NSUInteger zoomCalls;
@property NSUInteger miniaturizeCalls;
@property BOOL pretendFullscreen;
@end
@implementation TitlebarProbeWindow
- (void)zoom:(id)sender { self.zoomCalls++; }
- (void)miniaturize:(id)sender { self.miniaturizeCalls++; }
- (NSWindowStyleMask)styleMask {
    return [super styleMask] | (self.pretendFullscreen ? NSWindowStyleMaskFullScreen : 0);
}
@end
static int titlebarControl(void *ctx, float x, float y) { return x >= 100 && x <= 220; }
static int titlebarRegion(void *ctx, float x, float y) { return (y >= 0 && y < 40) ? (titlebarControl(ctx, x, y) ? 1 : 2) : 0; }
static NSEvent *mouseEventAt(WindowWrapper *w, NSEventType type, CGFloat x, CGFloat y, NSInteger count) {
    NSPoint p = [w.window.contentView convertPoint:NSMakePoint(x, w.window.contentView.bounds.size.height - y) toView:nil];
    return [NSEvent mouseEventWithType:type location:p
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:w.window.windowNumber context:nil eventNumber:0 clickCount:count
        pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
}
static BOOL armed(WindowWrapper *w, CGFloat x, CGFloat y) {
    w.pendingWindowDragEvent = nil;
    NSEvent *event = mouseEventAt(w, NSEventTypeLeftMouseDown, x, y, 2);
    const BOOL result = zenitArmTitlebarMouseDown(w, event);
    assert(result == (w.pendingWindowDragEvent == event));
    w.pendingWindowDragEvent = nil;
    return result;
}
static void setDoubleClickAction(NSString *action) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *domain = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (action) domain[@"AppleActionOnDoubleClick"] = action;
    else [domain removeObjectForKey:@"AppleActionOnDoubleClick"];
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    [defaults setVolatileDomain:domain forName:NSArgumentDomain];
}
static void verifyTitlebarDoubleClick(WindowWrapper *live) {
    WindowWrapper *w = [WindowWrapper new];
    TitlebarProbeWindow *probe = [[TitlebarProbeWindow alloc] initWithContentRect:NSMakeRect(100, 100, 640, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                  NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    probe.releasedWhenClosed = NO;
    w.window = probe;
    w.chromeHitCallback = titlebarRegion;
    assert(armed(w, 300, 10));
    assert(!armed(w, 150, 10));  // published control owns the click
    assert(!armed(w, 300, 80));  // body
    w.chromeFullscreenTransition = YES;
    assert(!armed(w, 300, 10));
    w.chromeFullscreenTransition = NO;
    probe.pretendFullscreen = YES;
    assert(!armed(w, 300, 10));
    probe.pretendFullscreen = NO;
    NSButton *close = [probe standardWindowButton:NSWindowCloseButton];
    NSPoint native = [probe.contentView convertPoint:NSMakePoint(NSMidX(close.bounds), NSMidY(close.bounds)) fromView:close];
    assert(!armed(w, native.x, probe.contentView.bounds.size.height - native.y));

    // The double-click action follows the user's titlebar preference.
    setDoubleClickAction(@"Maximize");
    zenitPerformTitlebarDoubleClick(probe);
    assert(probe.zoomCalls == 1 && probe.miniaturizeCalls == 0);
    setDoubleClickAction(@"Minimize");
    zenitPerformTitlebarDoubleClick(probe);
    assert(probe.zoomCalls == 1 && probe.miniaturizeCalls == 1);
    setDoubleClickAction(@"None");
    zenitPerformTitlebarDoubleClick(probe);
    assert(probe.zoomCalls == 1 && probe.miniaturizeCalls == 1);
    [probe close];

    // Real NSEvents through both pump entries: AppKit routes the armed press
    // to MetalView, which zooms and restores the exact frame.
    requireActiveApplication("titlebar double click through the pump");
    setDoubleClickAction(@"Maximize");
    void *siblingPtr = macos_create_window(420, 260, "titlebar sibling isolation");
    WindowWrapper *sibling = (__bridge WindowWrapper *)siblingPtr;
    NSRect siblingFrame = sibling.window.frame;
    NSRect original = live.window.frame;
    live.chromeHitCallback = titlebarRegion;
    for (int pass = 0; pass < 2; pass++) {
        enqueue(@[mouseEventAt(live, NSEventTypeLeftMouseDown, 300, 10, 2)]);
        // Bounded by time rather than pump count: under a loaded test run the
        // window server may deliver the posted click several pumps later.
        for (int i = 0; i < 300; i++) {
            if (pass == 0) pumpAppEventsWithTimeout(10);
            else {
                macos_poll_events((__bridge void *)live);
                if (live.window.isZoomed != (pass == 0)) [NSThread sleepForTimeInterval:0.01];
            }
            if (live.window.isZoomed == (pass == 0)) break;
        }
        assert(live.window.isZoomed == (pass == 0));
        assert(live.mouseButtonQueue.count == 0); // never delivered to Zig
        assert(NSEqualRects(siblingFrame, sibling.window.frame));
        // Let the zoom animation settle before addressing the next click in
        // window coordinates.
        NSRect settled = NSZeroRect;
        for (int i = 0; i < 200 && !NSEqualRects(settled, live.window.frame); i++) {
            settled = live.window.frame;
            pumpAppEventsWithTimeout(20);
        }
        dispatchToClient(live);
    }
    assert(NSEqualRects(original, live.window.frame));
    live.chromeHitCallback = NULL;

    // Window chrome hit callback, driven through the test entry points a
    // harness uses (macos_test_post_mouse): a press on a drag point is claimed
    // by the title-bar policy and never reaches Zig; a press on a control is
    // delivered; a double click on a drag point zooms, a second one restores.
    requireActiveApplication("titlebar press through the test entry points");
    live.chromeHitCallback = titlebarRegion;
    void *livePtr = (__bridge void *)live;
    float frame[4];
    macos_test_window_frame(livePtr, frame);
    assert(frame[2] == (float)original.size.width && frame[3] == (float)original.size.height);
    uint64_t taken = macos_test_titlebar_presses(livePtr);
    assert(macos_test_post_mouse(livePtr, 0, 300, 10, 1) == 1);
    assert(macos_test_post_mouse(livePtr, 1, 300, 10, 1) == 1);
    for (int i = 0; i < 300 && macos_test_titlebar_presses(livePtr) == taken; i++) pumpAppEventsWithTimeout(10);
    assert(macos_test_titlebar_presses(livePtr) == taken + 1);
    for (int i = 0; i < 10; i++) pumpAppEventsWithTimeout(10);
    assert(live.mouseButtonQueue.count == 0); // both halves of the titlebar click stay native
    assert(NSEqualRects(original, live.window.frame)); // no physical pointer: the drag moves nothing
    dispatchToClient(live);
    assert(macos_test_post_mouse(livePtr, 0, 150, 10, 1) == 1); // titlebarRegion: 100..220 is a control
    for (int i = 0; i < 300 && live.mouseButtonQueue.count == 0; i++) pumpAppEventsWithTimeout(10);
    assert(live.mouseButtonQueue.count == 1);
    assert(macos_test_titlebar_presses(livePtr) == taken + 1);
    assert(macos_test_post_mouse(livePtr, 1, 150, 10, 1) == 1);
    for (int i = 0; i < 20; i++) pumpAppEventsWithTimeout(10);
    dispatchToClient(live);
    for (int pass = 0; pass < 2; pass++) {
        assert(macos_test_post_mouse(livePtr, 0, 300, 10, 2) == 1);
        for (int i = 0; i < 300 && live.window.isZoomed != (pass == 0); i++) pumpAppEventsWithTimeout(10);
        assert(live.window.isZoomed == (pass == 0));
        assert(live.mouseButtonQueue.count == 0);
        NSRect settled = NSZeroRect;
        for (int i = 0; i < 200 && !NSEqualRects(settled, live.window.frame); i++) {
            settled = live.window.frame;
            pumpAppEventsWithTimeout(20);
        }
        dispatchToClient(live);
    }
    assert(NSEqualRects(original, live.window.frame));
    assert(macos_test_titlebar_presses(livePtr) == taken + 3);
    assert(macos_test_post_mouse(livePtr, 3, 300, 10, 1) == 0 && macos_test_post_mouse(livePtr, 0, 300, 10, 0) == 0);
    live.chromeHitCallback = NULL;
    setDoubleClickAction(nil);
    macos_destroy_window(siblingPtr);
    dispatchToClient(live);
    fprintf(stderr, "PASS: titlebar hit policy, double-click preference, zoom/restore and window isolation\n");
}

static int panelTitlebarRegion(void *ctx, float x, float y) {
    return y >= 0 && y < 38 ? titlebarRegion(ctx, x, y) : 0;
}

@interface MouseDownForwardingProbe : NSResponder
@property BOOL receivedMouseDown;
@end
@implementation MouseDownForwardingProbe
- (void)mouseDown:(NSEvent *)event { self.receivedMouseDown = YES; }
@end

static BOOL releaseDragButtonAfterSample;
static NSUInteger dragButtonMask;

static NSUInteger sampleDragButtons(id receiver, SEL selector) {
    const NSUInteger buttons = dragButtonMask;
    if (releaseDragButtonAfterSample) dragButtonMask = 0;
    return buttons;
}

static void detachPanelForDrag(WindowWrapper *owner, WindowWrapper *panel) {
    assert(!g_window_drag_active && panel.window.parentWindow == owner.window);
    [owner.window removeChildWindow:panel.window];
    assert(panel.window.parentWindow == nil);
    g_window_drag_window = panel.window;
    g_window_drag_parent = owner.window;
    g_window_drag_active = YES;
}

static int checkPanelAttachedBeforeOwnerPress(void *ctx, float x, float y) {
    WindowWrapper *panel = (__bridge WindowWrapper *)ctx;
    assert(!g_window_drag_active && panel.window.parentWindow == panel.ownerWindow);
    return 1;
}

static void verifyPanelDragFinish(WindowWrapper *owner, WindowWrapper *panel) {
    Method pressedButtons = class_getClassMethod(NSEvent.class, @selector(pressedMouseButtons));
    assert(pressedButtons);
    IMP original = method_setImplementation(pressedButtons, (IMP)sampleDragButtons);

    // Model a release after the entry check, during the wait for a wake event.
    detachPanelForDrag(owner, panel);
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil
        subtype:ZENIT_WAKE_EVENT_SUBTYPE data1:ZENIT_WAKE_EVENT_DATA1 data2:0];
    enqueue(@[wake]);
    dragButtonMask = 1;
    releaseDragButtonAfterSample = YES;
    pumpAppEventsWithTimeout(10);
    releaseDragButtonAfterSample = NO;
    assert(!g_window_drag_active && panel.window.parentWindow == owner.window);

    // A queued up can arrive after the physical button has already gone down again.
    detachPanelForDrag(owner, panel);
    dragButtonMask = 1;
    enqueue(@[mouseEventAt(panel, NSEventTypeLeftMouseUp, 40, 10, 1)]);
    for (int i = 0; i < 300 && g_window_drag_active; i++) pumpAppEventsWithTimeout(10);
    assert(!g_window_drag_active && panel.window.parentWindow == owner.window);
    assert(panel.mouseButtonQueue.count == 0);

    // The old drag's up may never arrive. The next down must finish it before
    // the owner's hit callback and the subsequent AppKit focus change.
    [panel.window makeKeyWindow];
    assert(panel.window.isKeyWindow && !owner.window.isKeyWindow);
    detachPanelForDrag(owner, panel);
    void *ownerPtr = (__bridge void *)owner;
    macos_chrome_hit(ownerPtr, checkPanelAttachedBeforeOwnerPress, (__bridge void *)panel);
    enqueue(@[mouseEventAt(owner, NSEventTypeLeftMouseDown, 40, 100, 1),
              mouseEventAt(owner, NSEventTypeLeftMouseUp, 40, 100, 1)]);
    for (int i = 0; i < 300 && owner.mouseButtonQueue.count < 2; i++) pumpAppEventsWithTimeout(10);
    method_setImplementation(pressedButtons, original);
    macos_chrome_hit(ownerPtr, NULL, NULL);
    assert(owner.mouseButtonQueue.count == 2);
    assert(!g_window_drag_active && panel.window.parentWindow == owner.window);
    [owner.mouseButtonQueue removeAllObjects];
    fprintf(stderr, "PASS: panel drag finishes after a wait, on release, and before a new owner press\n");
}

static void verifyNonKeyPanelTitlebar(WindowWrapper *owner) {
    void *panelPtr = macos_create_panel(280, 150, "non-key titlebar panel");
    assert(panelPtr && macos_chrome_configure(panelPtr, 2, 0, 0, 0));
    WindowWrapper *panel = (__bridge WindowWrapper *)panelPtr;
    macos_add_child_window((__bridge void *)owner, panelPtr);
    macos_chrome_hit(panelPtr, panelTitlebarRegion, NULL);
    const NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable |
                                   NSWindowStyleMaskFullSizeContentView;
    assert([panel.window isKindOfClass:ZenitPanel.class] && (panel.window.styleMask & style) == style);

    const CGFloat dragPoints[] = {10, 32};
    for (NSUInteger i = 0; i < sizeof(dragPoints) / sizeof(dragPoints[0]); i++) {
        const CGFloat y = dragPoints[i];
        requireActiveApplication("non-key panel titlebar press");
        [owner.window makeKeyWindow];
        assert(owner.window.isKeyWindow && !panel.window.isKeyWindow);
        assert(panel.window.parentWindow == owner.window);
        const uint64_t taken = panel.titlebarPressesTaken;
        // Post straight to NSApp because macos_test_post_mouse makes its target key.
        enqueue(@[mouseEventAt(panel, NSEventTypeLeftMouseDown, 40, y, 1),
                  mouseEventAt(panel, NSEventTypeLeftMouseUp, 40, y, 1)]);
        for (int i = 0; i < 300 && panel.titlebarPressesTaken == taken; i++) pumpAppEventsWithTimeout(10);
        assert(panel.titlebarPressesTaken == taken + 1);
        for (int i = 0; i < 16; i++) pumpAppEventsWithTimeout(0);
        assert(panel.pendingWindowDragEvent == nil && panel.mouseButtonQueue.count == 0);
        assert(!g_window_drag_active && panel.window.parentWindow == owner.window);
    }

    [owner.window makeKeyWindow];
    assert(owner.window.isKeyWindow && !panel.window.isKeyWindow);
    const uint64_t taken = panel.titlebarPressesTaken;
    NSEvent *dragDown = mouseEventAt(panel, NSEventTypeLeftMouseDown, 40, 10, 1);
    NSEvent *pinDown = mouseEventAt(panel, NSEventTypeLeftMouseDown, 150, 10, 1);
    assert(zenitArmTitlebarMouseDown(panel, dragDown));
    assert([panel.metalView acceptsFirstMouse:dragDown]);
    assert(![panel.metalView acceptsFirstMouse:mouseEventAt(panel, NSEventTypeLeftMouseDown, 40, 10, 1)]);
    assert(![panel.metalView acceptsFirstMouse:pinDown]);
    assert(![panel.metalView acceptsFirstMouse:mouseEventAt(panel, NSEventTypeLeftMouseDown, 40, 80, 1)]);
    panel.pendingWindowDragEvent = nil;
    enqueue(@[pinDown, mouseEventAt(panel, NSEventTypeLeftMouseUp, 150, 10, 1)]);
    for (int i = 0; i < 300 && panel.mouseButtonQueue.count < 2; i++) pumpAppEventsWithTimeout(10);
    assert(panel.mouseButtonQueue.count == 2);
    for (int i = 0; i < 2; i++) {
        float x, y;
        int button, pressed;
        assert(macos_get_mouse_button_event(panelPtr, &x, &y, &button, &pressed));
        assert(x == 150 && y == 10 && button == 0 && pressed == (i == 0));
    }
    assert(panel.titlebarPressesTaken == taken && panel.window.parentWindow == owner.window);

    // When AppKit delivers a client press to the view, it must end there.
    NSResponder *next = panel.metalView.nextResponder;
    MouseDownForwardingProbe *probe = [MouseDownForwardingProbe new];
    panel.metalView.nextResponder = probe;
    [panel.metalView mouseDown:pinDown];
    panel.metalView.nextResponder = next;
    assert(!probe.receivedMouseDown);
    fprintf(stderr, "PASS: non-key panel drag at y=10 and y=32, and client Pin click\n");

    verifyPanelDragFinish(owner, panel);
    [owner.window makeKeyWindow];
    macos_destroy_window(panelPtr);
}

static void verifyHideAndReopen(WindowWrapper *live) {
    void *ptr = macos_create_window(300, 200, "hidden by application");
    WindowWrapper *hidden = (__bridge WindowWrapper *)ptr;
    void *otherPtr = macos_create_window(300, 200, "ordered out elsewhere");
    WindowWrapper *other = (__bridge WindowWrapper *)otherPtr;
    for (int i = 0; i < 8; i++) pumpAppEventsWithTimeout(0);
    assert(hidden.window.isVisible);
    macos_hide_window(ptr);
    assert(!hidden.window.isVisible && hidden.hiddenByApplication);
    // Only application-hidden windows are restored; the native window and
    // its wrapper survive the hide unchanged.
    [other.window orderOut:nil];
    [live.window orderOut:nil];
    ZenitAppDelegate *delegate = [ZenitAppDelegate new];
    assert([delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:YES]);
    assert(!hidden.window.isVisible);
    assert(![delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:NO]);
    assert(hidden.window.isVisible && !hidden.hiddenByApplication);
    assert(!other.window.isVisible);
    // Nothing hidden by the application leaves AppKit's default in place.
    [hidden.window orderOut:nil];
    assert([delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:NO]);
    // A presented window is no longer restored by a later reopen.
    macos_hide_window(ptr);
    macos_activate_window(ptr);
    assert(!hidden.hiddenByApplication);
    // A committed close cannot be revived by hide/reopen.
    macos_hide_window(ptr);
    macos_begin_window_close(ptr);
    assert([delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:NO]);
    for (int i = 0; i < 64 && !macos_window_close_completed(ptr); i++) pumpAppEventsWithTimeout(10);
    macos_destroy_window(ptr);
    macos_destroy_window(otherPtr);
    [live.window makeKeyAndOrderFront:nil];
    for (int i = 0; i < 8; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(live); }
    fprintf(stderr, "PASS: hide preserves the window; Dock reopen restores only application-hidden windows\n");
}

static void verifyMinimumContentSize(void) {
    void *ptr = macos_create_window(300, 200, "minimum size");
    int width = 0, height = 0;
    assert(macos_chrome_minimum(ptr, 360, 150));
    macos_get_window_size(ptr, &width, &height);
    assert(width == 360 && height == 200); // grows only the short axis
    macos_set_window_size(ptr, 100, 100);
    macos_get_window_size(ptr, &width, &height);
    assert(width == 360 && height == 150); // programmatic resize honors the minimum
    macos_set_window_size(ptr, 500, 400);
    macos_get_window_size(ptr, &width, &height);
    assert(width == 500 && height == 400);
    macos_destroy_window(ptr);
    fprintf(stderr, "PASS: content minimum grows the window and bounds programmatic resizes\n");
}

// Observe the native ordering boundary with two logical client documents.
// The editor semantics of blur/undo are covered by the app's native E2E.
static void verifyQueuedTextBeforeFocusClick(WindowWrapper *w, PumpInputContext *probe) {
    NSMutableString *previousDocument = document;
    const unsigned long long previousSeq = w.keyDispatchSeq;
    w.keyDispatchSeq = 0;
    for (int channel = 0; channel < 3; channel++) {
        NSMutableString *oldDocument = [@"A" mutableCopy];
        NSMutableString *newDocument = [@"B" mutableCopy];
        document = oldDocument;
        probe.compose = NO;
        probe.calls = 0;
        [probe.selections removeAllObjects];
        macos_set_text_input_enabled((__bridge void *)w, 1);
        if (channel == 0) {
            [w.metalView insertText:@"X" replacementRange:NSMakeRange(NSNotFound, 0)];
        } else if (channel == 1) {
            [w.metalView insertText:@"X" replacementRange:NSMakeRange(1, 0)];
        } else {
            [w.metalView setMarkedText:@"X" selectedRange:NSMakeRange(1, 0)
                     replacementRange:NSMakeRange(NSNotFound, 0)];
        }
        enqueue(@[click(w, NSEventTypeLeftMouseDown), key(w, @"k", 40)]);
        pumpAppEventsWithTimeout(UINT32_MAX);
        assert(w.mouseButtonQueue.count == 0 && probe.calls == 0);
        NSArray<ZenitTextEventPacket *> *packets = channel == 0 ? w.inputTextQueue :
            (channel == 1 ? w.imeCommitQueue : w.imePreeditQueue);
        assert(packets.count == 1 && [packets.firstObject.text isEqualToString:@"X"]);
        // The pending packet must reach the OLD client before the queued click.
        [document appendString:packets.firstObject.text];
        [w.inputTextQueue removeAllObjects];
        [w.imeCommitQueue removeAllObjects];
        [w.imePreeditQueue removeAllObjects];
        w.hasImePreedit = w.hasImeCommit = NO;
        macos_ime_discard((__bridge void *)w);
        dispatchToClient(w);
        BOOL clicked = NO;
        for (int i = 0; i < 16 && !clicked; i++) {
            pumpAppEventsWithTimeout(0);
            assert(probe.calls == 0);
            clicked = w.mouseButtonQueue.count > 0;
            if (clicked) document = newDocument;
            dispatchToClient(w);
        }
        assert(clicked);
        for (int i = 0; i < 16 && probe.calls == 0; i++) {
            pumpAppEventsWithTimeout(0);
            dispatchToClient(w);
        }
        assert([oldDocument isEqualToString:@"AX"]);
        assert([newDocument isEqualToString:@"Bk"]);
        assert(probe.calls == 1 && [probe.selections isEqualToArray:@[@1]]);
        for (int i = 0; i < 4; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(w); }
    }
    document = previousDocument;
    w.keyDispatchSeq = previousSeq;
    fprintf(stderr, "PASS: queued input/commit/preedit reaches old client before click and new-client key\n");
}

static void verifySystemComposition(WindowWrapper *w, BOOL japanese) {
    [document setString:@""];
    enqueue(@[systemKey(0)]);
    BOOL composing = NO;
    for (int i = 0; i < 16; i++) {
        pumpAppEventsWithTimeout(0);
        for (ZenitTextEventPacket *packet in w.imePreeditQueue)
            if (packet.text.length) composing = YES;
        dispatchToClient(w);
    }
    fprintf(stderr, "system source=%s first-key preedit=%d literal=%s\n",
            w.metalView.inputContext.selectedKeyboardInputSource.UTF8String,
            composing, document.UTF8String);
    assert(composing && document.length == 0);
    enqueue(@[systemKey(japanese ? 36 : 49)]);
    BOOL committed = NO;
    for (int i = 0; i < 16; i++) {
        pumpAppEventsWithTimeout(0);
        for (ZenitTextEventPacket *packet in w.imeCommitQueue)
            if (packet.text.length) committed = YES;
        dispatchToClient(w);
    }
    assert(committed);
}

static void verifyCandidateAnchor(WindowWrapper *w) {
    liveFrameEnabled = YES;
    // Empty terminal text model, with an insertion point away from the origin.
    [document setString:@""];
    liveFrame = NSMakeRect(180, 65, 9, 18);
    for (int moved = 0; moved < 2; moved++) {
        NSRange actual;
        NSRect result = [w.metalView firstRectForCharacterRange:NSMakeRange(NSNotFound, 0)
                                                   actualRange:&actual];
        NSRect local = NSMakeRect(liveFrame.origin.x,
            w.window.contentView.bounds.size.height - liveFrame.origin.y - liveFrame.size.height,
            liveFrame.size.width, liveFrame.size.height);
        NSRect expected = [w.window convertRectToScreen:
            [w.window.contentView convertRect:local toView:nil]];
        assert(NSEqualRects(result, expected));
        assert(actual.location == 0 && actual.length == 0);
        assert(queriedStart == 0 && queriedEnd == 0);
        liveFrame.origin.x += 45;
        liveFrame.origin.y += 36;
    }
    // A regular editor's explicit range must still be forwarded unchanged.
    [document setString:@"abcdef"];
    NSRange actual;
    [w.metalView firstRectForCharacterRange:NSMakeRange(1, 3) actualRange:&actual];
    assert(queriedStart == 1 && queriedEnd == 4);
    assert(actual.location == 1 && actual.length == 3);
    [document setString:@""];
    liveFrameEnabled = NO;
    fprintf(stderr, "PASS: IME unspecified range follows live terminal caret; explicit editor range preserved\n");
}

@interface DiscardInputContext : NSTextInputContext
@property BOOL callsUnmark;
@end
@implementation DiscardInputContext
- (void)discardMarkedText { if (self.callsUnmark) [self.client unmarkText]; }
@end

static void verifyUnmarkAndDiscard(WindowWrapper *w) {
    void *ptr = (__bridge void *)w;
    macos_set_text_input_enabled(ptr, 1);
    [w.metalView setMarkedText:@"hello" selectedRange:NSMakeRange(2, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.imePreeditQueue removeAllObjects];
    [w.metalView unmarkText];
    assert(!w.metalView.hasMarkedText);
    assert(w.imePreeditQueue.count == 0);
    assert(w.imeCommitQueue.count == 1);
    assert([w.imeCommitQueue.firstObject.text isEqualToString:@"hello"]);
    [w.metalView unmarkText];
    assert(w.imeCommitQueue.count == 1);
    [w.imeCommitQueue removeAllObjects];

    NSTextInputContext *previous = w.metalView.zenitInputContext;
    DiscardInputContext *discardContext = [[DiscardInputContext alloc] initWithClient:w.metalView];
    discardContext.callsUnmark = YES;
    w.metalView.zenitInputContext = discardContext;
    [w.metalView setMarkedText:@"cancel" selectedRange:NSMakeRange(6, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.imePreeditQueue removeAllObjects];
    macos_ime_discard(ptr);
    assert(!w.metalView.hasMarkedText && !w.metalView.discardingMarkedText);
    assert(w.imeCommitQueue.count == 0);
    assert(w.imePreeditQueue.count == 1);
    assert(w.imePreeditQueue.firstObject.text.length == 0);
    // The context may not call the client at all. The SDK must still clear
    // its pending projection once, including a queued but now unmarked one.
    discardContext.callsUnmark = NO;
    [w.imePreeditQueue removeAllObjects];
    [w.metalView setMarkedText:@"cancel" selectedRange:NSMakeRange(6, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.imePreeditQueue removeAllObjects];
    macos_ime_discard(ptr);
    assert(w.imeCommitQueue.count == 0 && w.imePreeditQueue.count == 1);
    assert(w.imePreeditQueue.firstObject.text.length == 0);
    [w.imePreeditQueue removeAllObjects];
    assert(!w.metalView.hasMarkedText && w.hasImePreedit);
    macos_ime_discard(ptr);
    assert(w.imeCommitQueue.count == 0 && w.imePreeditQueue.count == 1);
    assert(w.imePreeditQueue.firstObject.text.length == 0);
    w.metalView.zenitInputContext = previous;
    [w.imePreeditQueue removeAllObjects];
    macos_set_text_input_enabled(ptr, 0);
    fprintf(stderr, "PASS: unmark accepts once; explicit discard clears without committing\n");
}

static void verifyExplicitReplacementCommit(WindowWrapper *w) {
    void *ptr = (__bridge void *)w;
    macos_set_text_input_enabled(ptr, 1);
    // Conversion stubs in this pump test use ASCII identity coordinates;
    // the app e2e covers actual UTF16/UTF8 conversion after an emoji prefix.
    for (NSNumber *marked in @[@NO, @YES]) {
        for (NSString *value in @[@"replacement", @""]) {
            [document setString:@"abcXYZtail"];
            if (marked.boolValue) {
                [w.metalView setMarkedText:@"XYZ" selectedRange:NSMakeRange(3, 0)
                    replacementRange:NSMakeRange(3, 3)];
            }
            [w.imePreeditQueue removeAllObjects];
            [w.imeCommitQueue removeAllObjects];
            [w.inputTextQueue removeAllObjects];
            [w.metalView insertText:value replacementRange:NSMakeRange(3, 3)];
            assert(w.imePreeditQueue.count == 0);
            assert(w.inputTextQueue.count == 0 && w.imeCommitQueue.count == 1);
            ZenitTextEventPacket *packet = w.imeCommitQueue.firstObject;
            assert(packet.replaceStartUtf8 == 3 && packet.replaceEndUtf8 == 6);
            assert([packet.text isEqualToString:value]);
            assert(!w.metalView.hasMarkedText);
            [w.imeCommitQueue removeAllObjects];
        }
    }
    [w.metalView insertText:@"" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(w.imePreeditQueue.count == 0 && w.imeCommitQueue.count == 0 && w.inputTextQueue.count == 0);
    [w.metalView insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(w.imePreeditQueue.count == 1 && w.inputTextQueue.count == 1);
    assert(w.imePreeditQueue.firstObject.sequence < w.inputTextQueue.firstObject.sequence);
    dispatchToClient(w);
    [document setString:@""];
    macos_set_text_input_enabled(ptr, 0);
    fprintf(stderr, "PASS: explicit replacement commits without invalidating its coordinates, including deletion\n");
}

static void verifyCompositionStartsNewInsertIdentity(WindowWrapper *w) {
    void *ptr = (__bridge void *)w;
    macos_set_text_input_enabled(ptr, 1);
    const unsigned long long previousSeq = w.keyDispatchSeq;
    w.keyDispatchSeq = 4242;
    w.lastInsertText = nil;
    [document setString:@"abc"];
    for (int round = 0; round < 4; round++) {
        if (round < 2) {
            [w.metalView setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)
                     replacementRange:NSMakeRange(NSNotFound, 0)];
        }
        // Also cover an explicit empty replacement without a nonempty mark.
        [w.metalView setMarkedText:@"" selectedRange:NSMakeRange(0, 0)
                 replacementRange:round < 2 ? NSMakeRange(NSNotFound, 0) : NSMakeRange(0, 1)];
        [w.inputTextQueue removeAllObjects];
        [w.imeCommitQueue removeAllObjects];
        [w.imePreeditQueue removeAllObjects];
        [w.metalView insertText:@"你" replacementRange:NSMakeRange(NSNotFound, 0)];
        assert(w.inputTextQueue.count == 1);
        // Duplicate callbacks within that same composition remain suppressed.
        [w.metalView insertText:@"你" replacementRange:NSMakeRange(NSNotFound, 0)];
        assert(w.inputTextQueue.count == 1);
    }
    // An implicit empty update after commit is cleanup, not a new candidate.
    // Keep the same-key suppression of the commit's trailing space callback.
    [w.inputTextQueue removeAllObjects];
    [w.imeCommitQueue removeAllObjects];
    [w.metalView setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.metalView insertText:@"你" replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.metalView setMarkedText:@"" selectedRange:NSMakeRange(0, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.metalView insertText:@" " replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.metalView insertText:@"　" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(w.imeCommitQueue.count == 1 && w.inputTextQueue.count == 0);
    w.keyDispatchSeq = previousSeq;
    w.lastInsertText = nil;
    w.lastInsertHadMarked = NO;
    [w.inputTextQueue removeAllObjects];
    [w.imeCommitQueue removeAllObjects];
    [w.imePreeditQueue removeAllObjects];
    macos_set_text_input_enabled(ptr, 0);
    fprintf(stderr, "PASS: a new composition cannot inherit an earlier insert dedupe identity\n");
}

static void verifyRejectedReplacement(WindowWrapper *w) {
    void *ptr = (__bridge void *)w;
    macos_set_text_input_enabled(ptr, 1);
    [document setString:@"abcXYZtail"];
    [w.metalView setMarkedText:@"XYZ" selectedRange:NSMakeRange(1, 0)
        replacementRange:NSMakeRange(3, 3)];
    [w.imePreeditQueue removeAllObjects];
    [w.imeCommitQueue removeAllObjects];
    [w.inputTextQueue removeAllObjects];
    w.lastInsertText = @"previous commit";
    w.lastInsertKeyDispatchSeq = 1234;
    w.lastInsertHadMarked = YES;
    NSString *previousInsert = w.lastInsertText;
    const NSRange previousMarked = w.metalView.markedRange;
    const NSRange previousSelected = w.metalView.selectedRange;
    for (NSNumber *mode in @[@0, @1, @2]) {
        textOffsetsUnavailable = mode.integerValue == 1;
        reverseTextOffsetsUnavailable = mode.integerValue == 2;
        // Overflow rejects before lookup; missing-client conversion rejects
        // before either native marked storage or dedupe state is published.
        const NSRange range = mode.integerValue > 0 ? NSMakeRange(3, 3) : NSMakeRange(NSUIntegerMax - 1, 4);
        for (NSString *value in @[@"Q", @""]) {
            [w.metalView insertText:value replacementRange:range];
            [w.metalView setMarkedText:value selectedRange:NSMakeRange(0, 0) replacementRange:range];
            assert(w.imePreeditQueue.count == 0 && w.imeCommitQueue.count == 0 && w.inputTextQueue.count == 0);
            assert([w.metalView.markedTextStorage.string isEqualToString:@"XYZ"]);
            assert(NSEqualRanges(previousMarked, w.metalView.markedRange));
            assert(NSEqualRanges(previousSelected, w.metalView.selectedRange));
            assert(w.lastInsertText == previousInsert);
            assert(w.lastInsertKeyDispatchSeq == 1234 && w.lastInsertHadMarked);
        }
    }
    textOffsetsUnavailable = reverseTextOffsetsUnavailable = NO;
    uint32_t start = 123, end = 456;
    // NSNotFound's length is ignored for compatibility; the u32 ABI reserves
    // UINT32_MAX as absence, so that exact byte endpoint is unrepresentable.
    assert(zenitImeConvertReplacementRange(w.metalView, NSMakeRange(NSNotFound, 9), &start, &end));
    assert(start == ZENIT_IME_NO_REPLACEMENT && end == ZENIT_IME_NO_REPLACEMENT);
    assert(zenitImeConvertReplacementRange(w.metalView, NSMakeRange(UINT32_MAX - 1, 0), &start, &end));
    assert(start == UINT32_MAX - 1 && end == UINT32_MAX - 1);
    assert(!zenitImeConvertReplacementRange(w.metalView, NSMakeRange(UINT32_MAX, 0), &start, &end));
    assert(start == ZENIT_IME_NO_REPLACEMENT && end == ZENIT_IME_NO_REPLACEMENT);
    [w.metalView unmarkText];
    dispatchToClient(w);
    [document setString:@""];
    macos_set_text_input_enabled(ptr, 0);
    fprintf(stderr, "PASS: rejected replacement preserves native marked state, dedupe and event queues\n");
}

static void verifyAppliedMarkedOrigin(WindowWrapper *w) {
    macos_set_text_input_enabled((__bridge void *)w, 1);
    [document setString:@"abcXYZtail"];
    [w.metalView setMarkedText:@"XYZ" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(3, 3)];
    [w.imePreeditQueue removeAllObjects];
    assert(w.metalView.markedRange.location == 3);
    [document setString:@"zXYZtail"]; // earlier cursor replacement shifted primary
    assert(zenit_text_input_preedit_applied((uint32_t)w.window.windowNumber, 1, 4, 1, 4));
    assert(w.metalView.markedRange.location == 1 && w.metalView.selectedRange.location == 2);
    assert(w.imePreeditQueue.count == 0 && w.imeCommitQueue.count == 0);
    [w.metalView setMarkedText:@"ABC" selectedRange:NSMakeRange(2, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
    const NSRange pendingRange = w.metalView.markedRange;
    assert(!zenit_text_input_preedit_applied((uint32_t)w.window.windowNumber, 2, 5, 1, 4));
    assert(NSEqualRanges(pendingRange, w.metalView.markedRange)); // different queued text
    assert(!zenit_text_input_preedit_applied((uint32_t)w.window.windowNumber, 2, 4, 1, 4)); // length mismatch
    NSMutableString *longCandidate = [NSMutableString string];
    for (int i = 0; i < 255; i++) [longCandidate appendString:@"a"];
    [longCandidate appendString:@"🙂x"];
    [w.metalView setMarkedText:longCandidate selectedRange:NSMakeRange(0, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
    [document setString:@"p"];
    [document appendString:longCandidate];
    const NSUInteger byteCount = [longCandidate lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    assert(zenit_text_input_preedit_applied((uint32_t)w.window.windowNumber, 1, 1 + longCandidate.length, 1, (uint32_t)(1 + byteCount)));
    assert(w.metalView.markedRange.location == 1);
    [w.metalView unmarkText];
    assert(!zenit_text_input_preedit_applied((uint32_t)w.window.windowNumber, 1, 4, 1, 4));
    dispatchToClient(w);
    [document setString:@""];
    macos_set_text_input_enabled((__bridge void *)w, 0);
    fprintf(stderr, "PASS: applied marked origin follows model; unmatched and ended candidates remain untouched\n");
}

static void testScrollDeltaUnits(void) {
    const CGScrollEventUnit units[] = { kCGScrollEventUnitLine, kCGScrollEventUnitPixel };
    for (int i = 0; i < 2; i++) {
        CGEventRef raw = CGEventCreateScrollWheelEvent(NULL, units[i], 2, 1, -2);
        assert(raw != NULL);
        NSEvent *event = [NSEvent eventWithCGEvent:raw];
        assert(event != nil);
        assert(event.hasPreciseScrollingDeltas == (i == 1));
        float dx = 0, dy = 0;
        zenitScrollDeltas(event, &dx, &dy);
        assert(dx == (i == 0 ? -80.0f : -2.0f));
        assert(dy == (i == 0 ? 40.0f : 1.0f));
        CFRelease(raw);
    }
    fprintf(stderr, "PASS: line wheels normalize to logical points; precise deltas pass through\n");
}

// Queue real NSEvents inside this process: unlike harness Cx injection, these
// exercise both pump entry points (which share one dispatcher) without global input.
static void verifyScrollNormalization(WindowWrapper *w) {
    for (int pump = 0; pump < 2; pump++) {
        for (int precise = 0; precise < 2; precise++) {
            for (int variant = 0; variant < 4; variant++) {
                const BOOL zero = (variant & 2) != 0;
                const BOOL shifted = (variant & 1) != 0;
                CGEventRef raw = CGEventCreateScrollWheelEvent(NULL,
                    precise ? kCGScrollEventUnitPixel : kCGScrollEventUnitLine,
                    2, zero ? 0 : -3, zero ? 0 : 2);
                assert(raw);
                CGEventSetFlags(raw, shifted ? kCGEventFlagMaskShift : 0);
                NSEvent *event = [NSEvent eventWithCGEvent:raw];
                CFRelease(raw);
                assert(event.hasPreciseScrollingDeltas == (BOOL)precise);
                const float dx = (float)(event.scrollingDeltaX * (precise ? 1 : 40));
                const float dy = (float)(event.scrollingDeltaY * (precise ? 1 : 40));
                if (!zero) {
                    assert(dx != 0 || dy != 0);
                    if (!shifted) assert(dx != 0 && dy != 0);
                }
                [w.scrollEventQueue removeAllObjects];
                enqueue(@[event]);
                for (int attempt = 0; attempt < 16 && w.scrollEventQueue.count == 0; attempt++) {
                    if (pump) pumpAppEventsWithTimeout(0);
                    else macos_poll_events((__bridge void *)w);
                }
                assert(w.scrollEventQueue.count == 1);
                ScrollEventPacket packet;
                [w.scrollEventQueue.firstObject getValue:&packet];
                assert(packet.dx == dx && packet.dy == dy);
                assert(packet.modifiers == (uint32_t)event.modifierFlags);
                assert(packet.phase == 0);
                assert(packet.momentum == 0);
                [w.scrollEventQueue removeAllObjects];
            }
        }
    }
    fprintf(stderr, "PASS: both native scroll entry points normalize line units and preserve precise deltas, axes, zero and modifiers\n");
}

// Explicit SDK phase expectations, independent of the bridge mapping helpers.
// Zero-delta lifecycle packets must survive queueing and native ABI dequeue:
// scroll ownership/bounce completion depends on them even without movement.
static void verifyScrollLifecycle(WindowWrapper *w) {
    const struct {
        CGScrollPhase phase;
        CGMomentumScrollPhase momentum;
        uint8_t expectedPhase, expectedMomentum;
        int dy;
    } cases[] = {
        { kCGScrollPhaseMayBegin, kCGMomentumScrollPhaseNone, 1, 0, 0 },
        { kCGScrollPhaseBegan, kCGMomentumScrollPhaseNone, 2, 0, 0 },
        { kCGScrollPhaseChanged, kCGMomentumScrollPhaseNone, 3, 0, -3 },
        { kCGScrollPhaseEnded, kCGMomentumScrollPhaseNone, 4, 0, 0 },
        { 0, kCGMomentumScrollPhaseBegin, 0, 1, -2 },
        { 0, kCGMomentumScrollPhaseContinue, 0, 2, -1 },
        { 0, kCGMomentumScrollPhaseEnd, 0, 3, 0 },
        { kCGScrollPhaseBegan, kCGMomentumScrollPhaseNone, 2, 0, 0 },
        { kCGScrollPhaseCancelled, kCGMomentumScrollPhaseNone, 5, 0, 0 },
    };
    for (int pump = 0; pump < 2; pump++) {
        unsigned long long previousSequence = 0;
        for (NSUInteger i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
            CGEventRef raw = CGEventCreateScrollWheelEvent(NULL,
                kCGScrollEventUnitPixel, 2, cases[i].dy, 0);
            assert(raw);
            CGEventSetIntegerValueField(raw, kCGScrollWheelEventScrollPhase, cases[i].phase);
            CGEventSetIntegerValueField(raw, kCGScrollWheelEventMomentumPhase, cases[i].momentum);
            NSEvent *event = [NSEvent eventWithCGEvent:raw];
            CFRelease(raw);
            assert(event.hasPreciseScrollingDeltas);
            enqueue(@[event]);
            for (int attempt = 0; attempt < 16 && w.scrollEventQueue.count == 0; attempt++) {
                if (pump) pumpAppEventsWithTimeout(0);
                else macos_poll_events((__bridge void *)w);
            }
            float x, y, dx, dy;
            uint8_t phase, momentum;
            uint32_t modifiers;
            unsigned long long sequence;
            assert(macos_get_scroll_event((__bridge void *)w, &x, &y, &dx, &dy,
                &phase, &momentum, &modifiers, &sequence));
            assert(dx == 0 && dy == cases[i].dy);
            assert(phase == cases[i].expectedPhase && momentum == cases[i].expectedMomentum);
            assert(sequence > previousSequence);
            previousSequence = sequence;
            assert(!macos_get_scroll_event((__bridge void *)w, &x, &y, &dx, &dy,
                &phase, &momentum, &modifiers, &sequence));
        }
    }
    fprintf(stderr, "PASS: native scroll lifecycle preserves zero-delta boundaries, momentum and dequeue order\n");
}

static NSEvent *chordKey(WindowWrapper *w, NSString *text, unsigned short code, NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:flags timestamp:0 windowNumber:w.window.windowNumber context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
}

// Pumps one queued key and returns whether the input context saw it, the
// queued key packet count and the text the context inserted.
static void pumpChord(WindowWrapper *w, PumpInputContext *probe, NSEvent *event,
                      BOOL expectInterpreted, NSString *expectedText) {
    [w.keyEventQueue removeAllObjects];
    [document setString:@""];
    const NSUInteger calls = probe.calls;
    enqueue(@[event]);
    for (int i = 0; i < 8 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
    // The raw key always reaches Zig.
    assert(w.keyEventQueue.count == 1);
    KeyEventPacket packet;
    [w.keyEventQueue.firstObject getValue:&packet];
    assert(packet.keycode == event.keyCode && packet.pressed);
    assert(probe.calls == calls + (expectInterpreted ? 1 : 0));
    if (!expectInterpreted) assert(w.inputTextQueue.count == 0 && w.imeCommitQueue.count == 0);
    dispatchToClient(w);
    assert([document isEqualToString:expectedText]);
}

// Reserved chords (macos_set_reserved_key_chords): ⌥] reaches Zig as a key
// without the input method typing ‘; anything not reserved exactly (other
// modifiers, other keys, cleared table) is interpreted as before; Caps Lock
// does not defeat a reservation; an active composition keeps every key.
static void verifyReservedChords(WindowWrapper *w, PumpInputContext *probe) {
    void *ptr = (__bridge void *)w;
    dispatchToClient(w);
    macos_set_text_input_enabled(ptr, 1);
    probe.compose = NO;
    const NSEventModifierFlags opt = NSEventModifierFlagOption;
    // Unreserved: today's behaviour (the IME types the Option character).
    pumpChord(w, probe, chordKey(w, @"‘", 30, opt), YES, @"‘");
    const uint32_t chords[] = {
        30u | (ZENIT_CHORD_OPTION << 16),
        33u | (ZENIT_CHORD_OPTION << 16),
        42u | (ZENIT_CHORD_OPTION << 16),
        30u | (ZENIT_CHORD_CONTROL << 16),
    };
    macos_set_reserved_key_chords(ptr, chords, 4);
    pumpChord(w, probe, chordKey(w, @"‘", 30, opt), NO, @"");
    pumpChord(w, probe, chordKey(w, @"“", 33, opt), NO, @"");
    pumpChord(w, probe, chordKey(w, @"«", 42, opt), NO, @"");
    pumpChord(w, probe, chordKey(w, @"‘", 30, opt | NSEventModifierFlagCapsLock), NO, @"");
    // Exact modifier match: ⌥⇧] and ⌘⌥] are not reserved; nor is ⌥p.
    pumpChord(w, probe, chordKey(w, @"’", 30, opt | NSEventModifierFlagShift), YES, @"’");
    pumpChord(w, probe, chordKey(w, @"π", 35, opt), YES, @"π");
    // A composition in progress owns the key.
    [w.metalView setMarkedText:@"n" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.imePreeditQueue removeAllObjects];
    {
        const NSUInteger calls = probe.calls;
        enqueue(@[chordKey(w, @"‘", 30, opt)]);
        for (int i = 0; i < 8 && probe.calls == calls; i++) pumpAppEventsWithTimeout(0);
        assert(probe.calls == calls + 1);
        [w.metalView unmarkText];
        dispatchToClient(w);
    }
    // Replacing the table with an empty one restores interpretation.
    macos_set_reserved_key_chords(ptr, NULL, 0);
    pumpChord(w, probe, chordKey(w, @"‘", 30, opt), YES, @"‘");
    // A table over the cap is truncated, never overflows.
    uint32_t many[40];
    for (int i = 0; i < 40; i++) many[i] = (uint32_t)(100 + i) | (ZENIT_CHORD_OPTION << 16);
    many[39] = 30u | (ZENIT_CHORD_OPTION << 16);
    macos_set_reserved_key_chords(ptr, many, 40);
    assert(w.reservedKeyChords.length == 32 * sizeof(uint32_t));
    pumpChord(w, probe, chordKey(w, @"‘", 30, opt), YES, @"‘");
    macos_set_reserved_key_chords(ptr, NULL, 0);
    [document setString:@""];
    macos_set_text_input_enabled(ptr, 0);
    fprintf(stderr, "PASS: reserved chords reach Zig without IME text; exact match, caps lock, composition and clear\n");
}

static void verifyKeyboardIsolation(WindowWrapper *w, PumpInputContext *probe) {
    void *ptr = (__bridge void *)w;
    dispatchToClient(w);
    assert(!w.keyboardIsolated);
    macos_set_text_input_enabled(ptr, 1);
    macos_set_keyboard_isolated(ptr, 1);
    NSUInteger calls = probe.calls;
    NSEvent *quit = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:0
        windowNumber:w.window.windowNumber context:nil characters:@"q"
        charactersIgnoringModifiers:@"q" isARepeat:NO keyCode:12];
    NSEvent *close = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand | NSEventModifierFlagShift timestamp:0
        windowNumber:w.window.windowNumber context:nil characters:@"W"
        charactersIgnoringModifiers:@"W" isARepeat:NO keyCode:13];
    enqueue(@[quit, close, key(w, @"x", 7)]);
    for (int i = 0; i < 4; ++i) pumpAppEventsWithTimeout(0);
    assert(!w.shouldClose && !g_app_should_quit);
    assert(probe.calls == calls);
    assert(w.keyEventQueue.count == 0 && w.inputTextQueue.count == 0);
    // Asynchronous candidate callbacks must not mutate native marked state.
    [w.metalView setMarkedText:@"candidate" selectedRange:NSMakeRange(1, 0)
        replacementRange:NSMakeRange(NSNotFound, 0)];
    [w.metalView insertText:@"candidate" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(w.imePreeditQueue.count == 0 && w.imeCommitQueue.count == 0);
    assert(w.inputTextQueue.count == 0 && !w.metalView.hasMarkedText);
    // Isolation belongs to the target window, not the process or key window.
    void *otherPtr = macos_create_window(200, 100, "input isolation other window");
    assert(otherPtr);
    WindowWrapper *other = (__bridge WindowWrapper *)otherPtr;
    assert(!other.keyboardIsolated);
    PumpInputContext *otherProbe = [[PumpInputContext alloc] initWithClient:other.metalView];
    otherProbe.selections = [NSMutableArray array];
    other.metalView.zenitInputContext = otherProbe;
    other.lastKeyboardInputSource = otherProbe.selectedKeyboardInputSource;
    macos_set_text_input_enabled(otherPtr, 1);
    enqueue(@[key(other, @"b", 11)]);
    pumpAppEventsWithTimeout(0);
    assert(otherProbe.calls == 1 && other.keyEventQueue.count == 1);
    assert(probe.calls == calls && w.keyEventQueue.count == 0);
    dispatchToClient(other);
    macos_destroy_window(otherPtr);
    macos_set_keyboard_isolated(ptr, 0);
    enqueue(@[key(w, @"x", 7)]);
    pumpAppEventsWithTimeout(0);
    assert(probe.calls == calls + 1 && w.keyEventQueue.count == 1);
    dispatchToClient(w);
    fprintf(stderr, "PASS: per-window keyboard isolation blocks quit/close/IME, preserves other windows and restores normal input\n");
}

// While composing, Return/Enter/Escape commit/cancel inside the input method
// only; the same press must not also reach Zig as a submit/close key.
@interface CompositionCommandContext : NSTextInputContext
@property NSUInteger calls;
@end
@implementation CompositionCommandContext
- (BOOL)handleEvent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) return NO;
    self.calls++;
    if (event.keyCode == 53) {
        if (self.client.hasMarkedText) {
            [self.client setMarkedText:@"" selectedRange:NSMakeRange(0, 0)
                      replacementRange:NSMakeRange(NSNotFound, 0)];
        } else [self.client doCommandBySelector:@selector(cancelOperation:)];
    } else {
        if (self.client.hasMarkedText) {
            [self.client insertText:@"你" replacementRange:NSMakeRange(NSNotFound, 0)];
        } else [self.client doCommandBySelector:@selector(insertNewline:)];
    }
    return YES;
}
@end

static void verifyCompositionCommandOwnership(WindowWrapper *w) {
    NSTextInputContext *previous = w.metalView.zenitInputContext;
    CompositionCommandContext *context = [[CompositionCommandContext alloc] initWithClient:w.metalView];
    w.metalView.zenitInputContext = context;
    w.lastKeyboardInputSource = context.selectedKeyboardInputSource;
    dispatchToClient(w);
    macos_set_text_input_enabled((__bridge void *)w, 1);
    for (NSNumber *codeValue in @[@36, @76, @53]) {
        unsigned short code = codeValue.unsignedShortValue;
        NSString *text = code == 53 ? @"\x1b" : @"\r";
        context.calls = 0;
        [w.metalView setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)
                 replacementRange:NSMakeRange(NSNotFound, 0)];
        dispatchToClient(w);
        enqueue(@[key(w, text, code)]);
        for (int i = 0; i < 16 && context.calls == 0; i++) pumpAppEventsWithTimeout(0);
        assert(context.calls == 1 && !w.metalView.hasMarkedText);
        // Composition ended inside the input method; no raw command packet.
        assert(w.keyEventQueue.count == 0);
        if (code == 53) {
            assert(w.imeCommitQueue.count == 0);
        } else {
            assert(w.imeCommitQueue.count == 1);
            assert([w.imeCommitQueue.firstObject.text isEqualToString:@"你"]);
        }
        dispatchToClient(w);
        // A later press without composition still reaches widgets once.
        enqueue(@[key(w, text, code)]);
        for (int i = 0; i < 16 && context.calls == 1; i++) pumpAppEventsWithTimeout(0);
        assert(context.calls == 2 && w.keyEventQueue.count == 1);
        dispatchToClient(w);
        // Key-up is never owned by the input method.
        NSEvent *up = [NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint
            modifierFlags:0 timestamp:0 windowNumber:w.window.windowNumber context:nil
            characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
        enqueue(@[up]);
        for (int i = 0; i < 16 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
        assert(w.keyEventQueue.count == 1);
        KeyEventPacket packet;
        [w.keyEventQueue.firstObject getValue:&packet];
        assert(packet.keycode == code && !packet.pressed);
        dispatchToClient(w);
    }
    // Other keys while composing keep today's routing (key packet + IME).
    [w.metalView setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    dispatchToClient(w);
    context.calls = 0;
    enqueue(@[key(w, @"\t", 48)]);
    for (int i = 0; i < 16 && context.calls == 0; i++) pumpAppEventsWithTimeout(0);
    assert(context.calls == 1 && w.keyEventQueue.count == 1);
    [w.metalView unmarkText];
    dispatchToClient(w);
    macos_set_text_input_enabled((__bridge void *)w, 0);
    w.metalView.zenitInputContext = previous;
    w.lastKeyboardInputSource = previous.selectedKeyboardInputSource;
    fprintf(stderr, "PASS: IME Return/Enter/Escape are owned by composition; later presses, key-up and other keys remain\n");
}

// Application event filters (zenit_native_event_filter.h). AppKit may also
// deliver its own events through the pump, so probes count key-downs only and
// run their reentrant actions on a key-down.
typedef struct {
    int keyCalls;
    BOOL consumeKeys;
    BOOL removeSelf;
    void *removeOther; // FilterProbe * whose filter to remove on first key
    void *addOther;
} FilterProbe;
static int probeFilter(void *ctx, void *raw) {
    FilterProbe *p = ctx;
    NSEvent *event = (__bridge NSEvent *)raw;
    assert(!zenitIsWakeEvent(event)); // wake events are never offered
    if (event.type != NSEventTypeKeyDown) return 0;
    p->keyCalls++;
    if (p->removeSelf) macos_remove_native_event_filter(probeFilter, p);
    if (p->removeOther) { macos_remove_native_event_filter(probeFilter, p->removeOther); p->removeOther = NULL; }
    if (p->addOther) { assert(macos_add_native_event_filter(probeFilter, p->addOther)); p->addOther = NULL; }
    return p->consumeKeys;
}
static void pumpKey(WindowWrapper *w, NSEvent *event, int *keyCalls, int expected) {
    enqueue(@[event]);
    for (int i = 0; i < 16 && *keyCalls < expected && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
}
static void verifyNativeEventFilters(WindowWrapper *w) {
    macos_set_text_input_enabled((__bridge void *)w, 0);
    for (int i = 0; i < 16; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(w); }
    assert(g_event_filter_count == 0);
    // Unregistered: routing unchanged.
    enqueue(@[key(w, @"a", 0)]);
    for (int i = 0; i < 16 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
    assert(w.keyEventQueue.count == 1);
    dispatchToClient(w);

    // Registered: a consumed key never reaches the window; unclaimed events do.
    FilterProbe a = { .consumeKeys = YES };
    assert(macos_add_native_event_filter(probeFilter, &a) == 1);
    assert(macos_add_native_event_filter(probeFilter, &a) == 1); // set semantics
    assert(g_event_filter_count == 1);
    assert(macos_add_native_event_filter(NULL, &a) == 0);
    pumpKey(w, key(w, @"b", 11), &a.keyCalls, 1);
    pumpAppEventsWithTimeout(0);
    assert(a.keyCalls == 1 && w.keyEventQueue.count == 0 && w.inputTextQueue.count == 0);
    enqueue(@[click(w, NSEventTypeLeftMouseDown), click(w, NSEventTypeLeftMouseUp)]);
    for (int i = 0; i < 16 && w.mouseButtonQueue.count < 2; i++) pumpAppEventsWithTimeout(0);
    assert(w.mouseButtonQueue.count == 2);
    dispatchToClient(w);
    macos_set_text_input_enabled((__bridge void *)w, 0);
    // The wake event ends the pump without reaching filters (callback assert).
    macos_post_empty_event();
    for (int i = 0; i < 4; i++) pumpAppEventsWithTimeout(0);
    assert(a.keyCalls == 1);

    // Chain order: the first consumer stops the chain.
    FilterProbe b = { .consumeKeys = YES };
    assert(macos_add_native_event_filter(probeFilter, &b));
    pumpKey(w, key(w, @"c", 8), &a.keyCalls, 2);
    pumpAppEventsWithTimeout(0);
    assert(a.keyCalls == 2 && b.keyCalls == 0 && w.keyEventQueue.count == 0);

    // Reentrancy: a removes itself and b (later in the snapshot) mid-dispatch,
    // and adds c, which first sees the next event. b must not be called.
    FilterProbe c = { 0 };
    a.consumeKeys = NO; a.removeSelf = YES; a.removeOther = &b; a.addOther = &c;
    pumpKey(w, key(w, @"d", 2), &a.keyCalls, 3);
    assert(a.keyCalls == 3 && b.keyCalls == 0 && c.keyCalls == 0);
    assert(w.keyEventQueue.count == 1); // nothing consumed: routed normally
    assert(g_event_filter_count == 1 && g_event_filters[0].ctx == &c);
    dispatchToClient(w);
    pumpKey(w, key(w, @"e", 14), &c.keyCalls, 1);
    assert(a.keyCalls == 3 && c.keyCalls == 1 && w.keyEventQueue.count == 1);
    dispatchToClient(w);
    // Self-removal while consuming: the event is still consumed, exactly once.
    c.consumeKeys = YES; c.removeSelf = YES;
    pumpKey(w, key(w, @"f", 3), &c.keyCalls, 2);
    pumpAppEventsWithTimeout(0);
    assert(c.keyCalls == 2 && w.keyEventQueue.count == 0 && g_event_filter_count == 0);

    // Fixed capacity: no allocation, add fails when full, remove frees a slot.
    FilterProbe many[ZENIT_MAC_EVENT_FILTER_CAPACITY + 1];
    memset(many, 0, sizeof(many));
    for (int i = 0; i < ZENIT_MAC_EVENT_FILTER_CAPACITY; i++)
        assert(macos_add_native_event_filter(probeFilter, &many[i]) == 1);
    assert(macos_add_native_event_filter(probeFilter, &many[ZENIT_MAC_EVENT_FILTER_CAPACITY]) == 0);
    macos_remove_native_event_filter(probeFilter, &many[3]);
    macos_remove_native_event_filter(probeFilter, &many[3]); // idempotent
    assert(macos_add_native_event_filter(probeFilter, &many[ZENIT_MAC_EVENT_FILTER_CAPACITY]) == 1);
    // Off the main thread registration is refused.
    __block int offMain = -1;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    FilterProbe *freed = &many[3];
    [NSThread detachNewThreadWithBlock:^{
        offMain = macos_add_native_event_filter(probeFilter, freed);
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    assert(offMain == 0);
    for (int i = 0; i <= ZENIT_MAC_EVENT_FILTER_CAPACITY; i++) macos_remove_native_event_filter(probeFilter, &many[i]);
    assert(g_event_filter_count == 0);
    // Unregistered again: routing unchanged.
    enqueue(@[key(w, @"g", 5)]);
    for (int i = 0; i < 16 && w.keyEventQueue.count == 0; i++) pumpAppEventsWithTimeout(0);
    assert(w.keyEventQueue.count == 1);
    dispatchToClient(w);
    fprintf(stderr, "PASS: native event filters: default routing, consumption, chain order, wake exclusion, reentrant add/remove, main thread and fixed capacity\n");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        testScrollDeltaUnits();
        macos_init_app();
        void *ptr = macos_create_window(400, 240, "zenit input pump regression");
        assert(ptr);
        WindowWrapper *w = (__bridge WindowWrapper *)ptr;
        verifyResizeCursors(w);
        if (argc == 2 && strcmp(argv[1], "--cursors-only") == 0) {
            macos_destroy_window(ptr);
            return 0;
        }
        document = [NSMutableString string];
        verifyCandidateAnchor(w);
        verifyScrollNormalization(w);
        verifyScrollLifecycle(w);
        if (argc == 2 && strcmp(argv[1], "--system-ime") == 0) {
            // Real keyboard delivery requires an active application. Wait on
            // that OS condition only, never on IME readiness or a fixed delay.
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
            [[NSRunningApplication currentApplication] activateWithOptions:
                NSApplicationActivateIgnoringOtherApps | NSApplicationActivateAllWindows];
            while ((!NSApp.active || !w.window.keyWindow) && deadline.timeIntervalSinceNow > 0) {
                pumpAppEventsWithTimeout(10);
                dispatchToClient(w);
            }
            if (!NSApp.active || !w.window.keyWindow) {
                fprintf(stderr, "FAIL: OS activation precondition active=%d key=%d\n",
                        NSApp.active, w.window.keyWindow);
                macos_destroy_window(ptr);
                return 2;
            }
            NSString *source = w.metalView.inputContext.selectedKeyboardInputSource;
            const BOOL chinese = [source isEqualToString:@"com.apple.inputmethod.SCIM.WBX"] ||
                [source isEqualToString:@"com.apple.inputmethod.SCIM.ITABC"];
            const BOOL japanese = [source isEqualToString:@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"];
            if (!chinese && !japanese) {
                fprintf(stderr, "SKIP: --system-ime supports Apple Wubi/Pinyin/Japanese\n");
                macos_destroy_window(ptr);
                return 3;
            }
            // No activation warmup or sacrificial key: exercise the current
            // system input method on this window's first text key.
            macos_set_text_input_enabled(ptr, 1);
            verifySystemComposition(w, japanese);
            fprintf(stderr, "PASS: system IME first key composes and commits without warmup\n");

            void *childPtr = macos_create_window(400, 240, "input child");
            WindowWrapper *child = (__bridge WindowWrapper *)childPtr;
            macos_set_text_input_enabled(childPtr, 1);
            verifySystemComposition(child, japanese);
            macos_begin_window_close(childPtr);
            [w.window makeKeyAndOrderFront:nil];
            deadline = [NSDate dateWithTimeIntervalSinceNow:3];
            while (!macos_window_close_completed(childPtr) && deadline.timeIntervalSinceNow > 0) {
                pumpAppEventsWithTimeout(10);
                dispatchToClient(child);
                dispatchToClient(w);
            }
            assert(macos_window_close_completed(childPtr));
            macos_destroy_window(childPtr);
            verifySystemComposition(w, japanese);
            fprintf(stderr, "PASS: original window first IME key after child destruction\n");
            macos_destroy_window(ptr);
            return 0;
        }
        SECTION(verifyTitlebarDoubleClick(w));
        SECTION(verifyNonKeyPanelTitlebar(w));
        SECTION(verifyHideAndReopen(w));
        SECTION(verifyMinimumContentSize());
        SECTION(verifyUnmarkAndDiscard(w));
        SECTION(verifyExplicitReplacementCommit(w));
        SECTION(verifyCompositionStartsNewInsertIdentity(w));
        SECTION(verifyRejectedReplacement(w));
        SECTION(verifyAppliedMarkedOrigin(w));
        // Consume startup AppKit notifications before placing a controlled
        // burst at the front of this process's queue.
        for (int i = 0; i < 16; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(w); }
        PumpInputContext *probe = [[PumpInputContext alloc] initWithClient:w.metalView];
        probe.selections = [NSMutableArray array];
        w.metalView.zenitInputContext = probe;
        w.lastKeyboardInputSource = probe.selectedKeyboardInputSource;
        SECTION(verifyKeyboardIsolation(w, probe));
        SECTION(verifyReservedChords(w, probe));
        SECTION(verifyCompositionCommandOwnership(w));
        SECTION(verifyNativeEventFilters(w));
        SECTION(verifySourceTransitionPreservesFirstLetter(w, YES));
        SECTION(verifySourceTransitionPreservesFirstLetter(w, NO));
        SECTION(verifyDragMotionBatch(w));
        SECTION(verifyQueuedTextBeforeFocusClick(w, probe));

        // First click and first key queued together: the old pump consumed
        // both with textInputEnabled=NO and irretrievably lost the first key.
        for (int iteration = 0; iteration < 32; iteration++) {
            [document setString:@""];
            probe.calls = 0;
            [probe.selections removeAllObjects];
            macos_set_text_input_enabled(ptr, 0);
            dispatchToClient(w);
            enqueue(@[click(w, NSEventTypeLeftMouseDown), click(w, NSEventTypeLeftMouseUp),
                      key(w, @"a", 0), key(w, @"b", 11)]);
            for (int i = 0; i < 8; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(w); }
            assert([document isEqualToString:@"ab"]);
            assert(probe.calls == 2);
            assert(([probe.selections isEqualToArray:@[@0, @1]]));
        }
        fprintf(stderr, "PASS: 32 click + first-key bursts and live selection ordering\n");

        // A preedit produced outside the pump must reach Zig even when the
        // next pump was asked to block indefinitely. It must also precede
        // the already queued key's live-client query.
        [document setString:@""];
        [probe.selections removeAllObjects];
        zenitEnqueueInputText(w, @"x");
        enqueue(@[key(w, @"y", 16)]);
        pumpAppEventsWithTimeout(UINT32_MAX);
        assert(probe.selections.count == 0);
        dispatchToClient(w);
        pumpAppEventsWithTimeout(0);
        dispatchToClient(w);
        assert([document isEqualToString:@"xy"]);
        assert([probe.selections isEqualToArray:@[@1]]);
        fprintf(stderr, "PASS: out-of-pump text is dispatched before waiting/interpreting\n");

        // An IMK callback can run *inside* nextEvent's wait without producing
        // a keyboard NSEvent. It must wake the app, not wait for another key.
        for (int i = 0; i < 8; i++) { pumpAppEventsWithTimeout(0); dispatchToClient(w); }
        __block BOOL callbackRan = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            callbackRan = YES;
            zenitEnqueueInputText(w, @"z");
        });
        NSDate *waitStart = [NSDate date];
        pumpAppEventsWithTimeout(2000);
        assert(callbackRan);
        assert(-waitStart.timeIntervalSinceNow < 1.0);
        assert(w.inputTextQueue.count == 1);
        dispatchToClient(w);
        assert([document isEqualToString:@"xyz"]);
        fprintf(stderr, "PASS: asynchronous text callback wakes an idle native pump\n");

        // The same first-key ordering must apply to composition callbacks.
        macos_set_text_input_enabled(ptr, 0);
        dispatchToClient(w);
        probe.compose = YES;
        probe.calls = 0;
        enqueue(@[click(w, NSEventTypeLeftMouseDown), key(w, @"n", 45)]);
        BOOL sawPreedit = NO;
        for (int i = 0; i < 4; i++) {
            pumpAppEventsWithTimeout(0);
            for (ZenitTextEventPacket *packet in w.imePreeditQueue)
                if ([packet.text isEqualToString:@"n"]) sawPreedit = YES;
            dispatchToClient(w);
        }
        assert(probe.calls == 1 && sawPreedit);
        fprintf(stderr, "PASS: first composition key after focus transition\n");
        macos_destroy_window(ptr);
    }
    return 0;
}
