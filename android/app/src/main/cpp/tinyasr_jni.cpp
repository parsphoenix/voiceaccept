// JNI bridge to the native TinyASR Rust library (dkaraush/tinyasr, C API
// include/tinyasr.h) for VoiceAccept.
//
// Exposes:
//   nativeInit(asrPath, vadPath, threads)  -> handle (0 on failure; see nativeLastError)
//   nativeFree(handle)
//   nativeLanguages(handle)                -> JSON array string, e.g. ["en","fa"]
//   nativeVersion()                        -> library API/model version (10)
//   nativeLastError()                      -> last load/transcribe error text
//   nativeTranscribeJson(handle, samples, language, beams)
//        -> JSON {"language":"fa","error":"","pieces":["<JSONArray>", ...]}
//           Each piece is the raw JSON array tinyasr_file_next() returns:
//           [{"text":"…","start":0.52,"end":0.9}, ...] (times in seconds).
//           Kotlin merges the pieces into one text + segment list.
#include <jni.h>
#include <android/log.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "jni_util.h"
#include "tinyasr.h"
#include "tinylid.h"

#define TAG "VoiceAcceptTinyAsr"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

using va_jni::jstringToUtf8;
using va_jni::jsonEscape;
using va_jni::utf8ToJstring;

namespace {
std::string g_last_error;

std::vector<uint8_t> readFileBytes(const std::string &path) {
    std::vector<uint8_t> data;
    if (path.empty()) return data;
    FILE *f = std::fopen(path.c_str(), "rb");
    if (f == nullptr) return data;
    std::fseek(f, 0, SEEK_END);
    long len = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (len > 0) {
        data.resize(static_cast<size_t>(len));
        size_t got = std::fread(data.data(), 1, data.size(), f);
        data.resize(got);
    }
    std::fclose(f);
    return data;
}

std::string jsonArrayOfStrings(const std::vector<std::string> &items) {
    std::string out = "[";
    for (size_t i = 0; i < items.size(); ++i) {
        if (i) out += ",";
        out += "\"";
        out += jsonEscape(items[i]);
        out += "\"";
    }
    out += "]";
    return out;
}

std::string emptyResultJson(const std::string &lang, const std::string &error) {
    return "{\"language\":\"" + jsonEscape(lang) + "\",\"error\":\"" + jsonEscape(error) +
           "\",\"pieces\":[]}";
}

// ---- Minimal event parser for tinyasr_session_push/finish -------------------
struct LiveWord {
    std::string textJson;  // raw JSON string token, including quotes
    double start = 0.0;
    double end = 0.0;
};

size_t jsonStringEnd(const std::string &s, size_t quotePos) {
    if (quotePos >= s.size() || s[quotePos] != '"') return std::string::npos;
    for (size_t i = quotePos + 1; i < s.size(); ++i) {
        if (s[i] == '\\') {
            ++i;
            continue;
        }
        if (s[i] == '"') return i;
    }
    return std::string::npos;
}

size_t matchingBracket(const std::string &s, size_t openPos, char openCh, char closeCh) {
    if (openPos >= s.size() || s[openPos] != openCh) return std::string::npos;
    int depth = 0;
    for (size_t i = openPos; i < s.size(); ++i) {
        if (s[i] == '"') {
            size_t e = jsonStringEnd(s, i);
            if (e == std::string::npos) return std::string::npos;
            i = e;
            continue;
        }
        if (s[i] == openCh) depth++;
        else if (s[i] == closeCh) {
            depth--;
            if (depth == 0) return i;
        }
    }
    return std::string::npos;
}

std::string fieldString(const std::string &obj, const char *key) {
    const std::string pat = std::string("\"") + key + "\"";
    size_t k = obj.find(pat);
    if (k == std::string::npos) return "";
    size_t colon = obj.find(':', k + pat.size());
    if (colon == std::string::npos) return "";
    size_t q = obj.find('"', colon + 1);
    if (q == std::string::npos) return "";
    size_t e = jsonStringEnd(obj, q);
    if (e == std::string::npos) return "";
    return obj.substr(q + 1, e - q - 1);
}

double fieldNumber(const std::string &obj, const char *key) {
    const std::string pat = std::string("\"") + key + "\"";
    size_t k = obj.find(pat);
    if (k == std::string::npos) return 0.0;
    size_t colon = obj.find(':', k + pat.size());
    if (colon == std::string::npos) return 0.0;
    return std::strtod(obj.c_str() + colon + 1, nullptr);
}

void parseWordsArray(const std::string &segment, std::vector<LiveWord> &out) {
    size_t pos = 0;
    while (true) {
        size_t lb = segment.find('{', pos);
        if (lb == std::string::npos) break;
        size_t rb = matchingBracket(segment, lb, '{', '}');
        if (rb == std::string::npos) break;
        const std::string obj = segment.substr(lb, rb - lb + 1);
        size_t tk = obj.find("\"text\"");
        if (tk != std::string::npos) {
            size_t colon = obj.find(':', tk + 6);
            if (colon != std::string::npos) {
                size_t q = obj.find('"', colon + 1);
                if (q != std::string::npos) {
                    size_t qe = jsonStringEnd(obj, q);
                    if (qe != std::string::npos) {
                        LiveWord w;
                        w.textJson = obj.substr(q, qe - q + 1);
                        w.start = fieldNumber(obj, "start");
                        w.end = fieldNumber(obj, "end");
                        out.push_back(w);
                    }
                }
            }
        }
        pos = rb + 1;
    }
}

void parseArrayField(const std::string &obj, const char *key, std::vector<LiveWord> &out) {
    const std::string pat = std::string("\"") + key + "\"";
    size_t k = obj.find(pat);
    if (k == std::string::npos) return;
    size_t lb = obj.find('[', k + pat.size());
    if (lb == std::string::npos) return;
    size_t rb = matchingBracket(obj, lb, '[', ']');
    if (rb == std::string::npos) return;
    parseWordsArray(obj.substr(lb, rb - lb + 1), out);
}

void collectLiveEvents(const std::string &events, std::vector<LiveWord> &commits, std::vector<LiveWord> &partial) {
    if (events.empty()) return;
    size_t pos = 0;
    while (true) {
        size_t tk = events.find("\"type\"", pos);
        if (tk == std::string::npos) break;
        const std::string type = fieldString(events.substr(tk, 64), "type");
        // Find the end of this event object (balanced braces from the nearest '{').
        size_t lb = events.rfind('{', tk);
        if (lb == std::string::npos) break;
        size_t rb = matchingBracket(events, lb, '{', '}');
        if (rb == std::string::npos) break;
        const std::string obj = events.substr(lb, rb - lb + 1);
        if (type == "commit") {
            parseArrayField(obj, "words", commits);
        } else if (type == "partial") {
            std::vector<LiveWord> temp;
            parseArrayField(obj, "open", temp);
            parseArrayField(obj, "tail", temp);
            partial = temp;
        }
        pos = rb + 1;
    }
}
}  // namespace

