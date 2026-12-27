// Desktop C ABI wrapper around audio.cpp's C API (audiocpp.h) for the TinyASR
// GGUF family, used by VoiceAccept v2.0.0 Dart FFI
// (libvoiceaudiocpp.so / voiceaudiocpp.dll / libvoiceaudiocpp.dylib).
//
// Mirrors the Android JNI wrapper (audiocpp_jni.cpp) without Android code.
// Returned JSON strings live in a thread-local buffer until the next call on
// the same thread.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "audiocpp.h"

#if defined(_WIN32)
#define VA_EXPORT __declspec(dllexport)
#else
#define VA_EXPORT __attribute__((visibility("default")))
#endif

namespace {

struct AudioCppModel {
    audiocpp_registry *registry = nullptr;
    audiocpp_model *model = nullptr;
    audiocpp_session *session = nullptr;
    std::string family;
    std::string languages_json = "[]";
};

thread_local std::string g_last_error;
thread_local std::string g_last_json;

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
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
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

std::string status_error(audiocpp_status status) {
    const char *detail = audiocpp_last_error();
    std::string message = audiocpp_status_string(status) != nullptr ? audiocpp_status_string(status) : "error";
    if (detail != nullptr && detail[0] != '\0') {
        message += ": ";
        message += detail;
    }
    return message;
}

AudioCppModel *loadModel(const std::string &path, int threads) {
    auto *handle = new AudioCppModel();
    audiocpp_status st = audiocpp_registry_create(nullptr, &handle->registry);
    if (st != AUDIOCPP_OK) {
        g_last_error = "audiocpp_registry_create failed - " + status_error(st);
        delete handle;
        return nullptr;
    }
    audiocpp_status mst = audiocpp_model_load(handle->registry, path.c_str(), nullptr, nullptr, &handle->model);
    if (mst != AUDIOCPP_OK) {
        audiocpp_model_config cfg{};
        cfg.family_hint = "tinyasr";
        mst = audiocpp_model_load(handle->registry, path.c_str(), &cfg, nullptr, &handle->model);
    }
    if (mst != AUDIOCPP_OK) {
        g_last_error = "audiocpp_model_load failed - " + status_error(mst);
        audiocpp_registry_free(handle->registry);
        delete handle;
        return nullptr;
    }
    const char *family = audiocpp_model_family(handle->model);
    handle->family = family != nullptr ? family : "tinyasr";
    const size_t n_langs = audiocpp_model_language_count(handle->model);
    std::vector<std::string> langs;
    for (size_t i = 0; i < n_langs; ++i) {
        const char *code = nullptr;
        if (audiocpp_model_language(handle->model, i, &code) == AUDIOCPP_OK && code != nullptr && code[0] != '\0') {
            langs.emplace_back(code);
        }
    }
    handle->languages_json = jsonArrayOfStrings(langs);

    audiocpp_backend_config backend{};
    backend.backend = "cpu";
    backend.device = 0;
    backend.threads = threads > 0 ? threads : 4;
    audiocpp_options *session_options = audiocpp_options_create();
    st = audiocpp_session_create(handle->model, "asr", "offline", &backend, session_options, &handle->session);
    audiocpp_options_free(session_options);
    if (st != AUDIOCPP_OK) {
        g_last_error = "audiocpp_session_create failed - " + status_error(st);
        audiocpp_model_free(handle->model);
        audiocpp_registry_free(handle->registry);
        delete handle;
        return nullptr;
    }
    return handle;
}

}  // namespace

