// Desktop C ABI wrapper around TinyASR (dkaraush/tinyasr, C API tinyasr.h)
// for VoiceAccept v2.0.0. Loaded by Dart FFI as libvoicetinyasr.so on Linux,
// voicetinyasr.dll on Windows or libvoicetinyasr.dylib on macOS.
//
// Mirrors the Android JNI wrapper (tinyasr_jni.cpp) without Android code.
// Returned JSON strings live in a thread-local buffer until the next call on
// the same thread.
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "tinyasr.h"
#include "tinylid.h"

#if defined(_WIN32)
#define VA_EXPORT __declspec(dllexport)
#else
#define VA_EXPORT __attribute__((visibility("default")))
#endif

namespace {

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
    return "{\"language\":\"" + jsonEscape(lang) + "\",\"error\":\"" + jsonEscape(error) +
           "\",\"pieces\":[]}";
}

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

}  // namespace

extern "C" {

VA_EXPORT int va_tinyasr_version(void) {
    return static_cast<int>(tinyasr_version());
}

VA_EXPORT const char *va_tinyasr_last_error(void) {
    return g_last_error.c_str();
}

VA_EXPORT void *va_tinyasr_init(const char *asr_path, const char *vad_path, int threads) {
    g_last_error.clear();
    const std::string asr = asr_path != nullptr ? std::string(asr_path) : std::string();
    const std::string vad = vad_path != nullptr ? std::string(vad_path) : std::string();
    if (asr.empty()) {
        g_last_error = "model path is empty";
        return nullptr;
    }
    if (vad.empty()) {
        g_last_error = "silero_vad.onnx path is empty";
        return nullptr;
    }
    char err[512];
    err[0] = '\0';
    tinyasr_models *models = tinyasr_load_file(asr.c_str(), vad.c_str(), err, sizeof err);
    if (models == nullptr) {
        g_last_error = err[0] != '\0' ? std::string(err) : std::string("tinyasr_load_file failed");
        return nullptr;
    }
    tinyasr_set_threads(models, static_cast<uint32_t>(threads > 0 ? threads : 1));
    return reinterpret_cast<void *>(models);
}

VA_EXPORT void va_tinyasr_free(void *handle) {
    if (handle == nullptr) return;
    tinyasr_free(reinterpret_cast<tinyasr_models *>(handle));
}

VA_EXPORT const char *va_tinyasr_languages_json(void *handle) {
    if (handle == nullptr) {
        g_last_json = "[]";
        return g_last_json.c_str();
    }
    auto *models = reinterpret_cast<const tinyasr_models *>(handle);
    const uint32_t count = tinyasr_lang_count(models);
    std::vector<std::string> langs;
    langs.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        const char *code = tinyasr_lang(models, i);
        if (code != nullptr && code[0] != '\0') langs.emplace_back(code);
    }
    g_last_json = jsonArrayOfStrings(langs);
    return g_last_json.c_str();
}

VA_EXPORT const char *va_tinyasr_transcribe_ctx_json(void *handle,
                                                       const float *samples,
                                                       int n_samples,
                                                       const char *language,
                                                       int beam_size,
                                                       const char *context,
                                                       float context_score) {
    const std::string lang = language != nullptr ? std::string(language) : std::string();
    if (handle == nullptr) {
        g_last_json = emptyResultJson(lang, "tinyasr model not loaded");
        return g_last_json.c_str();
    }
    auto *models = reinterpret_cast<const tinyasr_models *>(handle);
    if (samples == nullptr || n_samples <= 0) {
        g_last_json = emptyResultJson(lang, "");
        return g_last_json.c_str();
    }
    char err[512];
    err[0] = '\0';
    const int beam = beam_size > 0 ? (beam_size > 16 ? 16 : beam_size) : 4; // 0: TinyASR DEFAULT_BEAM
    tinyasr_file *file = tinyasr_file_new(models, lang.c_str(), static_cast<uint32_t>(beam), err, sizeof err);
    if (file == nullptr) {
        const std::string msg = err[0] != '\0' ? std::string(err) : std::string("invalid language for this pack");
        g_last_json = emptyResultJson(lang, msg);
        return g_last_json.c_str();
    }
    // v2.1.1: context biasing (hotword phrases) with a safe score ceiling.
    // tinyasr_file_set_context(f, title, description, caption, score) — the
    // phrase list is passed as `title`; score is clamped to <= 7.0f so the
    // model never starts repeating/hallucinating the biased phrases.
    if (context != nullptr && context[0] != '\0') {
        float score = context_score;
        if (score > 7.0f) score = 7.0f;
        if (score > 0.0f) {
            tinyasr_file_set_context(file, context, nullptr, nullptr, score);
        }
    }
    const int kChunk = 16000;
    for (int offset = 0; offset < n_samples; offset += kChunk) {
        const int len = (n_samples - offset) < kChunk ? (n_samples - offset) : kChunk;
        tinyasr_file_push(file, samples + offset, static_cast<size_t>(len));
    }
    // v2.2.1: 0.4 s of trailing silence before finish (Dictagram's accurate pass).
    {
        static const float kTailSilence[6400] = {0.0f};
        tinyasr_file_push(file, kTailSilence, 6400);
    }
    tinyasr_file_finish(file);

    std::vector<std::string> pieces;
    while (true) {
        const char *piece = tinyasr_file_next(file);
        if (piece == nullptr) break;
        if (piece[0] == '\0') continue;
        pieces.emplace_back(piece);
    }
    const char *file_lang = tinyasr_file_lang(file);
    const std::string out_lang = (file_lang != nullptr && file_lang[0] != '\0') ? std::string(file_lang) : lang;
    tinyasr_file_free(file);

    std::string json = "{\"language\":\"";
    json += jsonEscape(out_lang);
    json += "\",\"error\":\"\",\"pieces\":";
    json += jsonArrayOfStrings(pieces);
    json += "}";
    g_last_json = std::move(json);
    return g_last_json.c_str();
}

