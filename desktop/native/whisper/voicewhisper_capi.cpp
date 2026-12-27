// Desktop C ABI wrapper around whisper.cpp for VoiceAccept v2.0.0.
// Loaded by Dart FFI (`libvoicewhisper.so` / `voicewhisper.dll` /
// `libvoicewhisper.dylib`) through lib/inference/desktop_native_engines.dart.
//
// Mirrors the Android JNI wrapper (android/app/src/main/cpp/whisper_jni.cpp)
// without any Android dependency. JSON strings returned by
// va_whisper_transcribe_json() are owned by a thread-local buffer and stay
// valid until the next call on the same thread.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "whisper.h"

#if defined(_WIN32)
#define VA_EXPORT __declspec(dllexport)
#else
#define VA_EXPORT __attribute__((visibility("default")))
#endif

namespace {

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

std::string trimText(const std::string &in) {
    size_t start = 0;
    while (start < in.size() && (in[start] == ' ' || in[start] == '\n' || in[start] == '\r' || in[start] == '\t')) {
        ++start;
    }
    size_t end = in.size();
    while (end > start && (in[end - 1] == ' ' || in[end - 1] == '\n' || in[end - 1] == '\r' || in[end - 1] == '\t')) {
        --end;
    }
    return in.substr(start, end - start);
}

}  // namespace

extern "C" {

VA_EXPORT void *va_whisper_init(const char *model_path, int threads) {
    if (model_path == nullptr || model_path[0] == '\0') return nullptr;
    whisper_context_params params = whisper_context_default_params();
    params.use_gpu = false;
    // whisper.cpp 1.9.6 supports flash attention on the CPU backend.
    params.flash_attn = true;
    (void)threads;
    struct whisper_context *ctx = whisper_init_from_file_with_params(model_path, params);
    return reinterpret_cast<void *>(ctx);
}

VA_EXPORT void va_whisper_free(void *handle) {
    if (handle == nullptr) return;
    whisper_free(reinterpret_cast<struct whisper_context *>(handle));
}

VA_EXPORT const char *va_whisper_system_info(void) {
    const char *info = whisper_print_system_info();
    return info != nullptr ? info : "";
}

VA_EXPORT const char *va_whisper_transcribe_json(void *handle,
                                                 const float *samples,
                                                 int n_samples,
                                                 const char *language,
                                                 const char *prompt,
                                                 int threads,
                                                 int beam_size,
                                                 float temperature,
                                                 int single_segment,
                                                 int no_context) {
    auto *ctx = reinterpret_cast<struct whisper_context *>(handle);
    if (ctx == nullptr || samples == nullptr || n_samples <= 0) {
        g_last_json = "{\"text\":\"\",\"language\":\"\",\"segments\":[]}";
        return g_last_json.c_str();
    }
    whisper_full_params params = whisper_full_default_params(
        beam_size > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY);
    params.n_threads = threads > 0 ? threads : 4;
    params.translate = false;
    params.no_context = no_context != 0;
    params.no_timestamps = false;
    params.single_segment = single_segment != 0;
    params.print_special = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.suppress_blank = true;
    params.suppress_nst = true;
    params.temperature = temperature >= 0.0f ? temperature : 0.0f;
    params.temperature_inc = 0.0f;
    if (beam_size > 1) {
        params.beam_search.beam_size = beam_size > 8 ? 8 : beam_size;
    } else {
        params.greedy.best_of = 1;
    }
    const std::string lang = language != nullptr ? std::string(language) : std::string();
    if (lang.empty() || lang == "auto") {
        params.language = "auto";
        params.detect_language = true;
    } else {
        params.language = lang.c_str();
        params.detect_language = false;
    }
    const std::string prompt_str = prompt != nullptr ? std::string(prompt) : std::string();
    params.initial_prompt = prompt_str.empty() ? nullptr : prompt_str.c_str();

    const int rc = whisper_full(ctx, params, samples, n_samples);
    if (rc != 0) {
        g_last_json = "{\"text\":\"\",\"language\":\"\",\"segments\":[]}";
        return g_last_json.c_str();
    }

    const int lang_id = whisper_full_lang_id(ctx);
    const char *lang_str = whisper_lang_str(lang_id);
    std::string detected = lang_str != nullptr ? lang_str : "";

    std::string full;
    std::string segments;
    const int n_segments = whisper_full_n_segments(ctx);
    for (int i = 0; i < n_segments; ++i) {
        const char *text = whisper_full_get_segment_text(ctx, i);
        if (text == nullptr) continue;
        const std::string seg = trimText(std::string(text));
        if (seg.empty()) continue;
        const int64_t t0_ms = static_cast<int64_t>(whisper_full_get_segment_t0(ctx, i)) * 10;
        const int64_t t1_ms = static_cast<int64_t>(whisper_full_get_segment_t1(ctx, i)) * 10;
        if (!segments.empty()) segments += ",";
        char buf[128];
        std::snprintf(buf, sizeof(buf), "{\"t0\":%lld,\"t1\":%lld,\"text\":\"",
                      static_cast<long long>(t0_ms), static_cast<long long>(t1_ms));
        segments += buf;
        segments += jsonEscape(seg);
        segments += "\"}";
        if (!full.empty()) full += " ";
        full += seg;
    }

    std::string json = "{\"text\":\"";
    json += jsonEscape(trimText(full));
    json += "\",\"language\":\"";
    json += jsonEscape(detected);
    json += "\",\"segments\":[";
    json += segments;
    json += "]}";
    g_last_json = std::move(json);
    return g_last_json.c_str();
}

}  // extern "C"
