// Real bridge queue reads, with no global input or system input-source changes.
#import "../window_bridge.m"
#include "no_render_copy.inc"
// Standalone empty accessibility fixture; no untracked helper dependency.
uint64_t zenit_a11y_focused(uint32_t window_id) { return UINT32_MAX; }
int zenit_a11y_value(uint32_t window_id, uint64_t handle, char *buf, int buf_len) { return 0; }
int zenit_a11y_text_selection(uint32_t window_id, uint64_t handle, uint32_t *start, uint32_t *end, uint32_t *caret) { return 0; }
int zenit_a11y_text_range_at_point(uint32_t window_id, uint64_t handle, float x, float y, uint32_t *start_utf8, uint32_t *end_utf8) { return 0; }
int zenit_a11y_root_count(uint32_t window_id) { return 0; }
uint64_t zenit_a11y_root_at(uint32_t window_id, int idx) { return UINT32_MAX; }
int zenit_a11y_exists(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_a11y_children_count(uint32_t window_id, uint64_t parent_raw) { return 0; }
uint64_t zenit_a11y_children_at(uint32_t window_id, uint64_t parent_raw, int idx) { return 0; }
int zenit_a11y_role(uint32_t window_id, uint64_t handle) { return 0; }
uint32_t zenit_a11y_state(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_a11y_label(uint32_t window_id, uint64_t handle, char *buf, int buf_len) { return 0; }
int zenit_a11y_description(uint32_t window_id, uint64_t handle, char *buf, int buf_len) { return 0; }
int zenit_a11y_numeric_value(uint32_t window_id, uint64_t handle, float *now, float *min, float *max) { return 0; }
int zenit_a11y_frame(uint32_t window_id, uint64_t handle, float *x, float *y, float *width, float *height) { return 0; }
uint8_t zenit_a11y_actions(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_a11y_perform_action(uint32_t window_id, uint64_t handle, uint8_t action) { return 0; }
uint8_t zenit_a11y_text_capabilities(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_a11y_set_text_selection(uint32_t window_id, uint64_t handle, uint32_t start_utf8, uint32_t end_utf8) { return 0; }
int zenit_a11y_set_focus(uint32_t window_id, uint64_t handle, int focused) { return 0; }
int zenit_a11y_set_text_value(uint32_t window_id, uint64_t handle, const char *bytes, int len) { return 0; }
int zenit_a11y_text_visible_range(uint32_t window_id, uint64_t handle, uint32_t *start, uint32_t *end) { return 0; }
int zenit_a11y_text_frame(uint32_t window_id, uint64_t handle, uint32_t start_utf8, uint32_t end_utf8, float *x, float *y, float *width, float *height) { return 0; }
int zenit_a11y_set_numeric_value(uint32_t window_id, uint64_t handle, float value) { return 0; }
uint8_t zenit_a11y_numeric_capabilities(uint32_t window_id, uint64_t handle) { return 0; }
uint64_t zenit_a11y_parent(uint32_t window_id, uint64_t handle) { return UINT32_MAX; }
uint64_t zenit_a11y_active_descendant(uint32_t window_id, uint64_t handle) { return UINT32_MAX; }
uint64_t zenit_a11y_hit_test(uint32_t window_id, float x, float y) { return UINT32_MAX; }
uint8_t zenit_a11y_orientation(uint32_t window_id, uint64_t handle) { return 0; }
uint8_t zenit_a11y_sort_direction(uint32_t window_id, uint64_t handle) { return 0; }
uint16_t zenit_a11y_level(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_a11y_row_index_range(uint32_t window_id, uint64_t handle, uint32_t *index, uint32_t *span) { return 0; }
int zenit_a11y_column_index_range(uint32_t window_id, uint64_t handle, uint32_t *index, uint32_t *span) { return 0; }
int zenit_a11y_placeholder(uint32_t window_id, uint64_t handle, char *buf, int buf_len) { return 0; }
int zenit_a11y_identifier(uint32_t window_id, uint64_t handle, char *buf, int buf_len) { return 0; }
int zenit_a11y_collection_info(uint32_t window_id, uint64_t handle, uint32_t *count, uint32_t *first_visible, uint32_t *visible_len) { return 0; }
uint64_t zenit_a11y_collection_row_at(uint32_t window_id, uint64_t handle, uint32_t index) { return UINT32_MAX; }
int zenit_a11y_commit_scroll_to_visible(uint32_t window_id, uint64_t handle) { return 0; }
int zenit_ax_in_frame_service(void) { return 0; }
uint32_t zenit_a11y_set_size(uint32_t window_id, uint64_t handle) { return 0; }
void zenit_a11y_preferences_changed(void) {}
#include <assert.h>
uint64_t zenit_text_input_length(uint32_t w) { return 0; }
int zenit_text_input_copy(uint32_t w, uint64_t s, char *b, int n) { return 0; }
int zenit_text_input_selection(uint32_t w, uint32_t *s, uint32_t *e, uint32_t *c) { return 0; }
int zenit_text_input_frame(uint32_t w, uint32_t s, uint32_t e, float *x, float *y, float *a, float *b) { return 0; }
int zenit_text_input_range_at_point(uint32_t w, float x, float y, uint32_t *s, uint32_t *e) { return 0; }
uint64_t zenit_text_input_utf16_for_utf8(uint32_t w, uint64_t n) { return n; }
uint64_t zenit_text_input_utf8_for_utf16(uint32_t w, uint64_t n) { return n; }

void zenit_test_menu_reset(void) { g_menu_actions=[NSMutableArray array]; }
void zenit_test_menu_enqueue(uint64_t window_id, int action) { pushMenuActionForWindow((MenuActionType)action,window_id); }

@interface PasteMenuProbeApp : NSApplication
@property (nonatomic, strong) NSWindow *probeWindow;
@end

@implementation PasteMenuProbeApp
- (NSWindow *)keyWindow { return self.probeWindow; }
@end

static void expectPastePacket(WindowWrapper *wrapper) {
    uint16_t code = 0;
    uint32_t modifiers = 0;
    char character = 0;
    int pressed = 0;
    void *handle = (__bridge void *)wrapper;
    assert(macos_get_key_event(handle, &code, &modifiers, &character, &pressed, NULL) == 1);
    assert(code == 9 && modifiers == NSEventModifierFlagCommand && character == 'v' && pressed);
    assert(macos_get_key_event(handle, &code, &modifiers, &character, &pressed, NULL) == 0);
}

static void testStandardPasteMenu(void) {
    PasteMenuProbeApp *app = (PasteMenuProbeApp *)[PasteMenuProbeApp sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSRect frame = NSMakeRect(0, 0, 200, 200);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    MetalView *view = [[MetalView alloc] initWithFrame:frame];
    window.contentView = view;
    WindowWrapper *wrapper = [WindowWrapper new];
    wrapper.window = window;
    wrapper.metalView = view;
    registerWindowWrapper(window, wrapper);
    app.probeWindow = window;
    assert([window makeFirstResponder:view]);

    assert(macos_menu_begin());
    assert(macos_menu_add_menu(1, 0, "Edit", 4));
    assert(macos_menu_add_item(2, 1, "Paste", 5, "v", 1, 8, 12, 0, 1, 0));
    assert(macos_menu_commit());
    NSMenuItem *item = [app.mainMenu itemAtIndex:0].submenu.itemArray.firstObject;
    assert([app targetForAction:item.action to:nil from:item] == view);
    NSEvent *cmdV = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                              modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:window.windowNumber
                                    context:nil characters:@"v" charactersIgnoringModifiers:@"v" isARepeat:NO keyCode:9];
    assert([app.mainMenu performKeyEquivalent:cmdV]);
    expectPastePacket(wrapper);
    assert([app sendAction:item.action to:nil from:item]);
    expectPastePacket(wrapper);
    unregisterWindowWrapper(window);
    app.probeWindow = nil;
    [window close];
    fprintf(stderr, "PASS: standard Paste menu and shortcut each queue one Cmd+V\n");
}

#ifndef ZENIT_MENU_ACTIONS_NO_MAIN
int main(void) {
 @autoreleasepool {
  zenit_test_menu_reset();
  for (int i=0;i<40;i++) pushMenuAction(MenuActionSaveAs);
  int count=0; while (macos_get_menu_action()!=0) count++;
  assert(count==40);
  for (int i=0;i<300;i++) pushMenuActionForWindow((MenuActionType)(i%10+1),i%2?1001:2002);
  assert(zenitHasPendingMenuCommands());
  for (int i=0;i<300;i++) { uint64_t window; int action; assert(macos_get_menu_action_event(&window,&action)==1); assert(window==(i%2?1001:2002) && action==i%10+1); }
  pushMenuActionForWindow(MenuActionSaveAs,1001);
  pushMenuActionForWindow(MenuActionOpenFile,0);
  pushMenuActionForWindow(MenuActionCloseWindow,2002);
  macos_menu_discard_window_commands(1001);
  uint64_t window; int action;
  assert(macos_get_menu_action_event(&window,&action)==1 && window==0 && action==MenuActionOpenFile);
  assert(macos_get_menu_action_event(&window,&action)==1 && window==2002 && action==MenuActionCloseWindow);
  assert(macos_get_menu_action_event(&window,&action)==0);
  fprintf(stderr,"PASS: legacy 40/300 actions, captured window IDs, ordered delivery and scoped cleanup\n");
  testStandardPasteMenu();
 }
 return 0;
}
#endif