extern "C" {

JNIEXPORT jint JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeVersion(JNIEnv * /*env*/, jclass /*clazz*/) {
    return static_cast<jint>(tinyasr_version());
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLastError(JNIEnv *env, jclass /*clazz*/) {
    return utf8ToJstring(env, g_last_error);
}

JNIEXPORT jlong JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeInit(
        JNIEnv *env, jclass /*clazz*/, jstring asr_path, jstring vad_path, jint threads) {
    g_last_error.clear();
    const std::string asr = jstringToUtf8(env, asr_path);
    const std::string vad = jstringToUtf8(env, vad_path);
    if (asr.empty()) {
        g_last_error = "مسیر فایل مدل خالی است";
        return 0;
    }
    if (vad.empty()) {
        g_last_error = "فایل silero_vad.onnx پیدا نشد";
        return 0;
    }
    char err[512];
    err[0] = '\0';
    tinyasr_models *m = tinyasr_load_file(asr.c_str(), vad.c_str(), err, sizeof err);
    if (m == nullptr) {
        g_last_error = err[0] != '\0' ? std::string(err)
                                      : std::string("فایل مدل TinyASR قابل بارگذاری نیست");
        LOGE("tinyasr_load_file failed: %s", g_last_error.c_str());
        return 0;
    }
    tinyasr_set_threads(m, static_cast<uint32_t>(threads > 0 ? threads : 1));
    LOGI("tinyasr loaded (%s), version=%u, languages=%u", asr.c_str(), tinyasr_version(),
         tinyasr_lang_count(m));
    return static_cast<jlong>(reinterpret_cast<intptr_t>(m));
}

JNIEXPORT void JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeFree(JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return;
    auto *m = reinterpret_cast<tinyasr_models *>(static_cast<intptr_t>(handle));
    tinyasr_free(m);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLanguages(JNIEnv *env, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return utf8ToJstring(env, "[]");
    auto *m = reinterpret_cast<const tinyasr_models *>(static_cast<intptr_t>(handle));
    const uint32_t n = tinyasr_lang_count(m);
    std::vector<std::string> langs;
    langs.reserve(n);
    for (uint32_t i = 0; i < n; ++i) {
        const char *code = tinyasr_lang(m, i);
        if (code != nullptr && code[0] != '\0') langs.emplace_back(code);
    }
    return utf8ToJstring(env, jsonArrayOfStrings(langs));
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeTranscribeJson(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array,
        jstring language, jint beams) {
    const std::string lang = jstringToUtf8(env, language);
    if (handle == 0) return utf8ToJstring(env, emptyResultJson(lang, "مدل TinyASR بارگذاری نشده است"));
    auto *m = reinterpret_cast<const tinyasr_models *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) return utf8ToJstring(env, emptyResultJson(lang, ""));

    char err[512];
    err[0] = '\0';
    const uint32_t beam = static_cast<uint32_t>(beams > 0 ? std::min<int>(beams, 16) : 4);  // 0/<=0: TinyASR DEFAULT_BEAM
    tinyasr_file *f = tinyasr_file_new(m, lang.c_str(), beam, err, sizeof err);
    if (f == nullptr) {
        const std::string msg = err[0] != '\0' ? std::string(err)
                                               : std::string("زبان برای این پک TinyASR معتبر نیست");
        return utf8ToJstring(env, emptyResultJson(lang, msg));
    }

    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        tinyasr_file_free(f);
        return utf8ToJstring(env, emptyResultJson(lang, "حافظهٔ صوتی در دسترس نیست"));
    }
    // Feed in 1-second chunks so internal buffers stay small.
    const jsize kChunk = 16000;
    for (jsize off = 0; off < n_samples; off += kChunk) {
        const jsize len = std::min(kChunk, n_samples - off);
        tinyasr_file_push(f, samples + off, static_cast<size_t>(len));
    }
    // v2.2.1: 0.4 s of trailing silence before finish, as Dictagram's accurate
    // pass does: the last word is never cut off.
    {
        static const std::vector<float> kTailSilence(6400, 0.0f);
        tinyasr_file_push(f, kTailSilence.data(), kTailSilence.size());
    }
    tinyasr_file_finish(f);
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);

    std::vector<std::string> pieces;
    while (true) {
        const char *piece = tinyasr_file_next(f);
        if (piece == nullptr) break;
        if (piece[0] == '\0') continue;
        pieces.emplace_back(piece);
    }
    const char *file_lang = tinyasr_file_lang(f);
    const std::string out_lang = (file_lang != nullptr && file_lang[0] != '\0') ? file_lang : lang;
    tinyasr_file_free(f);

    std::string json = "{\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"error\":\"\",\"pieces\":";
    json += jsonArrayOfStrings(pieces);
    json += "}";
    return utf8ToJstring(env, json);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeTranscribeJsonCtx(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array,
        jstring language, jint beams, jstring context_param, jfloat context_score) {
    const std::string lang = jstringToUtf8(env, language);
    if (handle == 0) return utf8ToJstring(env, emptyResultJson(lang, "مدل TinyASR بارگذاری نشده است"));
    auto *m = reinterpret_cast<const tinyasr_models *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) return utf8ToJstring(env, emptyResultJson(lang, ""));

    char err[512];
    err[0] = '\0';
    const uint32_t beam = static_cast<uint32_t>(beams > 0 ? std::min<int>(beams, 16) : 4);  // 0/<=0: TinyASR DEFAULT_BEAM
    tinyasr_file *f = tinyasr_file_new(m, lang.c_str(), beam, err, sizeof err);
    if (f == nullptr) {
        const std::string msg = err[0] != '\0' ? std::string(err)
                                               : std::string("زبان برای این پک TinyASR معتبر نیست");
        return utf8ToJstring(env, emptyResultJson(lang, msg));
    }

    const std::string ctx = jstringToUtf8(env, context_param);
    if (!ctx.empty() && context_score > 0.0f) {
        float score = context_score > 7.0f ? 7.0f : context_score;
        tinyasr_file_set_context(f, ctx.c_str(), nullptr, nullptr, score);
    }
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        tinyasr_file_free(f);
        return utf8ToJstring(env, emptyResultJson(lang, "حافظهٔ صوتی در دسترس نیست"));
    }
    // Feed in 1-second chunks so internal buffers stay small.
    const jsize kChunk = 16000;
    for (jsize off = 0; off < n_samples; off += kChunk) {
        const jsize len = std::min(kChunk, n_samples - off);
        tinyasr_file_push(f, samples + off, static_cast<size_t>(len));
    }
    // v2.2.1: 0.4 s of trailing silence before finish, as Dictagram's accurate
    // pass does: the last word is never cut off.
    {
        static const std::vector<float> kTailSilence(6400, 0.0f);
        tinyasr_file_push(f, kTailSilence.data(), kTailSilence.size());
    }
    tinyasr_file_finish(f);
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);

    std::vector<std::string> pieces;
    while (true) {
        const char *piece = tinyasr_file_next(f);
        if (piece == nullptr) break;
        if (piece[0] == '\0') continue;
        pieces.emplace_back(piece);
    }
    const char *file_lang = tinyasr_file_lang(f);
    const std::string out_lang = (file_lang != nullptr && file_lang[0] != '\0') ? file_lang : lang;
    tinyasr_file_free(f);

    std::string json = "{\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"error\":\"\",\"pieces\":";
    json += jsonArrayOfStrings(pieces);
    json += "}";
    return utf8ToJstring(env, json);
}


