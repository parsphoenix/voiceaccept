# Platform integration specs (Windows / Linux / iOS)

Android is fully implemented in Kotlin (`android/app/src/main/kotlin/com/parsgrand/voiceaccept`).
The other platforms are defined as contracts in
`lib/system_integration/desktop_ios_adapters.dart` (`TextInjector`, `FloatingHudAdapter`,
`GlobalHotkeyAdapter`, `PlatformAdapterSpec`) so the Dart UI/pipeline does not change when
the native plugins are added.

## Windows (Win32)
- **Hotkeys:** `RegisterHotKey` (e.g. `Ctrl+Space` or `Right Alt`) with both Push-to-Talk
  (key down → record, key up → stop) and Tap-to-Toggle. Implement `GlobalHotkeyAdapter`.
- **HUD:** borderless topmost window with `WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW`,
  anchored near the cursor or bottom-center; animated waveform driven by the level stream.
  Implement `FloatingHudAdapter`.
- **Text injection:** `SendInput` with `KEYEVENTF_UNICODE` for each UTF-16 code unit; fallback
  to snapshot → `Ctrl+V` → restore clipboard for apps blocking synthetic Unicode.
  Implement `TextInjector.injectText`.
- **Tray & startup:** tray icon (model/language quick switch), `HKCU\…\Run` start-on-boot.
- **Active window profiles:** `GetForegroundWindow` + `GetWindowThreadProcessId` → app profile
  (formal in mail, casual in chat, code-friendly in IDEs).

## Linux (X11 & Wayland)
- **Session detection:** `XDG_SESSION_TYPE`.
- **X11:** `XTestFakeKeyEvent` (or `xdotool type --clearmodifiers`) for text; XGrabKey for global
  hotkey; override-redirect always-on-top HUD window (`override_redirect=True`, `_NET_WM_STATE_ABOVE`).
- **Wayland:** `wtype` (virtual-keyboard-unstable-v1) or `ydotool` (`/dev/uinput`), clipboard
  restore fallback; GlobalShortcuts portal (`org.freedesktop.portal.GlobalShortcuts`) or a
  desktop shortcut that runs `voiceaccept --toggle-dictation` over a local IPC socket.
- **Tray:** `StatusNotifierItem` / `libayatana-appindicator`.

## iOS
- **Keyboard extension (`UIInputViewController`):** keyboard extensions cannot open the mic;
  tapping the mic activates the host app's background audio session (`AVAudioSession`,
  category `.record`, mode `.measurement`) via App Group + Darwin notification; the host
  transcribes with whisper.cpp and writes text back to the App Group; the keyboard observes
  the change and calls `textDocumentProxy.insertText(_:)` (or `setMarkedText` for partials).
- **Memory limit:** extensions have a ~50–70 MB ceiling — the model stays in the host app.
- **Shared storage:** App Group container for models, dictionary and config.
- **HUD:** Live Activity / Dynamic Island for recording state.

## Shared configuration between UI and native surfaces
`PlatformBridge.syncDictationConfig` persists the active model path, language, prompt,
post-processing toggles, thread/beam/temperature and VAD settings (SharedPreferences
`voiceaccept_cfg` on Android) so the IME, floating bubble and Quick Settings tile always use
the same settings as the Flutter UI.