VA_EXPORT const char *va_tinyasr_transcribe_json(void *handle,
                                                 const float *samples,
                                                 int n_samples,
                                                 const char *language,
                                                 int beam_size) {
    return va_tinyasr_transcribe_ctx_json(handle, samples, n_samples, language, beam_size, nullptr, 0.0f);
}

// ---------------------------------------------------------------------------
// v2.2.1: tinylid (spoken language ID) for the desktop Smart Mixed pipeline —
// the same library's tinylid.h, used by the Android JNI wrapper since v1.5.0.
// ---------------------------------------------------------------------------

// Loads tinylid.bin (+ optional silero_vad.onnx for tinylid_speech). NULL on
// failure; see va_tinyasr_last_error.
VA_EXPORT void *va_tinylid_init(const char *lid_path, const char *vad_path) {
    g_last_error.clear();
    const std::string lid = lid_path != nullptr ? std::string(lid_path) : std::string();
    if (lid.empty()) {
        g_last_error = "tinylid path is empty";
        return nullptr;
    }
    std::vector<uint8_t> bytes = readFileBytes(lid);
    if (bytes.empty()) {
        g_last_error = "tinylid model cannot be read";
        return nullptr;
    }
    TinylidModel *m = tinylid_load(bytes.data(), bytes.size());
    if (m == nullptr) {
        g_last_error = "tinylid_load failed (invalid model)";
        return nullptr;
    }
    const std::string vad = vad_path != nullptr ? std::string(vad_path) : std::string();
    if (!vad.empty()) {
        const std::vector<uint8_t> v = readFileBytes(vad);
        if (!v.empty()) {
            tinylid_set_vad(m, v.data(), v.size());
        }
    }
    tinylid_set_threads(m, 1);
    return reinterpret_cast<void *>(m);
}

VA_EXPORT void va_tinylid_free(void *handle) {
    if (handle == nullptr) return;
    tinylid_free(reinterpret_cast<TinylidModel *>(handle));
}

// 1: found (lang_out NUL-terminated, p_out its probability among candidates);
// 0: no speech / no candidate this model knows; -1: invalid arguments.
VA_EXPORT int va_tinylid_detect(void *handle, const float *samples, int n_samples,
                                const char *candidates, char *lang_out, int lang_len, float *p_out) {
    if (handle == nullptr || samples == nullptr || n_samples <= 0 || lang_out == nullptr || lang_len <= 0) {
        return -1;
    }
    lang_out[0] = '\0';
    if (p_out != nullptr) *p_out = 0.0f;
    const TinylidModel *m = reinterpret_cast<const TinylidModel *>(handle);
    const int32_t rc = tinylid_detect(m, samples, static_cast<size_t>(n_samples), candidates,
                                      lang_out, static_cast<size_t>(lang_len), p_out);
    if (rc == 1) return 1;
    if (rc == 0) return 0;
    return -1;
}

// v2.2.1: milliseconds of Silero-VAD speech inside `samples` (tinylid_speech).
VA_EXPORT int va_tinylid_speech_ms(void *handle, const float *samples, int n_samples) {
    if (handle == nullptr || samples == nullptr || n_samples <= 0) return 0;
    const TinylidModel *m = reinterpret_cast<const TinylidModel *>(handle);
    std::vector<float> speech(static_cast<size_t>(n_samples));
    const int64_t k = tinylid_speech(m, samples, static_cast<size_t>(n_samples), speech.data());
    if (k <= 0) return 0;
    return static_cast<int>((k * 1000) / 16000);
}

}  // extern "C"