// Live/session decode: uses tinyasr_session_new + push/finish, collecting
// commit events and the final partial words. Exposed for v1.4.0 streaming.
JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeTranscribeLiveJson(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array,
        jstring language, jint beams) {
    const std::string lang = jstringToUtf8(env, language);
    if (handle == 0) return utf8ToJstring(env, emptyResultJson(lang, "مدل TinyASR بارگذاری نشده است"));
    auto *m = reinterpret_cast<const tinyasr_models *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) return utf8ToJstring(env, emptyResultJson(lang, ""));

    char err[512];
    err[0] = '\0';
    const uint32_t beam = static_cast<uint32_t>(beams > 0 ? std::min<int>(beams, 16) : 4);  // 0/<=0: TinyASR DEFAULT_BEAM
    tinyasr_session *s = tinyasr_session_new(m, lang.c_str(), nullptr, beam, 0, err, sizeof err);
    if (s == nullptr) {
        const std::string msg = err[0] != '\0' ? std::string(err)
                                               : std::string("زبان برای این پک TinyASR معتبر نیست");
        return utf8ToJstring(env, emptyResultJson(lang, msg));
    }
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        tinyasr_session_free(s);
        return utf8ToJstring(env, emptyResultJson(lang, "حافظهٔ صوتی در دسترس نیست"));
    }
    std::string events;
    const jsize kChunk = 16000;
    for (jsize off = 0; off < n_samples; off += kChunk) {
        const jsize len = std::min(kChunk, n_samples - off);
        const char *ev = tinyasr_session_push(s, samples + off, static_cast<size_t>(len));
        if (ev != nullptr) events += ev;
    }
    const char *fin = tinyasr_session_finish(s);
    if (fin != nullptr) events += fin;
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);

    const char *sess_lang = tinyasr_session_lang(s);
    const std::string out_lang = (sess_lang != nullptr && sess_lang[0] != '\0') ? sess_lang : lang;
    tinyasr_session_free(s);

    std::vector<LiveWord> commits;
    std::vector<LiveWord> partial;
    collectLiveEvents(events, commits, partial);
    std::string piece = "[";
    bool first = true;
    auto addWord = [&](const LiveWord &w) {
        if (!first) piece += ",";
        first = false;
        piece += "{\"text\":";
        piece += w.textJson.empty() ? "\"\"" : w.textJson;
        piece += ",\"start\":";
        piece += std::to_string(w.start);
        piece += ",\"end\":";
        piece += std::to_string(w.end);
        piece += "}";
    };
    for (const auto &w : commits) addWord(w);
    for (const auto &w : partial) addWord(w);
    piece += "]";

    std::vector<std::string> pieces;
    if (piece.size() > 2) pieces.push_back(piece);
    std::string json = "{\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"error\":\"\",\"pieces\":";
    json += jsonArrayOfStrings(pieces);
    json += "}";
    return utf8ToJstring(env, json);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeTranscribeLiveJsonCtx(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array,
        jstring language, jint beams, jstring context_param, jfloat context_score) {
    const std::string lang = jstringToUtf8(env, language);
    if (handle == 0) return utf8ToJstring(env, emptyResultJson(lang, "مدل TinyASR بارگذاری نشده است"));
    auto *m = reinterpret_cast<const tinyasr_models *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) return utf8ToJstring(env, emptyResultJson(lang, ""));

    char err[512];
    err[0] = '\0';
    const uint32_t beam = static_cast<uint32_t>(beams > 0 ? std::min<int>(beams, 16) : 4);  // 0/<=0: TinyASR DEFAULT_BEAM
    tinyasr_session *s = tinyasr_session_new(m, lang.c_str(), nullptr, beam, 0, err, sizeof err);
    if (s == nullptr) {
        const std::string msg = err[0] != '\0' ? std::string(err)
                                               : std::string("زبان برای این پک TinyASR معتبر نیست");
        return utf8ToJstring(env, emptyResultJson(lang, msg));
    }
    const std::string ctx = jstringToUtf8(env, context_param);
    if (!ctx.empty() && context_score > 0.0f) {
        float score = context_score > 7.0f ? 7.0f : context_score;
        tinyasr_session_set_context(s, ctx.c_str(), nullptr, nullptr, score);
    }
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        tinyasr_session_free(s);
        return utf8ToJstring(env, emptyResultJson(lang, "حافظهٔ صوتی در دسترس نیست"));
    }
    std::string events;
    const jsize kChunk = 16000;
    for (jsize off = 0; off < n_samples; off += kChunk) {
        const jsize len = std::min(kChunk, n_samples - off);
        const char *ev = tinyasr_session_push(s, samples + off, static_cast<size_t>(len));
        if (ev != nullptr) events += ev;
    }
    const char *fin = tinyasr_session_finish(s);
    if (fin != nullptr) events += fin;
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);

    const char *sess_lang = tinyasr_session_lang(s);
    const std::string out_lang = (sess_lang != nullptr && sess_lang[0] != '\0') ? sess_lang : lang;
    tinyasr_session_free(s);

    std::vector<LiveWord> commits;
    std::vector<LiveWord> partial;
    collectLiveEvents(events, commits, partial);
    std::string piece = "[";
    bool first = true;
    auto addWord = [&](const LiveWord &w) {
        if (!first) piece += ",";
        first = false;
        piece += "{\"text\":";
        piece += w.textJson.empty() ? "\"\"" : w.textJson;
        piece += ",\"start\":";
        piece += std::to_string(w.start);
        piece += ",\"end\":";
        piece += std::to_string(w.end);
        piece += "}";
    };
    for (const auto &w : commits) addWord(w);
    for (const auto &w : partial) addWord(w);
    piece += "]";

    std::vector<std::string> pieces;
    if (piece.size() > 2) pieces.push_back(piece);
    std::string json = "{\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"error\":\"\",\"pieces\":";
    json += jsonArrayOfStrings(pieces);
    json += "}";
    return utf8ToJstring(env, json);
}


