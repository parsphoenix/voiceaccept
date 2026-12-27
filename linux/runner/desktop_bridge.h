#ifndef RUNNER_DESKTOP_BRIDGE_H_
#define RUNNER_DESKTOP_BRIDGE_H_

#include <gtk/gtk.h>
#include <flutter_linux/flutter_linux.h>

// v2.0.0 native desktop integration for the Linux runner:
//  - MethodChannel `com.parsgrand.voiceaccept/desktop`
//  - Always-on-top, focus-less floating dictation pill (GTK popup + cairo)
//  - X11 global hotkey (XGrabKey); on Wayland the Dart side falls back to the
//    `--toggle-dictation` trigger file.
typedef struct _DesktopBridge DesktopBridge;

DesktopBridge* desktop_bridge_new(FlView* view, GtkWindow* main_window);
void desktop_bridge_free(DesktopBridge* bridge);

#endif  // RUNNER_DESKTOP_BRIDGE_H_