extern "C" {

VA_EXPORT const char *va_audiocpp_version(void) {
    const char *version = audiocpp_build_version();
    return version != nullptr ? version : "";
}

VA_EXPORT const char *va_audiocpp_last_error(void) {
    return g_last_error.c_str();
}

VA_EXPORT void *va_audiocpp_init(const char *model_path, int threads) {
    g_last_error.clear();
    const std::string path = model_path != nullptr ? std::string(model_path) : std::string();
    if (path.empty()) {
        g_last_error = "model path is empty";
        return nullptr;
    }
    return reinterpret_cast<void *>(loadModel(path, threads));
}

VA_EXPORT void va_audiocpp_free(void *handle) {
    if (handle == nullptr) return;
    auto *h = reinterpret_cast<AudioCppModel *>(handle);
    if (h->session != nullptr) audiocpp_session_free(h->session);
    if (h->model != nullptr) audiocpp_model_free(h->model);
    if (h->registry != nullptr) audiocpp_registry_free(h->registry);
    delete h;
}

VA_EXPORT const char *va_audiocpp_languages_json(void *handle) {
    if (handle == nullptr) {
        g_last_json = "[]";
        return g_last_json.c_str();
    }
    auto *h = reinterpret_cast<AudioCppModel *>(handle);
    g_last_json = h->languages_json;
    return g_last_json.c_str();
}

VA_EXPORT const char *va_audiocpp_transcribe_json(void *handle,
                                                  const float *samples,
                                                  int n_samples,
                                                  const char *language,
                                                  int beam_size) {
    const std::string lang = language != nullptr ? std::string(language) : std::string();
    if (handle == nullptr) {
        g_last_json = emptyResultJson(lang, "audiocpp model not loaded");
        return g_last_json.c_str();
    }
    auto *h = reinterpret_cast<AudioCppModel *>(handle);
    if (samples == nullptr || n_samples <= 0) {
        g_last_json = emptyResultJson(lang, "");
        return g_last_json.c_str();
    }

    audiocpp_request *request = audiocpp_request_create();
    audiocpp_result *result = nullptr;
    std::string error;
    std::string text;
    std::string out_lang = lang;
    std::string segments_json = "[";
    bool first_segment = true;

    if (request == nullptr) {
        error = "audiocpp_request_create failed";
    } else {
        audiocpp_status st = audiocpp_request_set_option(request, "language", lang.c_str());
        if (st != AUDIOCPP_OK) error = status_error(st);
        if (error.empty()) {
            st = audiocpp_request_set_audio(request, samples, static_cast<size_t>(n_samples), 16000, 1);
            if (st != AUDIOCPP_OK) error = status_error(st);
        }
        if (error.empty()) {
            const int beam = beam_size > 0 ? (beam_size > 16 ? 16 : beam_size) : 1;
            audiocpp_request_set_option(request, "num_beams", std::to_string(beam).c_str());
            audiocpp_request_set_option(request, "return_timestamps", "true");
            st = audiocpp_session_run(h->session, request, &result);
            if (st == AUDIOCPP_OK && result != nullptr) {
                const char *result_text = nullptr;
                const char *result_lang = nullptr;
                if (audiocpp_result_text(result, &result_text, &result_lang) == AUDIOCPP_OK) {
                    if (result_text != nullptr) text = result_text;
                    if (result_lang != nullptr && result_lang[0] != '\0') out_lang = result_lang;
                }
                const size_t segment_count = audiocpp_result_segment_count(result);
                for (size_t i = 0; i < segment_count; ++i) {
                    int64_t start_sample = 0;
                    int64_t end_sample = 0;
                    float confidence = 0.0f;
                    const char *segment_text = nullptr;
                    if (audiocpp_result_segment(result, i, &start_sample, &end_sample, &confidence, &segment_text) !=
                        AUDIOCPP_OK) {
                        continue;
                    }
                    if (segment_text == nullptr || segment_text[0] == '\0') continue;
                    int64_t t0_ms = start_sample * 1000 / 16000;
                    int64_t t1_ms = end_sample * 1000 / 16000;
                    if (t0_ms < 0) t0_ms = 0;
                    if (t1_ms < t0_ms) t1_ms = t0_ms;
                    if (!first_segment) segments_json += ",";
                    first_segment = false;
                    char buf[128];
                    std::snprintf(buf, sizeof(buf), "{\"t0\":%lld,\"t1\":%lld,\"text\":\"",
                                  static_cast<long long>(t0_ms), static_cast<long long>(t1_ms));
                    segments_json += buf;
                    segments_json += jsonEscape(segment_text);
                    segments_json += "\"}";
                }
            } else {
                error = status_error(st);
            }
        }
    }
    if (result != nullptr) audiocpp_result_free(result);
    if (request != nullptr) audiocpp_request_free(request);
    segments_json += "]";

    if (!error.empty()) {
        g_last_error = error;
        g_last_json = emptyResultJson(lang, error);
        return g_last_json.c_str();
    }
    std::string json = "{\"text\":\"";
    json += jsonEscape(text);
    json += "\",\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"segments\":";
    json += segments_json;
    json += ",\"error\":\"\"}";
    g_last_json = std::move(json);
    return g_last_json.c_str();
}

}  // extern "C"