// ---------------------------------------------------------------------------
// tinylid — spoken language identification (same libtinyasr.a, tinylid.h).
// One immutable TinylidModel is loaded from the bundled tinylid.bin asset bytes
// (and optionally gets Silero VAD for tinylid_speech). All calls run on the
// caller's thread.
// ---------------------------------------------------------------------------

JNIEXPORT jlong JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidInit(
        JNIEnv *env, jclass /*clazz*/, jbyteArray model_bytes, jstring vad_path) {
    g_last_error.clear();
    if (model_bytes == nullptr) {
        g_last_error = "tinylid model bytes missing";
        return 0;
    }
    const jsize len = env->GetArrayLength(model_bytes);
    if (len <= 0) {
        g_last_error = "tinylid model is empty";
        return 0;
    }
    jbyte *bytes = env->GetByteArrayElements(model_bytes, nullptr);
    if (bytes == nullptr) {
        g_last_error = "tinylid model bytes unavailable";
        return 0;
    }
    TinylidModel *m = tinylid_load(reinterpret_cast<const uint8_t *>(bytes), static_cast<size_t>(len));
    env->ReleaseByteArrayElements(model_bytes, bytes, JNI_ABORT);
    if (m == nullptr) {
        g_last_error = "tinylid_load failed (invalid model)";
        return 0;
    }
    const std::string vad = jstringToUtf8(env, vad_path);
    if (!vad.empty()) {
        const std::vector<uint8_t> vbytes = readFileBytes(vad);
        if (!vbytes.empty()) {
            if (tinylid_set_vad(m, vbytes.data(), vbytes.size()) != 0) {
                LOGI("tinylid_set_vad failed; continuing without Silero speech filter");
            }
        }
    }
    tinylid_set_threads(m, 1);
    LOGI("tinylid loaded: %u languages", tinylid_num_languages(m));
    return static_cast<jlong>(reinterpret_cast<intptr_t>(m));
}

