/*
 * Layout builder adapted for VoiceAccept v1.8.0 from FlorisBoard's keyboard
 * layout model (https://github.com/florisboard/florisboard, Apache-2.0).
 * Pure Kotlin (no Android imports) so it can be unit-tested on the JVM.
 * See THIRD_PARTY_NOTICES.md.
 */

package com.parsgrand.voiceaccept.keyboard

import java.util.Locale

enum class KeyboardLanguage(val code: String, val label: String) {
    ENGLISH("en", "EN"),
    PERSIAN("fa", "فا");

    fun toggled(): KeyboardLanguage = if (this == ENGLISH) PERSIAN else ENGLISH

    val direction: LayoutDirection
        get() = if (this == PERSIAN) LayoutDirection.RTL else LayoutDirection.LTR
}

enum class KeyboardLayer { CHARACTERS, SYMBOLS }

/** Parsed FlorisBoard layout assets (rows of [KeyData]). */
class LayoutAssets(
    val qwertyRows: List<List<KeyData>>,
    val persianRows: List<List<KeyData>>,
    val modQwerty: List<List<KeyData>>,
    val modPersian: List<List<KeyData>>,
    val symbolsLtr: List<List<KeyData>>,
    val symbolsRtl: List<List<KeyData>>,
)

object FlorisKeyboardLayouts {

    /** Relative horizontal weight of a key inside its row. */
    fun weightOf(key: KeyData, language: KeyboardLanguage): Float = when {
        key.code == KeyCode.SPACE -> if (language == KeyboardLanguage.PERSIAN) 4.2f else 4.6f
        key.code == KeyCode.HALF_SPACE -> 1.6f
        key.type == KeyType.PLACEHOLDER -> 0.5f
        key.code == KeyCode.SHIFT -> 1.3f
        key.code == KeyCode.DELETE -> 1.4f
        key.code == KeyCode.VOICE_INPUT -> 1.25f
        key.code == KeyCode.ENTER -> 1.5f
        key.code == KeyCode.VIEW_SYMBOLS || key.code == KeyCode.VIEW_CHARACTERS -> 1.25f
        key.code == KeyCode.LANGUAGE_SWITCH -> 1.4f
        else -> 1f
    }

    private fun shiftRows(rows: List<List<KeyData>>): List<List<KeyData>> = rows.map { row ->
        row.map { k ->
            if (k.type == KeyType.CHARACTER && k.code in 97..122) {
                k.copy(code = k.code - 32, label = k.label.uppercase(Locale.ROOT))
            } else k
        }
    }

    /**
     * Builds the visible rows for the active language, layer and shift state.
     * English QWERTY gets Shift + Delete on its third letter row; Persian gets
     * Delete only. The bottom row comes from the matching FlorisBoard modifier
     * row (with the microphone key at VOICE_INPUT).
     */
    fun build(
        language: KeyboardLanguage,
        layer: KeyboardLayer = KeyboardLayer.CHARACTERS,
        shift: Boolean = false,
        assets: LayoutAssets,
    ): List<List<KeyData>> {
        val rows = ArrayList<List<KeyData>>()
        if (layer == KeyboardLayer.SYMBOLS) {
            val sym = if (language.direction == LayoutDirection.RTL) assets.symbolsRtl else assets.symbolsLtr
            rows.addAll(sym)
            rows.addAll(modRows(language, symbols = true, assets = assets))
            return rows
        }
        val parsed = when (language) {
            KeyboardLanguage.ENGLISH -> assets.qwertyRows
            KeyboardLanguage.PERSIAN -> assets.persianRows
        }
        val base = if (language == KeyboardLanguage.ENGLISH && shift) shiftRows(parsed) else parsed
        for ((i, r) in base.withIndex()) {
            if (i == base.lastIndex) {
                val last = ArrayList<KeyData>()
                if (language == KeyboardLanguage.ENGLISH) {
                    last.add(KeyData(type = KeyType.MODIFIER, code = KeyCode.SHIFT, label = "shift"))
                }
                last.addAll(r)
                last.add(KeyData(type = KeyType.ENTER_EDITING, code = KeyCode.DELETE, label = "delete"))
                rows.add(last)
            } else {
                rows.add(r)
            }
        }
        rows.addAll(modRows(language, symbols = false, assets = assets))
        return rows
    }

    private fun modRows(language: KeyboardLanguage, symbols: Boolean, assets: LayoutAssets): List<List<KeyData>> {
        val mod = if (language == KeyboardLanguage.ENGLISH) assets.modQwerty else assets.modPersian
        if (mod.isEmpty()) return emptyList()
        val outRows = ArrayList<List<KeyData>>(mod.size)
        for ((i, row) in mod.withIndex()) {
            if (i != mod.lastIndex) continue
            val out = ArrayList<KeyData>(row.size)
            for (k in row) {
                out.add(
                    if (symbols && k.code == KeyCode.VIEW_SYMBOLS) {
                        KeyData(type = KeyType.SYSTEM_GUI, code = KeyCode.VIEW_CHARACTERS, label = "view_characters")
                    } else k
                )
            }
            outRows.add(out)
        }
        return outRows
    }

    /** Finds the microphone key in the built rows (for tests / highlighting). */
    fun findMicKey(rows: List<List<KeyData>>): KeyData? =
        rows.flatten().firstOrNull { it.code == KeyCode.VOICE_INPUT }
}
