#include "desktop_bridge.h"

#include <cairo.h>
#include <cmath>
#include <cstring>
#include <string>

#ifdef VOICEACCEPT_HAVE_X11
#include <gdk/gdkx.h>
#include <X11/Xlib.h>
#include <X11/keysym.h>
#endif

namespace {

constexpr int kPillWidth = 236;
constexpr int kPillHeight = 54;
constexpr double kPi = 3.14159265358979323846;

enum PillState { kPillIdle = 0, kPillListening = 1, kPillTranscribing = 2, kPillPaused = 3, kPillDone = 4 };

int parse_pill_state(const char* state) {
  if (state == nullptr) return kPillIdle;
  if (std::strcmp(state, "listening") == 0) return kPillListening;
  if (std::strcmp(state, "transcribing") == 0) return kPillTranscribing;
  if (std::strcmp(state, "paused") == 0) return kPillPaused;
  if (std::strcmp(state, "done") == 0) return kPillDone;
  return kPillIdle;
}

void rounded_rect(cairo_t* cr, double x, double y, double w, double h, double r) {
  if (r > w / 2.0) r = w / 2.0;
  if (r > h / 2.0) r = h / 2.0;
  cairo_new_sub_path(cr);
  cairo_arc(cr, x + w - r, y + r, r, -kPi / 2.0, 0);
  cairo_arc(cr, x + w - r, y + h - r, r, 0, kPi / 2.0);
  cairo_arc(cr, x + r, y + h - r, r, kPi / 2.0, kPi);
  cairo_arc(cr, x + r, y + r, r, kPi, 3.0 * kPi / 2.0);
  cairo_close_path(cr);
}

}  // namespace

struct _DesktopBridge {
  FlMethodChannel* channel = nullptr;
  GtkWindow* main_window = nullptr;

  GtkWindow* pill_window = nullptr;
  GtkWidget* pill_area = nullptr;
  guint tick_id = 0;
  gboolean pill_has_rgba = FALSE;
  gboolean pill_visible = FALSE;

  double level = 0.0;
  int state = kPillIdle;
  double phase = 0.0;

  // Pill drag / click tracking.
  gboolean dragging = FALSE;
  gboolean moved = FALSE;
  int press_x = 0;
  int press_y = 0;
  int offset_x = 0;
  int offset_y = 0;

  // X11 global hotkey state.
  int hotkey_keycode = 0;
  unsigned int hotkey_mods = 0;
  gboolean filter_installed = FALSE;
  gboolean registered = FALSE;
};

