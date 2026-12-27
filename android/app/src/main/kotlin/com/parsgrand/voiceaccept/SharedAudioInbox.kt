package com.parsgrand.voiceaccept

/**
 * v1.6.0 «Share-to-VoiceAccept»: holds the audio file copied from a share
 * intent (Telegram, WhatsApp, file manager, …) until Flutter picks it up with
 * `getSharedAudio`. No special permission is needed — the URI comes from the
 * system share sheet and is copied to the app cache directory.
 */
object SharedAudioInbox {
    @Volatile var pendingPath: String? = null
    @Volatile var pendingName: String? = null
    @Volatile var pendingMime: String? = null

    @Synchronized
    fun put(path: String, name: String, mime: String) {
        pendingPath = path
        pendingName = name
        pendingMime = mime
    }

    @Synchronized
    fun consume(): Map<String, Any?>? {
        val path = pendingPath ?: return null
        val name = pendingName ?: "shared_audio"
        val mime = pendingMime ?: ""
        pendingPath = null
        pendingName = null
        pendingMime = null
        return mapOf("path" to path, "name" to name, "mime" to mime)
    }
}
