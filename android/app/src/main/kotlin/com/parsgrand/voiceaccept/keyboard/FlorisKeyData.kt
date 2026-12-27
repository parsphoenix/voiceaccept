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
 * Adapted for VoiceAccept v1.8.0 from FlorisBoard's `ime/keyboard/KeyData.kt`
 * and `ime/text/keyboard/TextKeyData.kt`. Only the data model and the layout
 * JSON semantics needed by the English (QWERTY) and Persian layouts are kept;
 * JSON parsing is re-implemented with Android's built-in org.json (no
 * kotlinx.serialization dependency). See THIRD_PARTY_NOTICES.md.
 */

package com.parsgrand.voiceaccept.keyboard

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

enum class KeyType {
    CHARACTER,
    MODIFIER,
    ENTER_EDITING,
    SYSTEM_GUI,
    NAVIGATION,
    FUNCTION,
    PLACEHOLDER,
    UNSPECIFIED;

    companion object {
        fun fromJson(value: String?): KeyType = when (value?.lowercase(Locale.ROOT)) {
            null, "", "character", "numeric" -> CHARACTER
            "modifier" -> MODIFIER
            "enter_editing" -> ENTER_EDITING
            "system_gui" -> SYSTEM_GUI
            "navigation" -> NAVIGATION
            "function" -> FUNCTION
            "placeholder" -> PLACEHOLDER
            "unspecified" -> UNSPECIFIED
            else -> UNSPECIFIED
        }
    }
}

/** A single key as described by a FlorisBoard layout JSON (TextKeyData). */
data class KeyData(
    val type: KeyType = KeyType.CHARACTER,
    val code: Int = KeyCode.UNSPECIFIED,
    val label: String = "",
    val groupId: Int = GROUP_DEFAULT,
) {
    fun isSpaceKey(): Boolean =
        type == KeyType.CHARACTER && (code == KeyCode.SPACE || code == KeyCode.CJK_SPACE || code == KeyCode.HALF_SPACE)

    /** The text sent to the InputConnection for a character key. */
    fun textToCommit(): String {
        if (code < KeyCode.SPACE) return ""
        return try {
            val cp = code
            if (cp == KeyCode.MULTIPLE_CODE_POINTS) label else String(Character.toChars(cp))
        } catch (_: Throwable) {
            label
        }
    }

    companion object {
        const val GROUP_DEFAULT = 0
        const val GROUP_LEFT = 1
        const val GROUP_RIGHT = 2
        const val GROUP_ENTER = 3

        fun placeholder(): KeyData = KeyData(type = KeyType.PLACEHOLDER, code = 0, label = "")
    }
}

enum class ShiftState { UNSHIFTED, SHIFTED }

enum class LayoutDirection { LTR, RTL }

/**
 * Parses the FlorisBoard layout JSON (rows of keys with `"$"` selectors) into
 * plain [KeyData] rows. Supports the selectors present in the bundled layouts:
 * `auto_text_key`, `text_key`, `variation_selector`, `layout_direction_selector`,
 * `case_selector`, `shift_state_selector` and `multi_text_key`.
 */
object FlorisLayoutParser {

    fun parseLayout(
        json: String,
        direction: LayoutDirection = LayoutDirection.LTR,
        shift: ShiftState = ShiftState.UNSHIFTED,
        variation: String = "default",
    ): List<List<KeyData>> {
        val rows = JSONArray(json)
        val out = ArrayList<List<KeyData>>(rows.length())
        for (r in 0 until rows.length()) {
            val row = rows.getJSONArray(r)
            val keys = ArrayList<KeyData>(row.length())
            for (k in 0 until row.length()) {
                val obj = row.getJSONObject(k)
                parseKey(obj, direction, shift, variation)?.let { keys.add(it) }
            }
            out.add(keys)
        }
        return out
    }

    private fun parseKey(
        obj: JSONObject,
        direction: LayoutDirection,
        shift: ShiftState,
        variation: String,
    ): KeyData? {
        val selector = obj.optString("\$", "")
        if (selector.isNotEmpty()) {
            return when (selector) {
                "auto_text_key", "text_key" -> parseTextKey(obj, shift, autoCase = selector == "auto_text_key")
                "variation_selector" -> {
                    val branch = when (variation) {
                        "email" -> obj.optJSONObject("email") ?: obj.optJSONObject("default")
                        "uri" -> obj.optJSONObject("uri") ?: obj.optJSONObject("default")
                        "normal" -> obj.optJSONObject("normal") ?: obj.optJSONObject("default")
                        "password" -> obj.optJSONObject("password") ?: obj.optJSONObject("default")
                        else -> obj.optJSONObject("default")
                    }
                    branch?.let { parseKey(it, direction, shift, variation) }
                }
                "layout_direction_selector" -> {
                    val branch = if (direction == LayoutDirection.RTL) obj.optJSONObject("rtl") else obj.optJSONObject("ltr")
                    branch?.let { parseKey(it, direction, shift, variation) }
                }
                "case_selector" -> {
                    val branch = if (shift == ShiftState.SHIFTED) obj.optJSONObject("upper") else obj.optJSONObject("lower")
                    branch?.let { parseKey(it, direction, shift, variation) }
                }
                "shift_state_selector" -> {
                    val branch = if (shift == ShiftState.SHIFTED) {
                        obj.optJSONObject("shifted") ?: obj.optJSONObject("default")
                    } else {
                        obj.optJSONObject("unshifted") ?: obj.optJSONObject("default")
                    }
                    branch?.let { parseKey(it, direction, shift, variation) }
                }
                "multi_text_key" -> {
                    val label = obj.optString("label", "")
                    KeyData(type = KeyType.fromJson(obj.optString("type", null)), code = KeyCode.MULTIPLE_CODE_POINTS, label = label)
                }
                else -> null
            }
        }
        return parseTextKey(obj, shift, autoCase = false)
    }

    private fun parseTextKey(obj: JSONObject, shift: ShiftState, autoCase: Boolean): KeyData {
        val type = KeyType.fromJson(if (obj.has("type")) obj.optString("type") else null)
        var code = if (obj.has("code")) obj.optInt("code", 0) else 0
        var label = obj.optString("label", "")
        val groupId = obj.optInt("groupId", 0)
        if (autoCase && shift == ShiftState.SHIFTED) {
            label = label.uppercase(Locale.ROOT)
            if (code in 97..122) code -= 32 // a..z → A..Z
        }
        return KeyData(type = type, code = code, label = label, groupId = groupId)
    }
}