JNIEXPORT void JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidFree(JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return;
    auto *m = reinterpret_cast<TinylidModel *>(static_cast<intptr_t>(handle));
    tinylid_free(m);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidLanguages(JNIEnv *env, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return utf8ToJstring(env, "[]");
    auto *m = reinterpret_cast<const TinylidModel *>(static_cast<intptr_t>(handle));
    const uint32_t n = tinylid_num_languages(m);
    std::vector<std::string> langs;
    langs.reserve(n);
    for (uint32_t i = 0; i < n; ++i) {
        const char *code = tinylid_language(m, i);
        if (code != nullptr && code[0] != '\0') langs.emplace_back(code);
    }
    return utf8ToJstring(env, jsonArrayOfStrings(langs));
}

// Returns JSON: {"error":"","probs":{"fa":0.02,"en":0.93,"other":0.01}}
// (restricted to the candidate list when given; raw model probabilities otherwise).
JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidPredictJson(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array, jint sample_rate,
        jboolean exact, jstring candidates, jboolean use_vad) {
    std::string out = "{\"error\":\"";
    if (handle == 0) {
        out += "tinylid not loaded\",\"probs\":{}}";
        return utf8ToJstring(env, out);
    }
    auto *m = reinterpret_cast<const TinylidModel *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) {
        out += "\",\"probs\":{}}";
        return utf8ToJstring(env, out);
    }
    const uint32_t rate = static_cast<uint32_t>(sample_rate > 0 ? sample_rate : 16000);
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        out += "audio unavailable\",\"probs\":{}}";
        return utf8ToJstring(env, out);
    }
    const float *audio = samples;
    size_t audio_len = static_cast<size_t>(n_samples);
    std::vector<float> speech;
    if (use_vad == JNI_TRUE) {
        speech.resize(audio_len);
        const int64_t k = tinylid_speech(m, samples, audio_len, speech.data());
        if (k > 0) {
            audio = speech.data();
            audio_len = static_cast<size_t>(k);
        }
    }
    const uint32_t num = tinylid_num_languages(m);
    std::vector<float> probs(num, 0.0f);
    const int32_t rc = tinylid_predict(m, audio, audio_len, rate, exact == JNI_TRUE ? 1 : 0, probs.data());
    if (rc != 0) {
        env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
        out += "tinylid_predict failed\",\"probs\":{}}";
        return utf8ToJstring(env, out);
    }
    std::vector<float> restricted(num, 0.0f);
    const std::string cand = jstringToUtf8(env, candidates);
    const float *use = probs.data();
    if (!cand.empty()) {
        if (tinylid_restrict(m, probs.data(), cand.c_str(), restricted.data()) == 0) {
            use = restricted.data();
        }
    }
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
    out += "\",\"probs\":{";
    bool first = true;
    for (uint32_t i = 0; i < num; ++i) {
        if (use[i] < 0.0005f) continue;
        const char *code = tinylid_language(m, i);
        if (code == nullptr || code[0] == '\0') continue;
        if (!first) out += ",";
        first = false;
        char buf[32];
        std::snprintf(buf, sizeof(buf), "%.6f", static_cast<double>(use[i]));
        out += "\"";
        out += jsonEscape(code);
        out += "\":";
        out += buf;
    }
    out += "}}";
    return utf8ToJstring(env, out);
}

