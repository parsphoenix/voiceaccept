package com.parsgrand.voiceaccept

import android.content.Context

/**
 * Shared configuration written by Flutter (`syncConfig` on the system channel)
 * and read by the IME, the floating bubble and the Quick Settings tile — they
 * all live in the same app process.
 */
object DictationConfig {
    private const val PREFS = "voiceaccept_cfg"

    @Volatile var modelPath: String = ""
    /** whisperCpp | tinyAsr | audioCpp (from the installed model record). */
    @Volatile var modelRuntime: String = ""
    @Volatile var modelFormat: String = ""
    @Volatile var language: String = "fa"
    @Volatile var prompt: String = ""
    @Volatile var threads: Int = 4
    @Volatile var beamSize: Int = 1
    @Volatile var temperature: Float = 0f
    @Volatile var zwnjFixer: Boolean = true
    @Volatile var voiceCommands: Boolean = true
    @Volatile var fillerRemoval: Boolean = true
    @Volatile var normalizeArabic: Boolean = true
    @Volatile var vadEnabled: Boolean = true
    @Volatile var vadThreshold: Float = 0.018f
    @Volatile var vadSilenceMs: Int = 700
    /** v1.5.0 legacy flag (kept for compatibility; v1.6.0 uses micSensitivity). */
    @Volatile var quietBoost: Boolean = false
    /** v1.6.0 microphone sensitivity slider: 0.2 … 2.0, default 1.0 = «استاندارد». */
    @Volatile var micSensitivity: Float = 1.0f
    /** Bubble visibility mode: only "always" (FloatingBubbleService overlay). v1.1.3 removed the accessibility-based "auto" mode; legacy saved "auto" falls back to "always". */
    @Volatile var bubbleMode: String = "always"
    /** Accessibility-service volume-button quick record (experimental). */
    @Volatile var volumeButtonToggle: Boolean = false
    /** v1.7.0 app theme mode synced from Flutter: system | dark | light.
     *  The floating bubble uses it to pick its Light or Dark frosted pill. */
    @Volatile var themeMode: String = "system"

