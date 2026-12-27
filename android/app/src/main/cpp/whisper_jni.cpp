// JNI bridge to whisper.cpp for VoiceAccept (com.parsgrand.voiceaccept).
// Exposes: nativeInit(modelPath, threads), nativeFree(ctx), nativeTranscribe(...),
//          nativeTranscribeJson(...), nativeSystemInfo().
#include <jni.h>
#include <android/log.h>
#include <string>
#include <vector>
#include <cstdint>
#include <cstdio>
#include <algorithm>

#include "whisper.h"

#define TAG "VoiceAcceptWhisper"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

namespace {

std::string jstringToUtf8(JNIEnv *env, jstring s) {
    if (s == nullptr) return std::string();
    const jsize len = env->GetStringLength(s);
    const jchar *chars = env->GetStringChars(s, nullptr);
    if (chars == nullptr) return std::string();
    std::string out;
    out.reserve(static_cast<size_t>(len) * 2);
    for (jsize i = 0; i < len; ++i) {
        uint32_t cp = chars[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < len) {
            uint32_t low = chars[i + 1];
            if (low >= 0xDC00 && low <= 0xDFFF) {
                cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                ++i;
            }
        }
        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    env->ReleaseStringChars(s, chars);
    return out;
}

jstring utf8ToJstring(JNIEnv *env, const std::string &in) {
    std::vector<jchar> out;
    out.reserve(in.size());
    size_t i = 0;
    while (i < in.size()) {
        uint32_t cp = 0;
        unsigned char c = static_cast<unsigned char>(in[i]);
        if (c < 0x80) {
            cp = c; i += 1;
        } else if ((c >> 5) == 0x6 && i + 1 < in.size()) {
            cp = ((c & 0x1F) << 6) | (static_cast<unsigned char>(in[i + 1]) & 0x3F); i += 2;
        } else if ((c >> 4) == 0xE && i + 2 < in.size()) {
            cp = ((c & 0x0F) << 12) | ((static_cast<unsigned char>(in[i + 1]) & 0x3F) << 6) |
                 (static_cast<unsigned char>(in[i + 2]) & 0x3F); i += 3;
        } else if ((c >> 3) == 0x1E && i + 3 < in.size()) {
            cp = ((c & 0x07) << 18) | ((static_cast<unsigned char>(in[i + 1]) & 0x3F) << 12) |
                 ((static_cast<unsigned char>(in[i + 2]) & 0x3F) << 6) |
                 (static_cast<unsigned char>(in[i + 3]) & 0x3F); i += 4;
        } else {
            cp = 0xFFFD; i += 1;
        }
        if (cp <= 0xFFFF) {
            out.push_back(static_cast<jchar>(cp));
        } else {
            cp -= 0x10000;
            out.push_back(static_cast<jchar>(0xD800 + (cp >> 10)));
            out.push_back(static_cast<jchar>(0xDC00 + (cp & 0x3FF)));
        }
    }
    return env->NewString(out.data(), static_cast<jsize>(out.size()));
}

std::string jsonEscape(const std::string &s) {
    std::string out;
    out.reserve(s.size() + 16);
    for (unsigned char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
}

std::string trimText(const std::string &in) {
    size_t start = 0;
    while (start < in.size() && (in[start] == ' ' || in[start] == '\n' || in[start] == '\r')) ++start;
    size_t end = in.size();
    while (end > start && (in[end - 1] == ' ' || in[end - 1] == '\n' || in[end - 1] == '\r')) --end;
    return in.substr(start, end - start);
}

struct TranscribeOutput {
    std::string text;
    std::vector<std::string> segText;
    std::vector<int64_t> segT0;
    std::vector<int64_t> segT1;
    std::string language;
    bool ok = false;
};

TranscribeOutput runTranscribe(struct whisper_context *ctx, jfloat *samples, jsize n_samples,
                               const std::string &lang, const std::string &prompt,
                               jint threads, jint beamSize, jfloat temperature,
                               bool single_segment, bool no_context) {
    TranscribeOutput out;
    if (ctx == nullptr || n_samples <= 0) return out;

    whisper_full_params params = whisper_full_default_params(
        beamSize > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY);
    params.n_threads = threads > 0 ? threads : 4;
    params.translate = false;
    params.no_context = no_context;
    params.no_timestamps = false;
    // Live slices: force a single segment for speed and lower latency.
    params.single_segment = single_segment;
    params.print_special = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.suppress_blank = true;
    params.suppress_nst = true;
    params.temperature = temperature >= 0.0f ? temperature : 0.0f;
    params.temperature_inc = 0.0f;
    if (beamSize > 1) {
        params.beam_search.beam_size = beamSize;
    } else {
        params.greedy.best_of = 1;
    }

    if (lang.empty() || lang == "auto") {
        params.language = "auto";
        params.detect_language = true;
    } else {
        params.language = lang.c_str();
        params.detect_language = false;
    }
    params.initial_prompt = prompt.empty() ? nullptr : prompt.c_str();

    const int rc = whisper_full(ctx, params, samples, n_samples);
    if (rc != 0) {
        LOGE("whisper_full failed with code %d", rc);
        return out;
    }

    const int langId = whisper_full_lang_id(ctx);
    const char *langStr = whisper_lang_str(langId);
    out.language = langStr != nullptr ? langStr : "";

    std::string full;
    const int n_segments = whisper_full_n_segments(ctx);
    for (int i = 0; i < n_segments; ++i) {
        const char *text = whisper_full_get_segment_text(ctx, i);
        if (text == nullptr) continue;
        std::string seg = trimText(std::string(text));
        if (seg.empty()) continue;
        out.segText.push_back(seg);
        out.segT0.push_back(whisper_full_get_segment_t0(ctx, i) * 10);  // 10ms units -> ms
        out.segT1.push_back(whisper_full_get_segment_t1(ctx, i) * 10);
        if (!full.empty()) full += " ";
        full += seg;
    }
    out.text = trimText(full);
    out.ok = true;
    return out;
}

} // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_parsgrand_voiceaccept_WhisperNative_nativeInit(
        JNIEnv *env, jclass /*clazz*/, jstring model_path, jint threads) {
    std::string path = jstringToUtf8(env, model_path);
    if (path.empty()) return 0;
    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = false;
    // whisper.cpp 1.9.6 supports flash attention on the CPU backend (ggml_flash_attn_ext).
    cparams.flash_attn = true;
    (void) threads;
    struct whisper_context *ctx = whisper_init_from_file_with_params(path.c_str(), cparams);
    if (ctx == nullptr) {
        LOGE("whisper_init_from_file_with_params failed for %s", path.c_str());
        return 0;
    }
    return static_cast<jlong>(reinterpret_cast<intptr_t>(ctx));
}

JNIEXPORT void JNICALL
Java_com_parsgrand_voiceaccept_WhisperNative_nativeFree(
        JNIEnv *env, jclass /*clazz*/, jlong ctx_ptr) {
    (void) env;
    if (ctx_ptr == 0) return;
    auto *ctx = reinterpret_cast<struct whisper_context *>(static_cast<intptr_t>(ctx_ptr));
    whisper_free(ctx);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_WhisperNative_nativeTranscribe(
        JNIEnv *env, jclass /*clazz*/, jlong ctx_ptr, jfloatArray samples_array,
        jstring language, jstring prompt, jint threads, jint beamSize, jfloat temperature) {
    if (ctx_ptr == 0) return utf8ToJstring(env, "");
    auto *ctx = reinterpret_cast<struct whisper_context *>(static_cast<intptr_t>(ctx_ptr));
    const jsize n_samples = env->GetArrayLength(samples_array);
    if (n_samples <= 0) return utf8ToJstring(env, "");
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) return utf8ToJstring(env, "");
    std::string lang = jstringToUtf8(env, language);
    std::string prompt_str = jstringToUtf8(env, prompt);
    TranscribeOutput out = runTranscribe(ctx, samples, n_samples, lang, prompt_str, threads, beamSize, temperature, false, true);
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
    return utf8ToJstring(env, out.text);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_WhisperNative_nativeTranscribeJson(
        JNIEnv *env, jclass /*clazz*/, jlong ctx_ptr, jfloatArray samples_array,
        jstring language, jstring prompt, jint threads, jint beamSize, jfloat temperature,
        jboolean singleSegment, jboolean noContext) {
    if (ctx_ptr == 0) return utf8ToJstring(env, "{\"text\":\"\",\"segments\":[],\"language\":\"\"}");
    auto *ctx = reinterpret_cast<struct whisper_context *>(static_cast<intptr_t>(ctx_ptr));
    const jsize n_samples = env->GetArrayLength(samples_array);
    if (n_samples <= 0) return utf8ToJstring(env, "{\"text\":\"\",\"segments\":[],\"language\":\"\"}");
    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) return utf8ToJstring(env, "{\"text\":\"\",\"segments\":[],\"language\":\"\"}");
    std::string lang = jstringToUtf8(env, language);
    std::string prompt_str = jstringToUtf8(env, prompt);
    TranscribeOutput out = runTranscribe(ctx, samples, n_samples, lang, prompt_str, threads, beamSize, temperature,
                                         singleSegment == JNI_TRUE, noContext == JNI_TRUE);
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);

    std::string json = "{\"text\":\"";
    json += jsonEscape(out.text);
    json += "\",\"language\":\"";
    json += jsonEscape(out.language);
    json += "\",\"segments\":[";
    for (size_t i = 0; i < out.segText.size(); ++i) {
        if (i > 0) json += ",";
        char buf[96];
        snprintf(buf, sizeof(buf), "{\"t0\":%lld,\"t1\":%lld,\"text\":\"",
                 static_cast<long long>(out.segT0[i]), static_cast<long long>(out.segT1[i]));
        json += buf;
        json += jsonEscape(out.segText[i]);
        json += "\"}";
    }
    json += "]}";
    return utf8ToJstring(env, json);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_WhisperNative_nativeSystemInfo(
        JNIEnv *env, jclass /*clazz*/) {
    const char *info = whisper_print_system_info();
    return utf8ToJstring(env, info != nullptr ? info : "");
}

} // extern "C"