namespace {

void invoke_dart(DesktopBridge* bridge, const char* method) {
  if (bridge->channel == nullptr) return;
  fl_method_channel_invoke_method(bridge->channel, method, nullptr, nullptr, nullptr, nullptr);
}

gboolean on_pill_draw(GtkWidget* widget, cairo_t* cr, gpointer user_data) {
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  const double w = static_cast<double>(gtk_widget_get_allocated_width(widget));
  const double h = static_cast<double>(gtk_widget_get_allocated_height(widget));

  if (bridge->pill_has_rgba) {
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgba(cr, 0, 0, 0, 0);
    cairo_paint(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  } else {
    cairo_set_source_rgb(cr, 0.086, 0.094, 0.114);
    cairo_paint(cr);
  }

  // Sleek dark pill body.
  rounded_rect(cr, 1.0, 1.0, w - 2.0, h - 2.0, h / 2.0);
  cairo_set_source_rgba(cr, 0.086, 0.094, 0.114, 0.96);
  cairo_fill_preserve(cr);
  cairo_set_source_rgba(cr, 0.24, 0.29, 0.38, 0.9);
  cairo_set_line_width(cr, 1.2);
  cairo_stroke(cr);

  const bool active = bridge->state == kPillListening;
  const bool paused = bridge->state == kPillPaused;
  const bool transcribing = bridge->state == kPillTranscribing;
  const bool done = bridge->state == kPillDone;

  // Pulsing status dot.
  const double pulse = 0.5 + 0.5 * std::sin(bridge->phase);
  double dot_r = 4.2;
  double dot_alpha = 1.0;
  double dot_red = 0.6, dot_green = 0.66, dot_blue = 0.74;
  if (active) {
    dot_r = 4.2 + pulse * 1.6;
    dot_red = 0.13;
    dot_green = 0.83;
    dot_blue = 0.55;
  } else if (transcribing) {
    dot_r = 4.2 + pulse * 1.4;
    dot_alpha = 0.65 + 0.35 * pulse;
    dot_red = 0.96;
    dot_green = 0.62;
    dot_blue = 0.14;
  } else if (paused) {
    dot_red = 0.96;
    dot_green = 0.45;
    dot_blue = 0.40;
  } else if (done) {
    dot_r = 5.0;
    dot_red = 0.13;
    dot_green = 0.83;
    dot_blue = 0.55;
  }
  // Soft halo.
  cairo_arc(cr, 26.0, h / 2.0, dot_r + 4.0, 0, 2.0 * kPi);
  cairo_set_source_rgba(cr, dot_red, dot_green, dot_blue, 0.16 * dot_alpha);
  cairo_fill(cr);
  cairo_arc(cr, 26.0, h / 2.0, dot_r, 0, 2.0 * kPi);
  cairo_set_source_rgba(cr, dot_red, dot_green, dot_blue, dot_alpha);
  cairo_fill(cr);

  // Visible status word: REC / ... / II / OK (v2.0.1).
  const char* label = "";
  double label_red = 0.6, label_green = 0.66, label_blue = 0.74;
  if (active) {
    label = "REC";
    label_red = 0.13;
    label_green = 0.83;
    label_blue = 0.55;
  } else if (transcribing) {
    label = "...";
    label_red = 0.96;
    label_green = 0.62;
    label_blue = 0.14;
  } else if (paused) {
    label = "II";
    label_red = 0.96;
    label_green = 0.45;
    label_blue = 0.40;
  } else if (done) {
    label = "OK";
    label_red = 0.13;
    label_green = 0.83;
    label_blue = 0.55;
  }
  if (label[0] != '\0') {
    cairo_select_font_face(cr, "Sans", CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD);
    cairo_set_font_size(cr, 12.0);
    cairo_set_source_rgba(cr, label_red, label_green, label_blue, 1.0);
    cairo_move_to(cr, 42.0, h / 2.0 + 4.0);
    cairo_show_text(cr, label);
  }

  // Live RMS waveform bars (11 bars, teal -> blue gradient).
  const int bars = 11;
  const double bar_w = 5.0;
  const double gap = 4.0;
  const double total_w = bars * bar_w + (bars - 1) * gap;
  const double start_x = 96.0 + (w - 96.0 - 8.0 - total_w) / 2.0;
  const double max_h = h - 20.0;
  for (int i = 0; i < bars; i++) {
    double amp = bridge->level;
    if (paused || transcribing || done || bridge->state == kPillIdle) amp = 0.0;
    const double wave = 0.35 + 0.65 * (0.5 + 0.5 * std::sin(static_cast<double>(i) * 0.82 + bridge->phase * 1.8));
    double bar_h = 4.0 + amp * (max_h - 4.0) * wave;
    if (bar_h > max_h) bar_h = max_h;
    if (bar_h < 3.0) bar_h = 3.0;
    const double x = start_x + i * (bar_w + gap);
    const double y = (h - bar_h) / 2.0;
    const double t = static_cast<double>(i) / static_cast<double>(bars - 1);
    const double red = 0.13 + (0.23 - 0.13) * t;
    const double green = 0.78 + (0.51 - 0.78) * t;
    const double blue = 0.55 + (0.96 - 0.55) * t;
    rounded_rect(cr, x, y, bar_w, bar_h, bar_w / 2.0);
    cairo_set_source_rgba(cr, red, green, blue, paused ? 0.45 : 0.95);
    cairo_fill(cr);
  }
  return TRUE;
}

gboolean on_pill_tick(gpointer user_data) {
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  bridge->phase += 0.22;
  if (bridge->pill_area != nullptr && bridge->pill_visible) {
    gtk_widget_queue_draw(bridge->pill_area);
  }
  return G_SOURCE_CONTINUE;
}

gboolean on_pill_button_press(GtkWidget* widget, GdkEventButton* event, gpointer user_data) {
  (void)widget;
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  if (event->type != GDK_BUTTON_PRESS || event->button != 1) return FALSE;
  int wx = 0, wy = 0;
  gtk_window_get_position(bridge->pill_window, &wx, &wy);
  bridge->press_x = static_cast<int>(event->x_root);
  bridge->press_y = static_cast<int>(event->y_root);
  bridge->offset_x = bridge->press_x - wx;
  bridge->offset_y = bridge->press_y - wy;
  bridge->dragging = TRUE;
  bridge->moved = FALSE;
  return TRUE;
}

gboolean on_pill_motion(GtkWidget* widget, GdkEventMotion* event, gpointer user_data) {
  (void)widget;
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  if (!bridge->dragging || bridge->pill_window == nullptr) return FALSE;
  const int x = static_cast<int>(event->x_root);
  const int y = static_cast<int>(event->y_root);
  if (std::abs(x - bridge->press_x) + std::abs(y - bridge->press_y) > 4) {
    bridge->moved = TRUE;
  }
  if (bridge->moved) {
    gtk_window_move(bridge->pill_window, x - bridge->offset_x, y - bridge->offset_y);
  }
  return TRUE;
}

gboolean on_pill_button_release(GtkWidget* widget, GdkEventButton* event, gpointer user_data) {
  (void)widget;
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  if (event->button != 1 || !bridge->dragging) return FALSE;
  bridge->dragging = FALSE;
  if (!bridge->moved) {
    invoke_dart(bridge, "onPillTap");
  }
  return TRUE;
}

void build_pill(DesktopBridge* bridge) {
  if (bridge->pill_window != nullptr) return;
  GtkWidget* window = gtk_window_new(GTK_WINDOW_POPUP);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_resizable(GTK_WINDOW(window), FALSE);
  gtk_window_set_accept_focus(GTK_WINDOW(window), FALSE);
  gtk_window_set_keep_above(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_default_size(GTK_WINDOW(window), kPillWidth, kPillHeight);
  gtk_window_set_type_hint(GTK_WINDOW(window), GDK_WINDOW_TYPE_HINT_UTILITY);

  GdkScreen* screen = gtk_widget_get_screen(window);
  GdkVisual* visual = screen != nullptr ? gdk_screen_get_rgba_visual(screen) : nullptr;
  if (visual != nullptr && gdk_screen_is_composited(screen)) {
    gtk_widget_set_visual(window, visual);
    bridge->pill_has_rgba = TRUE;
  }
  gtk_widget_set_app_paintable(window, TRUE);

  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_size_request(area, kPillWidth, kPillHeight);
  gtk_widget_add_events(area,
                        GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_BUTTON1_MOTION_MASK |
                            GDK_POINTER_MOTION_MASK);
  g_signal_connect(area, "draw", G_CALLBACK(on_pill_draw), bridge);
  g_signal_connect(area, "button-press-event", G_CALLBACK(on_pill_button_press), bridge);
  g_signal_connect(area, "motion-notify-event", G_CALLBACK(on_pill_motion), bridge);
  g_signal_connect(area, "button-release-event", G_CALLBACK(on_pill_button_release), bridge);
  gtk_container_add(GTK_CONTAINER(window), area);

  bridge->pill_window = GTK_WINDOW(window);
  bridge->pill_area = area;
}

void position_pill_bottom_center(DesktopBridge* bridge) {
  if (bridge->pill_window == nullptr) return;
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return;
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr) monitor = gdk_display_get_monitor(display, 0);
  if (monitor == nullptr) return;
  GdkRectangle geo;
  gdk_monitor_get_workarea(monitor, &geo);
  const int x = geo.x + (geo.width - kPillWidth) / 2;
  const int y = geo.y + geo.height - kPillHeight - 72;
  gtk_window_move(bridge->pill_window, x, y);
}

void pill_show(DesktopBridge* bridge, double level, int state) {
  build_pill(bridge);
  bridge->level = level < 0.0 ? 0.0 : (level > 1.0 ? 1.0 : level);
  bridge->state = state;
  if (!bridge->pill_visible) {
    position_pill_bottom_center(bridge);
    gtk_widget_show_all(GTK_WIDGET(bridge->pill_window));
    bridge->pill_visible = TRUE;
  }
  if (bridge->tick_id == 0) {
    bridge->tick_id = g_timeout_add(33, on_pill_tick, bridge);
  }
  if (bridge->pill_area != nullptr) gtk_widget_queue_draw(bridge->pill_area);
}

void pill_hide(DesktopBridge* bridge) {
  if (bridge->pill_window != nullptr && bridge->pill_visible) {
    gtk_widget_hide(GTK_WIDGET(bridge->pill_window));
  }
  bridge->pill_visible = FALSE;
}

#ifdef VOICEACCEPT_HAVE_X11
int ignore_x_error(Display* /*display*/, XErrorEvent* /*event*/) {
  return 0;
}

GdkFilterReturn root_event_filter(GdkXEvent* gxevent, GdkEvent* /*event*/, gpointer data) {
  auto* bridge = static_cast<DesktopBridge*>(data);
  auto* xevent = reinterpret_cast<XEvent*>(gxevent);
  if (bridge == nullptr || xevent == nullptr) return GDK_FILTER_CONTINUE;
  if (xevent->type == KeyPress && bridge->hotkey_keycode != 0) {
    const XKeyEvent* key = &xevent->xkey;
    const unsigned int ignored = LockMask | Mod2Mask;
    if (static_cast<int>(key->keycode) == bridge->hotkey_keycode &&
        (key->state & ~ignored) == bridge->hotkey_mods) {
      invoke_dart(bridge, "onGlobalHotkey");
    }
  }
  return GDK_FILTER_CONTINUE;
}

void unregister_hotkey(DesktopBridge* bridge) {
  if (!bridge->registered) return;
  GdkWindow* root = gdk_get_default_root_window();
  if (bridge->filter_installed && root != nullptr) {
    gdk_window_remove_filter(root, root_event_filter, bridge);
  }
  bridge->filter_installed = FALSE;
  Display* display = GDK_DISPLAY_XDISPLAY(gdk_display_get_default());
  if (display != nullptr && bridge->hotkey_keycode != 0) {
    XUngrabKey(display, bridge->hotkey_keycode, bridge->hotkey_mods, DefaultRootWindow(display));
    XSync(display, False);
  }
  bridge->hotkey_keycode = 0;
  bridge->hotkey_mods = 0;
  bridge->registered = FALSE;
}

gboolean register_hotkey(DesktopBridge* bridge, const std::string& hotkey) {
  unregister_hotkey(bridge);
  GdkDisplay* gdk_display = gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_X11_DISPLAY(gdk_display)) return FALSE;

  bool ctrl = false, shift = false, alt = false, meta = false;
  std::string key_name;
  size_t start = 0;
  while (start <= hotkey.size()) {
    size_t plus = hotkey.find('+', start);
    std::string token = hotkey.substr(start, plus == std::string::npos ? std::string::npos : plus - start);
    // trim spaces
    while (!token.empty() && (token.front() == ' ' || token.front() == '\t')) token.erase(token.begin());
    while (!token.empty() && (token.back() == ' ' || token.back() == '\t')) token.pop_back();
    std::string lower;
    for (char c : token) lower.push_back(static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
    if (lower == "ctrl" || lower == "control") {
      ctrl = true;
    } else if (lower == "shift") {
      shift = true;
    } else if (lower == "alt") {
      alt = true;
    } else if (lower == "win" || lower == "super" || lower == "meta") {
      meta = true;
    } else if (!token.empty()) {
      if (!key_name.empty()) return FALSE;
      key_name = token;
    }
    if (plus == std::string::npos) break;
    start = plus + 1;
  }
  if (key_name.empty() || (!ctrl && !shift && !alt && !meta)) return FALSE;
  std::string lower_key;
  for (char c : key_name) lower_key.push_back(static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
  if (lower_key == "enter" || lower_key == "return") lower_key = "Return";
  if (lower_key == "tab") lower_key = "Tab";
  if (lower_key.size() >= 2 && lower_key.size() <= 3 && lower_key[0] == 'f') {
    bool all_digits = true;
    for (size_t i = 1; i < lower_key.size(); i++) {
      if (lower_key[i] < '0' || lower_key[i] > '9') all_digits = false;
    }
    if (all_digits) {
      for (char& c : lower_key) c = static_cast<char>(c >= 'a' && c <= 'z' ? c - 'a' + 'A' : c);
    }
  }
  KeySym keysym = XStringToKeysym(lower_key.c_str());
  if (keysym == NoSymbol && lower_key.size() == 1) keysym = XStringToKeysym(lower_key.c_str());
  if (keysym == NoSymbol) return FALSE;

  Display* display = GDK_DISPLAY_XDISPLAY(gdk_display);
  const KeyCode keycode = XKeysymToKeycode(display, keysym);
  if (keycode == 0) return FALSE;
  unsigned int mods = 0;
  if (ctrl) mods |= ControlMask;
  if (shift) mods |= ShiftMask;
  if (alt) mods |= Mod1Mask;
  if (meta) mods |= Mod4Mask;

  XErrorHandler old = XSetErrorHandler(ignore_x_error);
  XGrabKey(display, keycode, mods, DefaultRootWindow(display), True, GrabModeAsync, GrabModeAsync);
  XSync(display, False);
  XSetErrorHandler(old);

  GdkWindow* root = gdk_get_default_root_window();
  if (root != nullptr) {
    gdk_window_add_filter(root, root_event_filter, bridge);
    bridge->filter_installed = TRUE;
  }
  bridge->hotkey_keycode = static_cast<int>(keycode);
  bridge->hotkey_mods = mods;
  bridge->registered = TRUE;
  return TRUE;
}
#endif  // VOICEACCEPT_HAVE_X11

void respond_bool(FlMethodCall* method_call, bool value) {
  g_autoptr(FlValue) result = fl_value_new_bool(value);
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond: %s", error->message);
  }
}

void respond_null(FlMethodCall* method_call) {
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond: %s", error->message);
  }
}

void method_call_handler(FlMethodChannel* /*channel*/, FlMethodCall* method_call, gpointer user_data) {
  auto* bridge = static_cast<DesktopBridge*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (std::strcmp(method, "pillShow") == 0) {
    double level = 0.0;
    int state = kPillIdle;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* lv = fl_value_lookup_string(args, "level");
      if (lv != nullptr && fl_value_get_type(lv) == FL_VALUE_TYPE_FLOAT) level = fl_value_get_float(lv);
      FlValue* sv = fl_value_lookup_string(args, "state");
      if (sv != nullptr && fl_value_get_type(sv) == FL_VALUE_TYPE_STRING) {
        state = parse_pill_state(fl_value_get_string(sv));
      }
    }
    pill_show(bridge, level, state);
    respond_bool(method_call, true);
    return;
  }
  if (std::strcmp(method, "pillUpdate") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* lv = fl_value_lookup_string(args, "level");
      if (lv != nullptr && fl_value_get_type(lv) == FL_VALUE_TYPE_FLOAT) {
        double level = fl_value_get_float(lv);
        bridge->level = level < 0.0 ? 0.0 : (level > 1.0 ? 1.0 : level);
      }
      FlValue* sv = fl_value_lookup_string(args, "state");
      if (sv != nullptr && fl_value_get_type(sv) == FL_VALUE_TYPE_STRING) {
        bridge->state = parse_pill_state(fl_value_get_string(sv));
      }
      if (bridge->pill_area != nullptr) gtk_widget_queue_draw(bridge->pill_area);
    }
    respond_null(method_call);
    return;
  }
  if (std::strcmp(method, "pillHide") == 0) {
    pill_hide(bridge);
    respond_null(method_call);
    return;
  }
  if (std::strcmp(method, "registerHotkey") == 0) {
#ifdef VOICEACCEPT_HAVE_X11
    std::string hotkey;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* hv = fl_value_lookup_string(args, "hotkey");
      if (hv != nullptr && fl_value_get_type(hv) == FL_VALUE_TYPE_STRING) {
        hotkey = fl_value_get_string(hv);
      }
    }
    const bool ok = !hotkey.empty() && register_hotkey(bridge, hotkey);
    respond_bool(method_call, ok);