// Selects one language for TinyASR with tinylid_detect: JSON
// {"found":1,"lang":"en","p":0.94,"error":""}.
JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidDetectJson(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array, jstring candidates,
        jboolean use_vad) {
    if (handle == 0) {
        return utf8ToJstring(env, "{\"found\":0,\"lang\":\"\",\"p\":0,\"error\":\"tinylid not loaded\"}");
    }
    auto *m = reinterpret_cast<const TinylidModel *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) {
        return utf8ToJstring(env, "{\"found\":0,\"lang\":\"\",\"p\":0,\"error\":\"\"}");
    }
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) {
        return utf8ToJstring(env, "{\"found\":0,\"lang\":\"\",\"p\":0,\"error\":\"audio unavailable\"}");
    }
    const float *audio = samples;
    size_t audio_len = static_cast<size_t>(n_samples);
    std::vector<float> speech;
    if (use_vad == JNI_TRUE) {
        speech.resize(audio_len);
        const int64_t k = tinylid_speech(m, samples, audio_len, speech.data());
        if (k > 0) {
            audio = speech.data();
            audio_len = static_cast<size_t>(k);
        }
    }
    const std::string cand = jstringToUtf8(env, candidates);
    char lang[40];
    lang[0] = '\0';
    float p = 0.0f;
    const int32_t rc = tinylid_detect(m, audio, audio_len, cand.empty() ? nullptr : cand.c_str(), lang,
                                     sizeof(lang), &p);
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
    char buf[64];
    std::snprintf(buf, sizeof(buf), "%.6f", static_cast<double>(p));
    std::string out = "{\"found\":";
    out += rc == 1 ? "1" : "0";
    out += ",\"lang\":\"";
    out += jsonEscape(lang);
    out += "\",\"p\":";
    out += buf;
    out += ",\"error\":\"\"}";
    return utf8ToJstring(env, out);
}

// v2.2.0: milliseconds of speech the bundled Silero VAD hears inside `samples`
// (tinylid_speech copies the kept stretches end to end; k / 16 = ms at 16 kHz).
JNIEXPORT jint JNICALL
Java_com_parsgrand_voiceaccept_TinyAsrNative_nativeLidSpeechMs(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array) {
    if (handle == 0 || samples_array == nullptr) return 0;
    auto *m = reinterpret_cast<const TinylidModel *>(static_cast<intptr_t>(handle));
    const jsize n_samples = env->GetArrayLength(samples_array);
    if (n_samples <= 0) return 0;
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) return 0;
    std::vector<float> speech(static_cast<size_t>(n_samples));
    const int64_t k = tinylid_speech(m, samples, static_cast<size_t>(n_samples), speech.data());
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
    if (k <= 0) return 0;
    return static_cast<jint>((k * 1000) / 16000);
}

}  // extern "C"
