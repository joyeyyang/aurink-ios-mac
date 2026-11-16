// Aurink native inference bridge: one JNI shim over whisper.cpp (ASR) and
// llama.cpp (polish). The same file compiles for the desktop JVM (CMake,
// native/CMakeLists.txt) and for Android (Phase 3 NDK build); the Java/Kotlin
// side is identical on both.
//
// Deliberately thin: all policy (energy gating, prompt building, echo/repeat
// rejection, chunking, polish command parsing) lives in the portable Kotlin
// code. This shim only moves samples and strings across the native boundary.

#include <jni.h>

#include <cstring>
#include <string>
#include <vector>

#include "whisper.h"
#include "llama.h"

namespace {

std::string toStd(JNIEnv* env, jstring s) {
    if (s == nullptr) return std::string();
    const char* p = env->GetStringUTFChars(s, nullptr);
    std::string out(p == nullptr ? "" : p);
    if (p != nullptr) env->ReleaseStringUTFChars(s, p);
    return out;
}

}  // namespace

// ---------------------------------------------------------------------------
// whisper.cpp ASR. Kotlin: com.aurink.core.asr.WhisperBridge
// ---------------------------------------------------------------------------

extern "C" JNIEXPORT jlong JNICALL
Java_com_aurink_core_asr_WhisperBridge_nativeLoad(JNIEnv* env, jclass, jstring path) {
    const std::string p = toStd(env, path);
    whisper_context_params cparams = whisper_context_default_params();
    whisper_context* ctx = whisper_init_from_file_with_params(p.c_str(), cparams);
    return reinterpret_cast<jlong>(ctx);
}

extern "C" JNIEXPORT void JNICALL
Java_com_aurink_core_asr_WhisperBridge_nativeFree(JNIEnv*, jclass, jlong ptr) {
    whisper_free(reinterpret_cast<whisper_context*>(ptr));
}

// One full decode of 16 kHz mono float samples. Returns the joined segment
// text; Kotlin decides whether to keep it (echo/loop/punctuation gates).
extern "C" JNIEXPORT jstring JNICALL
Java_com_aurink_core_asr_WhisperBridge_nativeTranscribe(
    JNIEnv* env, jclass, jlong ptr, jfloatArray samples, jstring prompt, jstring language, jint nThreads) {
    whisper_context* ctx = reinterpret_cast<whisper_context*>(ptr);
    if (ctx == nullptr || samples == nullptr) return nullptr;

    const jsize n = env->GetArrayLength(samples);
    jfloat* pcm = env->GetFloatArrayElements(samples, nullptr);

    whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    const std::string pr = toStd(env, prompt);
    const std::string lang = toStd(env, language);
    wparams.initial_prompt = pr.empty() ? nullptr : pr.c_str();
    wparams.language = lang.empty() ? nullptr : lang.c_str();
    wparams.n_threads = nThreads > 0 ? nThreads : 4;
    wparams.print_progress = false;
    wparams.print_realtime = false;
    wparams.print_special = false;

    const int rc = whisper_full(ctx, wparams, pcm, n);
    env->ReleaseFloatArrayElements(samples, pcm, JNI_ABORT);
    if (rc != 0) return nullptr;

    std::string out;
    const int nSeg = whisper_full_n_segments(ctx);
    for (int i = 0; i < nSeg; ++i) {
        out += whisper_full_get_segment_text(ctx, i);
    }
    return env->NewStringUTF(out.c_str());
}

// ---------------------------------------------------------------------------
// llama.cpp polish. Kotlin: com.aurink.core.polish.LlamaBridge
// ---------------------------------------------------------------------------

namespace {

struct LlamaHolder {
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    llama_sampler* smpl = nullptr;
};

bool g_backendUp = false;

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_aurink_core_polish_LlamaBridge_nativeLoad(
    JNIEnv* env, jclass, jstring path, jint nCtx, jint nThreads, jint nGpuLayers, jfloat temperature) {
    const std::string p = toStd(env, path);
    if (!g_backendUp) {
        llama_backend_init();
        g_backendUp = true;
    }
    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = nGpuLayers;
    llama_model* model = llama_model_load_from_file(p.c_str(), mparams);
    if (model == nullptr) return 0;

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = nCtx > 0 ? static_cast<uint32_t>(nCtx) : 2048;
    cparams.n_threads = nThreads > 0 ? nThreads : 4;
    llama_context* ctx = llama_init_from_model(model, cparams);
    if (ctx == nullptr) {
        llama_model_free(model);
        return 0;
    }

    llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    llama_sampler* smpl = llama_sampler_chain_init(sparams);
    if (temperature <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
    }

    LlamaHolder* h = new LlamaHolder();
    h->model = model;
    h->ctx = ctx;
    h->smpl = smpl;
    return reinterpret_cast<jlong>(h);
}

extern "C" JNIEXPORT void JNICALL
Java_com_aurink_core_polish_LlamaBridge_nativeFree(JNIEnv*, jclass, jlong ptr) {
    LlamaHolder* h = reinterpret_cast<LlamaHolder*>(ptr);
    if (h == nullptr) return;
    if (h->smpl != nullptr) llama_sampler_free(h->smpl);
    if (h->ctx != nullptr) llama_free(h->ctx);
    if (h->model != nullptr) llama_model_free(h->model);
    delete h;
}

// One completion. The prompt is fully formatted by Kotlin (chat template,
// system + user); this only tokenizes, decodes and detokenizes.
extern "C" JNIEXPORT jstring JNICALL
Java_com_aurink_core_polish_LlamaBridge_nativeComplete(
    JNIEnv* env, jclass, jlong ptr, jstring prompt, jint maxTokens) {
    LlamaHolder* h = reinterpret_cast<LlamaHolder*>(ptr);
    if (h == nullptr) return nullptr;
    const std::string pr = toStd(env, prompt);

    const llama_vocab* vocab = llama_model_get_vocab(h->model);

    // parse_special = true: the ChatML control tokens in the prompt must map
    // to their special token ids, not to literal "<|im_start|>" text.
    std::vector<llama_token> tokens(pr.size() / 2 + 64);
    int n = llama_tokenize(vocab, pr.c_str(), pr.size(), tokens.data(), tokens.size(), true, true);
    if (n < 0) {
        tokens.resize(-n);
        n = llama_tokenize(vocab, pr.c_str(), pr.size(), tokens.data(), tokens.size(), true, true);
        if (n < 0) return nullptr;
    }
    tokens.resize(n);
    if (tokens.empty()) return env->NewStringUTF("");

    llama_memory_clear(llama_get_memory(h->ctx), true);
    llama_sampler_reset(h->smpl);

    llama_batch batch = llama_batch_get_one(tokens.data(), tokens.size());
    if (llama_decode(h->ctx, batch) != 0) return nullptr;

    std::string out;
    char buf[256];
    const int limit = maxTokens > 0 ? maxTokens : 512;
    for (int i = 0; i < limit; ++i) {
        const llama_token id = llama_sampler_sample(h->smpl, h->ctx, -1);
        if (llama_vocab_is_eog(vocab, id)) break;
        const int len = llama_token_to_piece(vocab, id, buf, sizeof(buf), 0, false);
        if (len > 0) {
            // Some GGUFs do not flag the chat terminator as EOG; never emit it.
            const std::string piece(buf, len);
            if (piece == "<|im_end|>" || piece == "<|endoftext|>") break;
            out.append(buf, len);
        }
        llama_batch next = llama_batch_get_one(const_cast<llama_token*>(&id), 1);
        if (llama_decode(h->ctx, next) != 0) return nullptr;
    }
    return env->NewStringUTF(out.c_str());
}