    fun load(ctx: Context) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        modelPath = p.getString("modelPath", "") ?: ""
        modelRuntime = p.getString("modelRuntime", "") ?: ""
        modelFormat = p.getString("modelFormat", "") ?: ""
        language = p.getString("language", "fa") ?: "fa"
        prompt = p.getString("prompt", "") ?: ""
        threads = p.getInt("threads", 4)
        beamSize = p.getInt("beamSize", 1)
        temperature = p.getFloat("temperature", 0f)
        zwnjFixer = p.getBoolean("zwnjFixer", true)
        voiceCommands = p.getBoolean("voiceCommands", true)
        fillerRemoval = p.getBoolean("fillerRemoval", true)
        normalizeArabic = p.getBoolean("normalizeArabic", true)
        vadEnabled = p.getBoolean("vadEnabled", true)
        vadThreshold = p.getFloat("vadThreshold", 0.018f)
        vadSilenceMs = p.getInt("vadSilenceMs", 700)
        quietBoost = p.getBoolean("quietBoost", false)
        // v1.6.0: old installs had no micSensitivity (quietBoost was ON by
        // default and made the mic too sensitive) → migrate to «استاندارد».
        micSensitivity = if (p.contains("micSensitivity")) p.getFloat("micSensitivity", 1f).coerceIn(0.2f, 2f) else 1f
        bubbleMode = "always"
        volumeButtonToggle = p.getBoolean("volumeButtonToggle", false)
        themeMode = p.getString("themeMode", "system") ?: "system"
    }

    fun save(ctx: Context, values: Map<String, Any?>) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val e = p.edit()
        values["modelPath"]?.let { e.putString("modelPath", it.toString()) }
        values["modelRuntime"]?.let { e.putString("modelRuntime", it.toString()) }
        values["modelFormat"]?.let { e.putString("modelFormat", it.toString()) }
        values["language"]?.let { e.putString("language", it.toString()) }
        values["prompt"]?.let { e.putString("prompt", it.toString()) }
        (values["threads"] as? Number)?.let { e.putInt("threads", it.toInt()) }
        (values["beamSize"] as? Number)?.let { e.putInt("beamSize", it.toInt()) }
        (values["temperature"] as? Number)?.let { e.putFloat("temperature", it.toFloat()) }
        (values["zwnjFixer"] as? Boolean)?.let { e.putBoolean("zwnjFixer", it) }
        (values["voiceCommands"] as? Boolean)?.let { e.putBoolean("voiceCommands", it) }
        (values["fillerRemoval"] as? Boolean)?.let { e.putBoolean("fillerRemoval", it) }
        (values["vadEnabled"] as? Boolean)?.let { e.putBoolean("vadEnabled", it) }
        (values["vadThreshold"] as? Number)?.let { e.putFloat("vadThreshold", it.toFloat()) }
        (values["vadSilenceMs"] as? Number)?.let { e.putInt("vadSilenceMs", it.toInt()) }
        (values["quietBoost"] as? Boolean)?.let { e.putBoolean("quietBoost", it) }
        (values["micSensitivity"] as? Number)?.let { e.putFloat("micSensitivity", it.toFloat().coerceIn(0.2f, 2f)) }
        values["bubbleMode"]?.let { e.putString("bubbleMode", "always") }
        (values["volumeButtonToggle"] as? Boolean)?.let { e.putBoolean("volumeButtonToggle", it) }
        values["themeMode"]?.let {
            val m = it.toString()
            e.putString("themeMode", if (m == "dark" || m == "light") m else "system")
        }
        e.apply()
        load(ctx)
    }

    private val fillerRegex = Regex(
        "^(امم+|اِم+|اا+|آآ+|آ+|آه+|اِه+|اه+|um+|umm+|uh+|uhh+|hmm+|hm+|erm+|er+|ah+|eh+)$",
        RegexOption.IGNORE_CASE
    )

    private val miPrefix = Regex("(^|[^A-Za-z\\u0600-\\u06FF\\u200C])(ن?می)[ \\t]+(?=[\\u0621-\\u06CC])")
    private val pluralSuffix = Regex("([\\u0621-\\u06CC])[ \\t]+(ها(?:ی(?:مان|تان|شان|م|ت|ش)?|یی|مان|تان|شان)?)(?=\$|[^A-Za-z\\u0600-\\u06FF])")
    private val comparative = Regex("([\\u0621-\\u06CC])[ \\t]+(ترین|تر)(?=\$|[^A-Za-z\\u0600-\\u06FF])")
    private val faThenLatin = Regex("([\\u0600-\\u06FF\\u200C])([A-Za-z])")
    private val latinThenFa = Regex("([A-Za-z])([\\u0600-\\u06FF\\u200C])")
    private val multiSpace = Regex("[ \\t]{2,}")
    private val spaceBeforePunct = Regex("[ \\t]+([.,!?;:،؛؟»)\\]]+)")

    private val commands = listOf(
        "علامت سوال" to "؟",
        "علامت سؤال" to "؟",
        "علامت تعجب" to "!",
        "دو نقطه" to ":",
        "خط جدید" to "\n",
        "خط بعدی" to "\n",
        "پاراگراف" to "\n\n",
        "ویرگول" to "،",
        "نقطه" to ".",
        "new line" to "\n",
        "newline" to "\n",
        "question mark" to "?",
        "exclamation mark" to "!",
        "comma" to ",",
        "period" to ".",
    )

    /** Deterministic light normalization for the IME / overlay text path. */
    fun preprocess(raw: String): String {
        var t = raw.trim()
        if (t.isEmpty()) return t
        if (normalizeArabic) {
            t = t.replace('ي', 'ی').replace('ك', 'ک').replace('ة', 'ه').replace("\u0640", "")
        }
        if (fillerRemoval) {
            val kept = t.split(Regex("\\s+")).filter { tok ->
                val clean = tok.trim('.', ',', '!', '?', ';', ':', '،', '؛', '؟', '«', '»', '"')
                clean.isEmpty() || !fillerRegex.matches(clean)
            }
            t = kept.joinToString(" ")
        }
        if (zwnjFixer) {
            t = miPrefix.replace(t) { m -> m.groupValues[1] + m.groupValues[2] + "\u200C" }
            t = pluralSuffix.replace(t) { m -> m.groupValues[1] + "\u200C" + m.groupValues[2] }
            t = comparative.replace(t) { m -> m.groupValues[1] + "\u200C" + m.groupValues[2] }
        }
        if (voiceCommands) {
            for ((phrase, symbol) in commands) {
                val pattern = Regex(
                    "(?<![A-Za-z\\u0600-\\u06FF\\u200C])" + Regex.escape(phrase) + "(?![A-Za-z\\u0600-\\u06FF\\u200C])"
                )
                t = pattern.replace(t) { symbol }
            }
        }
        t = faThenLatin.replace(t) { m -> m.groupValues[1] + " " + m.groupValues[2] }
        t = latinThenFa.replace(t) { m -> m.groupValues[1] + " " + m.groupValues[2] }
        t = spaceBeforePunct.replace(t) { m -> m.groupValues[1] }
        t = multiSpace.replace(t, " ")
        return t.trim()
    }
}
