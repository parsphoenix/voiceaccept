# Third-party notices — VoiceAccept

## FlorisBoard (keyboard layouts & key model)

- Source: https://github.com/florisboard/florisboard
- License: Apache License 2.0 (full text: `android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt`)
- Copyright (C) 2021-2025 The FlorisBoard Contributors
- Used in VoiceAccept v1.8.0: the English (QWERTY) and Persian character
  layout JSON rows, the bottom modifier rows and the symbol layers under
  `android/app/src/main/assets/floris/keyboard/`, plus the key code and
  layout data model adapted in `android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/`
  (Apache-2.0 headers preserved; parser re-implemented with `org.json`, view
  re-implemented with classic Android Views — no Jetpack Compose code or
  assets are bundled).
