#ifndef AURINK_LLAMA_SHIM_H
#define AURINK_LLAMA_SHIM_H

/// The only llama.cpp surface the Swift side sees.
///
/// Why a shim instead of `import llama`: `whisper.xcframework` ships an older
/// ggml.h, and importing both modules into one Swift target fails with
/// "'ggml_type' has different definitions in different modules". Keeping the
/// llama headers in a C++ translation unit means they never enter Swift's
/// module graph, while the app still links the real GGUF runtime.
///
/// This header must stay plain C (no ggml/llama types): it is included by the
/// Swift bridging header.

#ifdef __cplusplus
extern "C" {
#endif

/// Runs one chat completion.
///
/// `roles` and `contents` are `count` parallel C-string arrays
/// ("system" / "user" / "assistant"). The model's own chat template is applied.
/// Returns a malloc'd UTF-8 string to free with `aurink_llama_free`, or NULL on
/// failure with a malloc'd message in `error` (when non-NULL).
char *aurink_llama_generate(const char *model_path,
                            const char *const *roles,
                            const char *const *contents,
                            int count,
                            int max_new_tokens,
                            char **error);

void aurink_llama_free(char *text);

/// Releases the mapped model (result screen reset, background, memory warning).
void aurink_llama_unload(void);

#ifdef __cplusplus
}
#endif

#endif
