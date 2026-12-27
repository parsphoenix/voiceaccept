/*
 * Copyright (C) 2021-2025 The FlorisBoard Contributors
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 * http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 * ---------------------------------------------------------------------------
 * Ported into VoiceAccept v1.8.0 from FlorisBoard's
 * `ime/text/key/KeyCode.kt` (https://github.com/florisboard/florisboard).
 * The subset of key codes used by the English (QWERTY) and Persian layouts is
 * kept, plus VoiceAccept's microphone key (VOICE_INPUT, already defined by
 * FlorisBoard). See THIRD_PARTY_NOTICES.md.
 */

package com.parsgrand.voiceaccept.keyboard

object KeyCode {
    const val UNSPECIFIED = 0

    const val SPACE = 32
    const val ESCAPE = 27
    const val ENTER = 10
    const val TAB = 9

    const val CTRL = -1
    const val ALT = -3
    const val FN = -5
    const val DELETE = -7
    const val DELETE_WORD = -8
    const val FORWARD_DELETE = -9
    const val FORWARD_DELETE_WORD = -10
    const val SHIFT = -11
    const val CAPS_LOCK = -13

    const val ARROW_LEFT = -21
    const val ARROW_RIGHT = -22
    const val ARROW_UP = -23
    const val ARROW_DOWN = -24

    const val CLIPBOARD_COPY = -31
    const val CLIPBOARD_CUT = -32
    const val CLIPBOARD_PASTE = -33
    const val CLIPBOARD_SELECT_ALL = -35

    const val VIEW_CHARACTERS = -201
    const val VIEW_SYMBOLS = -202
    const val VIEW_SYMBOLS2 = -203
    const val VIEW_NUMERIC = -204

    const val IME_UI_MODE_TEXT = -211
    const val IME_UI_MODE_MEDIA = -212
    const val IME_UI_MODE_CLIPBOARD = -213

    const val IME_SUBTYPE_PICKER = -224
    const val LANGUAGE_SWITCH = -227

    const val IME_SHOW_UI = -231
    const val IME_HIDE_UI = -232
    const val VOICE_INPUT = -233

    const val MULTIPLE_CODE_POINTS = -902
    const val NOOP = -999

    const val KESHIDA = 1600
    const val HALF_SPACE = 8204

    const val CJK_SPACE = 12288
}
