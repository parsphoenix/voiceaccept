// JNI bridge to audio.cpp's C API (include/audiocpp.h) for the TinyASR GGUF
// family. libaudiocpp.so is built from 0xShug0/audio.cpp with
// -DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr (arm64-v8a +
// armeabi-v7a, 16 KB aligned ELF) and lives in jniLibs/<abi>/libaudiocpp.so.
//
// Exposes (class com.parsgrand.voiceaccept.AudioCppNative):
//   nativeInit(modelPath, threads) -> handle (0 on failure; see nativeLastError)
//   nativeFree(handle)
//   nativeLanguages(handle)        -> JSON array string, e.g. ["en","fa"]
//   nativeVersion()                -> audio.cpp build version string
//   nativeLastError()              -> last error text from audiocpp_last_error()
//   nativeTranscribeJson(handle, samples, language, beams)
//        -> JSON {"text":"…","language":"fa","segments":[{"t0":0,"t1":1200,"text":"…"}],"error":""}
#include <jni.h>
#include <android/log.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "audiocpp.h"
#include "jni_util.h"

#define TAG "VoiceAcceptAudioCpp"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

using va_jni::jstringToUtf8;
using va_jni::jsonEscape;
using va_jni::utf8ToJstring;

namespace {

struct AudioCppModel {
    audiocpp_registry *registry = nullptr;
    audiocpp_model *model = nullptr;
    audiocpp_session *session = nullptr;
    std::string family;
    std::string languages_json = "[]";
};

std::string g_last_error;

void log_cb(audiocpp_log_level level, const char *text, void * /*user_data*/) {
    if (text == nullptr) return;
    if (level == AUDIOCPP_LOG_LEVEL_ERROR) {
        LOGE("%s", text);
    } else if (level == AUDIOCPP_LOG_LEVEL_WARN) {
        __android_log_print(ANDROID_LOG_WARN, TAG, "%s", text);
    } else if (level == AUDIOCPP_LOG_LEVEL_INFO) {
        LOGI("%s", text);
    }
}

std::string status_error(audiocpp_status st) {
    const char *detail = audiocpp_last_error();
    std::string msg = audiocpp_status_string(st) != nullptr ? audiocpp_status_string(st) : "error";
    if (detail != nullptr && detail[0] != '\0') {
        msg += ": ";
        msg += detail;
    }
    return msg;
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
    return "{\"text\":\"\",\"language\":\"" + jsonEscape(lang) + "\",\"segments\":[],\"error\":\"" +
           jsonEscape(error) + "\"}";
}

AudioCppModel *loadModel(const std::string &path, int threads) {
    audiocpp_log_set(log_cb, nullptr);
    auto *h = new AudioCppModel();
    audiocpp_status st = audiocpp_registry_create(nullptr, &h->registry);
    if (st != AUDIOCPP_OK) {
        g_last_error = "ساخت رجیستری audio.cpp ناموفق بود — " + status_error(st);
        delete h;
        return nullptr;
    }
    // Let the registry identify the tinyasr family from the GGUF metadata; if it
    // cannot, retry with an explicit family hint (only tinyasr is compiled in).
    audiocpp_status mst = audiocpp_model_load(h->registry, path.c_str(), nullptr, nullptr, &h->model);
    if (mst != AUDIOCPP_OK) {
        audiocpp_model_config cfg{};
        cfg.family_hint = "tinyasr";
        mst = audiocpp_model_load(h->registry, path.c_str(), &cfg, nullptr, &h->model);
    }
    if (mst != AUDIOCPP_OK) {
        g_last_error = "بارگذاری GGUF با audio.cpp ناموفق بود — " + status_error(mst);
        audiocpp_registry_free(h->registry);
        delete h;
        return nullptr;
    }
    const char *fam = audiocpp_model_family(h->model);
    h->family = fam != nullptr ? fam : "tinyasr";
    const size_t n = audiocpp_model_language_count(h->model);
    std::vector<std::string> langs;
    for (size_t i = 0; i < n; ++i) {
        const char *code = nullptr;
        if (audiocpp_model_language(h->model, i, &code) == AUDIOCPP_OK && code != nullptr && code[0] != '\0') {
            langs.emplace_back(code);
        }
    }
    h->languages_json = jsonArrayOfStrings(langs);

    audiocpp_backend_config backend{};
    backend.backend = "cpu";
    backend.device = 0;
    backend.threads = threads > 0 ? threads : 4;
    audiocpp_options *sess_opts = audiocpp_options_create();
    st = audiocpp_session_create(h->model, "asr", "offline", &backend, sess_opts, &h->session);
    audiocpp_options_free(sess_opts);
    if (st != AUDIOCPP_OK) {
        g_last_error = "ساخت نشست ASR در audio.cpp ناموفق بود — " + status_error(st);
        audiocpp_model_free(h->model);
        audiocpp_registry_free(h->registry);
        delete h;
        return nullptr;
    }
    LOGI("audio.cpp tinyasr loaded: family=%s languages=%zu", h->family.c_str(), langs.size());
    return h;
}

}  // namespace

