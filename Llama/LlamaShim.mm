#include "LlamaShim.h"

#include "llama.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// Set AURINK_LLAMA_TRACE=1 to get one stderr line per call with the shape of the
// work (prompt tokens, generated tokens, prefill/decode time). Used to keep the
// per-dictation budget honest; off by default, no cost when unset.
namespace {

bool tracing() {
    static const bool on = std::getenv("AURINK_LLAMA_TRACE") != nullptr;
    return on;
}

double msSince(std::chrono::steady_clock::time_point start) {
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

} // namespace

// Port of the warm bridge that used to live in LlamaCppBridge.swift. The model
// stays mapped between calls; the inference context is created per call.
//
// Contexts are not reused across calls: the catalog models are hybrid
// (transformer + recurrent layers) and a recurrent state cannot be rewound to an
// arbitrary position (`llama_memory_seq_rm` fails at the shared boundary). What
// DOES work is save/restore: the shared chat prefix (system prompt + worked
// pairs, ~600 tokens) is evaluated once, its sequence state is copied out, and
// later calls restore that state and only prefill the new user turn. The prompt
// itself is untouched - it is the distribution this model was trained on - and
// the ~2.3 s prefill it used to cost is gone.

namespace {

std::mutex g_lock;
llama_model *g_model = nullptr;
std::string g_modelPath;
/// iOS refuses GPU work to a backgrounded app. Once Metal fails mid-decode the
/// model is reloaded without GPU layers, so later calls stop paying for a
/// backend this process cannot use.
bool g_gpuDisabled = false;
/// Set by the Swift side when the app is not in the foreground: skip Metal
/// entirely instead of discovering the refusal mid-decode (or dying in it).
bool g_forceCPU = false;
/// Whether the resident model was loaded with GPU layers.
bool g_modelUsedGPU = false;

/// Sequence state at the end of the shared chat prefix. Valid only for the
/// model, prefix tokens and context size it was captured with.
struct PrefixState {
    std::string modelPath;
    std::vector<llama_token> tokens;
    std::vector<uint8_t> data;
    int nCtx = 0;
    bool valid = false;
};
PrefixState g_prefix;

void setError(char **error, const std::string &message) {
    if (error == nullptr) { return; }
    char *copy = static_cast<char *>(std::malloc(message.size() + 1));
    if (copy == nullptr) {
        *error = nullptr;
        return;
    }
    std::memcpy(copy, message.c_str(), message.size() + 1);
    *error = copy;
}

std::string trim(const std::string &s) {
    const char *ws = " \t\r\n";
    const auto begin = s.find_first_not_of(ws);
    if (begin == std::string::npos) { return ""; }
    const auto end = s.find_last_not_of(ws);
    return s.substr(begin, end - begin + 1);
}

// Qwen-family templates "think" before answering; the reasoning is not part of
// the polished text, so it never reaches the guardrail or the cursor.
std::string stripThinking(const std::string &input) {
    std::string t = input;
    for (;;) {
        const auto open = t.find("<think");
        if (open == std::string::npos) { break; }
        const auto openEnd = t.find('>', open);
        if (openEnd == std::string::npos) { break; }
        const auto close = t.find("</think", openEnd);
        if (close == std::string::npos) { break; }
        const auto closeEnd = t.find('>', close);
        if (closeEnd == std::string::npos) { break; }
        t.erase(open, closeEnd + 1 - open);
    }
    return trim(t);
}

/// True when the text carries an actual word. A run whose decode step fails (iOS
/// refuses GPU work from a backgrounded app) returns one punctuation mark like
/// "!" and used to look like a finished polish, so treat that as no output.
bool hasWordCharacter(const std::string &text) {
    // Walk UTF-8 code points: full-width punctuation ("！", "。") is >= 0x80 too,
    // so the byte value alone cannot tell a word from a mark.
    size_t i = 0;
    while (i < text.size()) {
        const unsigned char lead = static_cast<unsigned char>(text[i]);
        uint32_t cp = lead;
        size_t len = 1;
        if ((lead & 0xE0) == 0xC0) { cp = lead & 0x1F; len = 2; }
        else if ((lead & 0xF0) == 0xE0) { cp = lead & 0x0F; len = 3; }
        else if ((lead & 0xF8) == 0xF0) { cp = lead & 0x07; len = 4; }
        for (size_t k = 1; k < len && i + k < text.size(); k++) {
            cp = (cp << 6) | (static_cast<unsigned char>(text[i + k]) & 0x3F);
        }
        i += len;
        if (cp < 0x80) {
            const bool asciiWord = (cp >= '0' && cp <= '9') ||
                                   (cp >= 'A' && cp <= 'Z') ||
                                   (cp >= 'a' && cp <= 'z');
            if (asciiWord) { return true; }
        } else if ((cp >= 0x00C0 && cp <= 0x024F) ||  // Latin letters with accents
                   (cp >= 0x0370 && cp <= 0x03FF) ||  // Greek
                   (cp >= 0x0400 && cp <= 0x04FF) ||  // Cyrillic
                   (cp >= 0x3040 && cp <= 0x30FF) ||  // Hiragana / Katakana
                   (cp >= 0x3400 && cp <= 0x4DBF) ||  // CJK extension A
                   (cp >= 0x4E00 && cp <= 0x9FFF) ||  // CJK unified
                   (cp >= 0xAC00 && cp <= 0xD7AF)) {  // Hangul
            return true;
        }
    }
    return false;
}

bool decodeTokens(llama_context *ctx, const llama_token *tokens, int count, int startPos,
                  int maxChunk = 512) {
    if (maxChunk < 1) { maxChunk = 1; }
    int offset = 0;
    while (offset < count) {
        const int n = std::min(maxChunk, count - offset);
        llama_batch batch = llama_batch_init(n, 0, 1);
        batch.n_tokens = n;
        for (int i = 0; i < n; i++) {
            batch.token[i] = tokens[offset + i];
            batch.pos[i] = static_cast<llama_pos>(startPos + offset + i);
            batch.n_seq_id[i] = 1;
            batch.seq_id[i][0] = 0;
            batch.logits[i] = (i == n - 1 && offset + n == count) ? 1 : 0;
        }
        const int rc = llama_decode(ctx, batch);
        llama_batch_free(batch);
        if (rc != 0) { return false; }
        offset += n;
    }
    return true;
}

void dropModel() {
    if (g_model != nullptr) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    g_modelPath.clear();
    g_modelUsedGPU = false;
    g_prefix = PrefixState{};
}

// ggml's Metal devices assert on process exit if a model is still resident
// (`GGML_ASSERT([rsets->data count] == 0)` in ggml_metal_device_free). This
// handler is registered the first time a model is loaded, i.e. after ggml's own
// statics, so it runs BEFORE their destructors and the device teardown is clean.
void unloadAtExit() {
    g_lock.lock();
    dropModel();
    g_lock.unlock();
}

void savePrefixState(llama_context *ctx, const std::vector<llama_token> &tokens, int nCtx) {
    const size_t size = llama_state_seq_get_size(ctx, 0);
    if (size == 0) {
        g_prefix = PrefixState{};
        return;
    }
    g_prefix.data.assign(size, 0);
    const auto t0 = std::chrono::steady_clock::now();
    const size_t got = llama_state_seq_get_data(ctx, g_prefix.data.data(), size, 0);
    const double saveMs = msSince(t0);
    g_prefix.tokens = tokens;
    g_prefix.modelPath = g_modelPath;
    g_prefix.nCtx = nCtx;
    g_prefix.valid = got == size;
    if (!g_prefix.valid) { g_prefix.data.clear(); }
    if (tracing()) {
        std::fprintf(stderr, "[llama] prefix saved %zu bytes in %.0fms ok=%d\n", size,
                     saveMs, g_prefix.valid ? 1 : 0);
    }
}

bool ensureModel(const std::string &path) {
    if (g_model != nullptr && g_modelPath == path) { return true; }
    dropModel();
    llama_backend_init();
    ggml_backend_load_all(); // no-op when backends are statically linked
    llama_model_params params = llama_model_default_params();
    params.n_gpu_layers = (g_gpuDisabled || g_forceCPU) ? 0 : 99; // Metal where the build has it; CPU builds ignore it
    g_model = llama_model_load_from_file(path.c_str(), params);
    if (g_model == nullptr) { return false; }
    g_modelUsedGPU = params.n_gpu_layers > 0;
    g_modelPath = path;
    // Registered AFTER the first load on purpose: ggml's Metal device registry is
    // a function-local static built during load, and atexit runs LIFO, so our
    // handler must be registered later to run before that teardown.
    static bool registeredAtExit = false;
    if (!registeredAtExit) {
        std::atexit(unloadAtExit);
        registeredAtExit = true;
    }
    return true;
}

} // namespace

/// One generation pass with `g_lock` already held; defined below the entry point.
static char *generateLocked(const char *model_path,
                            const char *const *roles,
                            const char *const *contents,
                            int count,
                            int max_new_tokens,
                            char **error,
                            bool *decodeFailedOut);

extern "C" void aurink_llama_set_force_cpu(bool force_cpu) {
    std::lock_guard<std::mutex> guard(g_lock);
    g_forceCPU = force_cpu;
    if (force_cpu && g_modelUsedGPU) { dropModel(); }
}

extern "C" char *aurink_llama_generate(const char *model_path,
                                       const char *const *roles,
                                       const char *const *contents,
                                       int count,
                                       int max_new_tokens,
                                       char **error) {
    if (error != nullptr) { *error = nullptr; }
    std::lock_guard<std::mutex> guard(g_lock);
    bool decodeFailed = false;
    char *out = generateLocked(model_path, roles, contents, count, max_new_tokens, error,
                               &decodeFailed);
    if (out == nullptr && decodeFailed && !g_gpuDisabled) {
        // iOS refuses GPU work to a backgrounded app: Metal fails on the first
        // decode step and the run would hand back one character ("!"). Reload
        // without GPU layers and run the same request on the CPU instead.
        g_gpuDisabled = true;
        dropModel();
        if (error != nullptr && *error != nullptr) {
            std::free(*error);
            *error = nullptr;
        }
        decodeFailed = false;
        out = generateLocked(model_path, roles, contents, count, max_new_tokens, error,
                             &decodeFailed);
    }
    return out;
}

/// One generation attempt. Caller holds `g_lock`.
static char *generateLocked(const char *model_path,
                     const char *const *roles,
                     const char *const *contents,
                     int count,
                     int max_new_tokens,
                     char **error,
                     bool *decodeFailedOut) {
    *decodeFailedOut = false;
    if (model_path == nullptr || roles == nullptr || contents == nullptr || count <= 0) {
        setError(error, "參數不完整");
        return nullptr;
    }
    if (max_new_tokens <= 0) { max_new_tokens = 512; }

    const auto startedAll = std::chrono::steady_clock::now();
    const auto startedLoad = startedAll;
    if (!ensureModel(model_path)) {
        setError(error, "無法載入模型");
        return nullptr;
    }
    const double loadMs = msSince(startedLoad);

    const char *tmpl = llama_model_chat_template(g_model, nullptr);
    if (tmpl == nullptr) {
        setError(error, "模型沒有聊天樣板");
        return nullptr;
    }

    std::vector<llama_chat_message> chat;
    chat.reserve(static_cast<size_t>(count));
    for (int i = 0; i < count; i++) {
        chat.push_back(llama_chat_message{roles[i], contents[i]});
    }

    std::vector<char> buf(1 << 16);
    int needed = llama_chat_apply_template(tmpl, chat.data(), chat.size(), true,
                                           buf.data(), static_cast<int32_t>(buf.size()));
    if (needed < 0) {
        setError(error, "套用聊天樣板失敗");
        return nullptr;
    }
    if (needed >= static_cast<int>(buf.size())) {
        buf.assign(static_cast<size_t>(needed) + 1, '\0');
        needed = llama_chat_apply_template(tmpl, chat.data(), chat.size(), true,
                                           buf.data(), static_cast<int32_t>(buf.size()));
        if (needed < 0) {
            setError(error, "套用聊天樣板失敗");
            return nullptr;
        }
    }
    const std::string prompt(buf.data(), static_cast<size_t>(needed));

    const llama_vocab *vocab = llama_model_get_vocab(g_model);
    std::vector<llama_token> tokens(prompt.size() + 16);
    int n = llama_tokenize(vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
                           tokens.data(), static_cast<int32_t>(tokens.size()), true, true);
    if (n < 0) {
        tokens.assign(static_cast<size_t>(-n), 0);
        n = llama_tokenize(vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
                           tokens.data(), static_cast<int32_t>(tokens.size()), true, true);
    }
    if (n < 0) {
        setError(error, "切詞失敗");
        return nullptr;
    }
    tokens.resize(static_cast<size_t>(n));

    // The shared prefix is everything up to and including the last user turn's
    // opener. Rebuilding it with the same template and checking that it is a
    // strict string AND token prefix of the real prompt is what makes it safe to
    // restore a saved state: a template that reflows the last turn (or a
    // tokenizer that merges across the seam) simply disables the cache.
    static const bool noPrefixCache = std::getenv("AURINK_NO_PREFIX_CACHE") != nullptr;
    bool havePrefix = false;
    std::vector<llama_token> prefixTokens;
    if (count >= 2 && !noPrefixCache) {
        std::vector<char> pbuf(1 << 16);
        std::vector<llama_chat_message> pchat(chat.begin(), chat.end() - 1);
        const int pk = llama_chat_apply_template(tmpl, pchat.data(),
                                                 static_cast<size_t>(pchat.size()), false,
                                                 pbuf.data(), static_cast<int32_t>(pbuf.size()));
        if (pk > 0 && pk < static_cast<int>(pbuf.size())) {
            std::string pstr(pbuf.data(), static_cast<size_t>(pk));
            pstr += "<|im_start|>user\n";
            if (prompt.compare(0, pstr.size(), pstr) == 0) {
                prefixTokens.resize(pstr.size() + 16);
                const int k = llama_tokenize(vocab, pstr.c_str(), static_cast<int32_t>(pstr.size()),
                                             prefixTokens.data(),
                                             static_cast<int32_t>(prefixTokens.size()), true, true);
                if (k > 0 && k < n) {
                    prefixTokens.resize(static_cast<size_t>(k));
                    havePrefix = std::equal(prefixTokens.begin(), prefixTokens.end(),
                                            tokens.begin());
                }
            }
        }
    }

    // Two buckets, not "exactly what this call needs": a saved prefix state is
    // only reusable inside a context of the same size, and every dictation
    // prompt lands in the first bucket. A 4096-token window would allocate KV
    // for positions these calls can never reach, which iPhone memory cannot
    // spare.
    const int ctxNeed = n + max_new_tokens + 32;
    const int ctxTokens = ctxNeed > 1024 ? 2048 : 1024;
    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = static_cast<uint32_t>(ctxTokens);
    // 512 is the measured sweet spot. Letting the batch grow with the prompt
    // halves decode speed (32 tok/s -> 14 tok/s here) for no prefill win, and
    // decode is the part the user waits on. AURINK_LLAMA_BATCH is a bench knob
    // for measuring the prefill side on a device without rebuilding the app.
    static const int batchCap = []() {
        const char *env = std::getenv("AURINK_LLAMA_BATCH");
        const int v = env != nullptr ? std::atoi(env) : 0;
        return v >= 64 ? v : 512;
    }();
    const int batch = n < batchCap ? (n < 64 ? 64 : n) : batchCap;
    cp.n_batch = static_cast<uint32_t>(batch);
    cp.n_ubatch = static_cast<uint32_t>(batch);
    const unsigned hw = std::thread::hardware_concurrency();
    const int threads = hw > 3 ? static_cast<int>(hw) - 2 : 2;
    cp.n_threads = threads;
    cp.n_threads_batch = threads;
    cp.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED;

    llama_context *ctx = llama_init_from_model(g_model, cp);
    if (ctx == nullptr) {
        setError(error, "無法建立推論 context");
        return nullptr;
    }
    const bool cacheHit = havePrefix && g_prefix.valid &&
                          g_prefix.nCtx == ctxTokens &&
                          g_prefix.modelPath == g_modelPath &&
                          g_prefix.tokens == prefixTokens;
    const int prefixLen = havePrefix ? static_cast<int>(prefixTokens.size()) : 0;
    bool restored = false;
    if (cacheHit) {
        restored = llama_state_seq_set_data(ctx, g_prefix.data.data(), g_prefix.data.size(), 0) > 0;
        if (tracing()) {
            std::fprintf(stderr, "[llama] prefix restore %s (%d tok, %zu bytes)\n",
                         restored ? "ok" : "failed", prefixLen, g_prefix.data.size());
        }
        // A state that does not load into this context must not be trusted
        // again; drop it and prefill normally.
        if (!restored) { g_prefix = PrefixState{}; }
    }
    bool prefillOk = true;
    if (restored) {
        prefillOk = decodeTokens(ctx, tokens.data() + prefixLen, n - prefixLen,
                                 prefixLen, batch);
    } else if (havePrefix) {
        prefillOk = decodeTokens(ctx, tokens.data(), prefixLen, 0, batch);
        if (prefillOk && !g_prefix.valid) { savePrefixState(ctx, prefixTokens, ctxTokens); }
        if (prefillOk) {
            prefillOk = decodeTokens(ctx, tokens.data() + prefixLen, n - prefixLen,
                                     prefixLen, batch);
        }
    } else {
        prefillOk = decodeTokens(ctx, tokens.data(), n, 0, batch);
    }
    if (!prefillOk) {
        llama_free(ctx);
        setError(error, "推論失敗");
        return nullptr;
    }
    const double prefillMs = msSince(startedLoad) - loadMs;

    llama_sampler *smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    std::string out;
    int generated = 0;
    const auto startedDecode = std::chrono::steady_clock::now();
    for (int i = 0; i < max_new_tokens; i++) {
        const llama_token tok = llama_sampler_sample(smpl, ctx, -1);
        if (llama_vocab_is_eog(vocab, tok)) { break; }
        char piece[64];
        const int written = llama_token_to_piece(vocab, tok, piece,
                                                 static_cast<int32_t>(sizeof(piece)), 0, false);
        if (written > 0) { out.append(piece, static_cast<size_t>(written)); }
        generated++;
        if (!decodeTokens(ctx, &tok, 1, n + i)) { *decodeFailedOut = true; break; }
    }
    const double decodeMs = msSince(startedDecode);
    llama_sampler_free(smpl);
    llama_free(ctx);

    if (tracing()) {
        const double totalMs = msSince(startedAll);
        std::fprintf(stderr,
                     "[llama] load=%.0fms gpu=%d prompt=%d tok prefill=%.0fms gen=%d tok "
                     "decode=%.0fms (%.1f tok/s) total=%.0fms think=%s\n",
                     loadMs, g_modelUsedGPU ? 1 : 0, n, prefillMs, generated, decodeMs,
                     decodeMs > 0 ? generated / (decodeMs / 1000.0) : 0.0,
                     totalMs,
                     out.find("<think") != std::string::npos ? "yes" : "no");
    }

    const std::string cleaned = stripThinking(out);
    if (*decodeFailedOut) {
        setError(error, "推論中斷(裝置不允許背景使用 GPU)");
        return nullptr;
    }
    if (cleaned.empty() || !hasWordCharacter(cleaned)) {
        setError(error, "模型沒有輸出");
        return nullptr;
    }
    char *result = static_cast<char *>(std::malloc(cleaned.size() + 1));
    if (result == nullptr) {
        setError(error, "記憶體不足");
        return nullptr;
    }
    std::memcpy(result, cleaned.c_str(), cleaned.size() + 1);
    return result;
}

extern "C" void aurink_llama_free(char *text) {
    std::free(text);
}

extern "C" void aurink_llama_unload(void) {
    std::lock_guard<std::mutex> guard(g_lock);
    dropModel();
}