#else
    respond_bool(method_call, false);
#endif
    return;
  }
  if (std::strcmp(method, "unregisterHotkey") == 0) {
#ifdef VOICEACCEPT_HAVE_X11
    unregister_hotkey(bridge);
#endif
    respond_null(method_call);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

DesktopBridge* desktop_bridge_new(FlView* view, GtkWindow* main_window) {
  auto* bridge = new DesktopBridge();
  bridge->main_window = main_window;
  if (view != nullptr) {
    FlEngine* engine = fl_view_get_engine(view);
    FlBinaryMessenger* messenger = engine != nullptr ? fl_engine_get_binary_messenger(engine) : nullptr;
    if (messenger != nullptr) {
      g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
      bridge->channel = fl_method_channel_new(messenger, "com.parsgrand.voiceaccept/desktop",
                                              FL_METHOD_CODEC(codec));
      fl_method_channel_set_method_call_handler(bridge->channel, method_call_handler, bridge, nullptr);
    }
  }
  return bridge;
}

void desktop_bridge_free(DesktopBridge* bridge) {
  if (bridge == nullptr) return;
#ifdef VOICEACCEPT_HAVE_X11
  unregister_hotkey(bridge);
#endif
  if (bridge->tick_id != 0) {
    g_source_remove(bridge->tick_id);
    bridge->tick_id = 0;
  }
  if (bridge->pill_window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(bridge->pill_window));
    bridge->pill_window = nullptr;
    bridge->pill_area = nullptr;
  }
  if (bridge->channel != nullptr) {
    g_object_unref(bridge->channel);
    bridge->channel = nullptr;
  }
  delete bridge;
}