extern "C" {

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeVersion(JNIEnv *env, jclass /*clazz*/) {
    const char *v = audiocpp_build_version();
    return utf8ToJstring(env, v != nullptr ? v : "");
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeLastError(JNIEnv *env, jclass /*clazz*/) {
    return utf8ToJstring(env, g_last_error);
}

JNIEXPORT jlong JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeInit(
        JNIEnv *env, jclass /*clazz*/, jstring model_path, jint threads) {
    g_last_error.clear();
    const std::string path = jstringToUtf8(env, model_path);
    if (path.empty()) {
        g_last_error = "مسیر فایل مدل خالی است";
        return 0;
    }
    AudioCppModel *h = loadModel(path, threads);
    if (h == nullptr) {
        LOGE("audio.cpp load failed: %s", g_last_error.c_str());
        return 0;
    }
    return static_cast<jlong>(reinterpret_cast<intptr_t>(h));
}

JNIEXPORT void JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeFree(JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return;
    auto *h = reinterpret_cast<AudioCppModel *>(static_cast<intptr_t>(handle));
    if (h->session != nullptr) audiocpp_session_free(h->session);
    if (h->model != nullptr) audiocpp_model_free(h->model);
    if (h->registry != nullptr) audiocpp_registry_free(h->registry);
    delete h;
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeLanguages(JNIEnv *env, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return utf8ToJstring(env, "[]");
    auto *h = reinterpret_cast<AudioCppModel *>(static_cast<intptr_t>(handle));
    return utf8ToJstring(env, h->languages_json);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeFamily(JNIEnv *env, jclass /*clazz*/, jlong handle) {
    if (handle == 0) return utf8ToJstring(env, "");
    auto *h = reinterpret_cast<AudioCppModel *>(static_cast<intptr_t>(handle));
    return utf8ToJstring(env, h->family);
}

JNIEXPORT jstring JNICALL
Java_com_parsgrand_voiceaccept_AudioCppNative_nativeTranscribeJson(
        JNIEnv *env, jclass /*clazz*/, jlong handle, jfloatArray samples_array,
        jstring language, jint beams) {
    const std::string lang = jstringToUtf8(env, language);
    if (handle == 0) return utf8ToJstring(env, emptyResultJson(lang, "مدل audio.cpp بارگذاری نشده است"));
    auto *h = reinterpret_cast<AudioCppModel *>(static_cast<intptr_t>(handle));
    const jsize n_samples = samples_array != nullptr ? env->GetArrayLength(samples_array) : 0;
    if (n_samples <= 0) return utf8ToJstring(env, emptyResultJson(lang, ""));

    jfloat *samples = env->GetFloatArrayElements(samples_array, nullptr);
    if (samples == nullptr) return utf8ToJstring(env, emptyResultJson(lang, "حافظهٔ صوتی در دسترس نیست"));

    audiocpp_request *req = audiocpp_request_create();
    audiocpp_result *result = nullptr;
    std::string error;
    std::string text;
    std::string out_lang = lang;
    std::string segments_json = "[";
    bool first_seg = true;

    if (req == nullptr) {
        error = "ساخت درخواست audio.cpp ناموفق بود";
    } else {
        audiocpp_status st = audiocpp_request_set_option(req, "language", lang.c_str());
        if (st != AUDIOCPP_OK) {
            error = status_error(st);
        }
        if (error.empty()) {
            st = audiocpp_request_set_audio(req, samples, static_cast<size_t>(n_samples), 16000, 1);
            if (st != AUDIOCPP_OK) error = status_error(st);
        }
        if (error.empty()) {
            const int beam = beams > 0 ? std::min<int>(beams, 16) : 1;
            audiocpp_request_set_option(req, "num_beams", std::to_string(beam).c_str());
            audiocpp_request_set_option(req, "return_timestamps", "true");
            st = audiocpp_session_run(h->session, req, &result);
            if (st == AUDIOCPP_OK && result != nullptr) {
                const char *rtext = nullptr;
                const char *rlang = nullptr;
                if (audiocpp_result_text(result, &rtext, &rlang) == AUDIOCPP_OK) {
                    if (rtext != nullptr) text = rtext;
                    if (rlang != nullptr && rlang[0] != '\0') out_lang = rlang;
                }
                const size_t seg_n = audiocpp_result_segment_count(result);
                for (size_t i = 0; i < seg_n; ++i) {
                    int64_t s0 = 0, s1 = 0;
                    float conf = 0.0f;
                    const char *seg_text = nullptr;
                    if (audiocpp_result_segment(result, i, &s0, &s1, &conf, &seg_text) != AUDIOCPP_OK) {
                        continue;
                    }
                    if (seg_text == nullptr || seg_text[0] == '\0') continue;
                    int64_t t0ms = s0 * 1000 / 16000;
                    int64_t t1ms = s1 * 1000 / 16000;
                    if (t0ms < 0) t0ms = 0;
                    if (t1ms < t0ms) t1ms = t0ms;
                    if (!first_seg) segments_json += ",";
                    first_seg = false;
                    char buf[128];
                    snprintf(buf, sizeof(buf), "{\"t0\":%lld,\"t1\":%lld,\"text\":\"",
                             static_cast<long long>(t0ms), static_cast<long long>(t1ms));
                    segments_json += buf;
                    segments_json += jsonEscape(seg_text);
                    segments_json += "\"}";
                }
            } else {
                error = status_error(st);
            }
        }
    }
    env->ReleaseFloatArrayElements(samples_array, samples, JNI_ABORT);
    if (result != nullptr) audiocpp_result_free(result);
    if (req != nullptr) audiocpp_request_free(req);
    segments_json += "]";

    if (!error.empty()) {
        g_last_error = error;
        return utf8ToJstring(env, emptyResultJson(lang, error));
    }
    std::string json = "{\"text\":\"";
    json += jsonEscape(text);
    json += "\",\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"segments\":";
    json += segments_json;
    json += ",\"error\":\"\"}";
    return utf8ToJstring(env, json);
}

}  // extern "C"
