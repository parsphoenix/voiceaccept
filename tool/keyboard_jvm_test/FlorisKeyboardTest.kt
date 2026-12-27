import com.parsgrand.voiceaccept.WaveformMath
import com.parsgrand.voiceaccept.keyboard.*
import java.io.File
import kotlin.math.abs

private var failures = 0
private fun check(cond: Boolean, msg: String) {
    if (!cond) { failures++; println("FAIL: $msg") } else println("ok: $msg")
}

fun main() {
    val dir = (System.getenv("VOICEACCEPT_KB_DIR") ?: (System.getProperty("user.dir") + "/android/app/src/main/assets/floris/keyboard"))
    val assets = LayoutAssets(
        qwertyRows = FlorisLayoutParser.parseLayout(File("$dir/qwerty.json").readText()),
        persianRows = FlorisLayoutParser.parseLayout(File("$dir/persian.json").readText()),
        modQwerty = FlorisLayoutParser.parseLayout(File("$dir/mod_qwerty.json").readText()),
        modPersian = FlorisLayoutParser.parseLayout(File("$dir/mod_persian.json").readText()),
        symbolsLtr = FlorisLayoutParser.parseLayout(File("$dir/symbols_ltr.json").readText(), LayoutDirection.LTR),
        symbolsRtl = FlorisLayoutParser.parseLayout(File("$dir/symbols_rtl.json").readText(), LayoutDirection.RTL),
    )
    val en = FlorisKeyboardLayouts.build(KeyboardLanguage.ENGLISH, KeyboardLayer.CHARACTERS, false, assets)
    check(en.size == 4, "EN has 4 rows (got ${en.size})")
    check(en[0].size == 10 && en[1].size == 9, "EN rows 0/1 key counts")
    check(en[2].first().code == KeyCode.SHIFT && en[2].first().type == KeyType.MODIFIER, "EN row 2 starts with Shift")
    check(en[2].last().code == KeyCode.DELETE, "EN row 2 ends with Delete")
    check(en[0][0].textToCommit() == "q", "EN q lower")
    val enShift = FlorisKeyboardLayouts.build(KeyboardLanguage.ENGLISH, KeyboardLayer.CHARACTERS, true, assets)
    check(enShift[0][0].textToCommit() == "Q" && enShift[0][0].label == "Q", "EN shift → Q")
    check(FlorisKeyboardLayouts.findMicKey(en)?.code == KeyCode.VOICE_INPUT, "EN has mic key")
    check(en[3].any { it.code == KeyCode.SPACE } && en[3].any { it.code == KeyCode.ENTER }, "EN bottom row space+enter")
    check(en[3].any { it.code == KeyCode.LANGUAGE_SWITCH } && en[3].any { it.code == KeyCode.VIEW_SYMBOLS }, "EN bottom row lang+symbols")

    val fa = FlorisKeyboardLayouts.build(KeyboardLanguage.PERSIAN, KeyboardLayer.CHARACTERS, false, assets)
    check(fa.size == 4, "FA has 4 rows (got ${fa.size})")
    check(fa[0].size == 11 && fa[1].size == 11 && fa[2].size == 10, "FA rows 0/1/2 key counts (${fa[0].size}/${fa[1].size}/${fa[2].size})")
    check(fa[0][0].label == "ض", "FA row 0 starts with ض")
    check(fa[2].last().code == KeyCode.DELETE, "FA row 2 ends with Delete")
    check(fa[2].none { it.code == KeyCode.SHIFT }, "FA has no Shift key")
    check(fa[3].any { it.code == KeyCode.HALF_SPACE && it.textToCommit() == "\u200C" }, "FA half-space is ZWNJ")
    check(fa[3].any { it.code == KeyCode.VOICE_INPUT }, "FA has mic key")
    check(fa.flatten().any { it.textToCommit() == "ی" } && fa.flatten().any { it.textToCommit() == "پ" }, "FA letters ی/پ")
    check(fa.any { r -> r.any { it.label == "،" } }, "FA comma key from variation_selector default")

    val enSym = FlorisKeyboardLayouts.build(KeyboardLanguage.ENGLISH, KeyboardLayer.SYMBOLS, false, assets)
    check(enSym.size == 3, "EN symbols = 2 symbol rows + mod row (got ${enSym.size})")
    check(enSym.flatten().any { it.code == KeyCode.VIEW_CHARACTERS }, "symbols layer has back-to-letters key")
    check(enSym.last().any { it.code == KeyCode.VOICE_INPUT }, "symbols layer keeps mic key")
    val faSym = FlorisKeyboardLayouts.build(KeyboardLanguage.PERSIAN, KeyboardLayer.SYMBOLS, false, assets)
    check(faSym.size == 3, "FA symbols 3 rows")

    val space = en.flatten().first { it.code == KeyCode.SPACE }
    check(FlorisKeyboardLayouts.weightOf(space, KeyboardLanguage.ENGLISH) > 3f, "space weight is wide")
    check(FlorisKeyboardLayouts.weightOf(KeyData(KeyType.CHARACTER, 113, "q"), KeyboardLanguage.ENGLISH) == 1f, "letter weight 1")

    val emailRow = FlorisLayoutParser.parseLayout("[[{\"\$\":\"variation_selector\",\"default\":{\"code\":44,\"label\":\",\"},\"email\":{\"code\":64,\"label\":\"@\"}}]]", variation = "email")
    check(emailRow[0][0].code == 64 && emailRow[0][0].textToCommit() == "@", "variation email → @")
    val auto = FlorisLayoutParser.parseLayout("[[{\"\$\":\"auto_text_key\",\"code\":113,\"label\":\"q\"}]]", shift = ShiftState.SHIFTED)
    check(auto[0][0].code == 81 && auto[0][0].label == "Q", "auto_text_key shifted")

    // WaveformMath mirrors lib/audio/waveform_mapping.dart
    check(WaveformMath.levelFromRms(0f) == 0f && WaveformMath.levelFromRms(0.0005f) == 0f, "silence → 0")
    check(WaveformMath.levelFromRms(0.4f) == 1f && WaveformMath.levelFromRms(1f) == 1f, "loud clamps at 1 (no clipping)")
    check(WaveformMath.levelFromRms(0.25f) > 0.7f, "loud speech > 0.7")
    check(abs(WaveformMath.levelFromRms(0.01f) - 0.365f) < 0.01f, "0.01 rms ≈ 0.365 (dBFS mapping)")
    check(WaveformMath.levelFromRms(0.08f) > WaveformMath.levelFromRms(0.01f), "monotonic mapping")
    check(abs(WaveformMath.barHeightFraction(0f) - 0.06f) < 1e-6f && WaveformMath.barHeightFraction(1f) == 1f, "bar height fraction")
    check(WaveformMath.follow(0f, 1f) > 0.5f && 1f - WaveformMath.follow(1f, 0f) < 0.5f, "fast attack, slow release")

    println(if (failures == 0) "ALL KOTLIN KEYBOARD TESTS PASSED" else "$failures FAILURES")
    if (failures > 0) kotlin.system.exitProcess(1)
}
