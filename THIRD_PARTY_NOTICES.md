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

## Dictagram (mixed Persian + English pipeline ideas)

- Source: https://github.com/Evilenor/Dictagram
- License: GPL-3.0-or-later
- Used in VoiceAccept v2.2.0: the ideas and thresholds of the mixed
  Persian + English TinyASR coordinator (script judge `fa.tzf`, `latinShare`,
  `englishAfterAll`, `readAgain`, second-ear gap filling, `movedOn`/`turn`).
  The implementation in `lib/inference/mixed_asr_pipeline.dart` is original
  Dart code written for VoiceAccept's architecture — no Dictagram source file
  is copied or bundled. TinyASR itself (https://github.com/dkaraush/tinyasr)
  is GPL-3.0-or-later; model weights (`fa.tzf`, `en-ru-uk.tzf`, …) are
  downloaded separately from Hugging Face by the user.
