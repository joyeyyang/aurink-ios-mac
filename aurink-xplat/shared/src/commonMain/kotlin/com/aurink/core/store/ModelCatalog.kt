package com.aurink.core.store

/**
 * Model catalog + download manager. Models, sizes and checksums come from
 * hushkey's models/manifest.json (download = true entries, plus the LLM
 * choices), exactly as in the iOS app, so the same GGUF/ONNX files are
 * fetched from the same URLs on every platform.
 *
 * Ported from Shared/Store/ModelManager.swift.
 */

data class ModelSpec(
    val id: String,
    val role: Role,
    val title: String,
    val summary: String,
    val url: String,
    /** Path under the models directory. */
    val file: String,
    val bytes: Long,
    val sha256: String,
    /** Needed for the app to work (not optional). */
    val required: Boolean,
) {
    enum class Role { Asr, Llm, Diarization }
}

object ModelCatalog {
    const val defaultLLMID = "llm-qwen3.5-2b-q4-k-m"

    /** Folder (under asr/) of the speech model in use. Mirrors ASRModelKind (same settings key "asrModelKind"). */
    fun asrFolder(asrModelKindRaw: String?): String =
        if (asrModelKindRaw == "dolphinBaseInt8") "asr/dolphin/" else "asr/whisper-cpp/"

    /** Only the files of the selected speech model; the other model's files never block or download. */
    fun activeASR(asrModelKindRaw: String?): List<ModelSpec> =
        all.filter { it.role == ModelSpec.Role.Asr && it.file.startsWith(asrFolder(asrModelKindRaw)) }

    val all: List<ModelSpec> = listOf(
        ModelSpec(
            id = "asr-whisper-cpp-small-q5", role = ModelSpec.Role.Asr, title = "語音辨識 Whisper small",
            summary = "whisper.cpp,中英混合與專有名詞較穩,190 MB",
            url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
            file = "asr/whisper-cpp/ggml-small-q5_1.bin", bytes = 190_085_487,
            sha256 = "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb", required = true,
        ),
        ModelSpec(
            id = "asr-dolphin-base-int8", role = ModelSpec.Role.Asr, title = "語音辨識 Dolphin base",
            summary = "40 種東方語言、22 種中文方言(含閩南語),99 MB",
            url = "https://huggingface.co/csukuangfj/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02/resolve/main/model.int8.onnx",
            file = "asr/dolphin/model.int8.onnx", bytes = 103_729_802,
            sha256 = "a3aa46c97f3f60f135ff949793cb05fabe7a0b3c484dc2e3cc699d354ee11b76", required = true,
        ),
        ModelSpec(
            id = "asr-dolphin-base-tokens", role = ModelSpec.Role.Asr, title = "辨識字典檔",
            summary = "要跟辨識模型放在一起,493 KB",
            url = "https://huggingface.co/csukuangfj/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02/resolve/main/tokens.txt",
            file = "asr/dolphin/tokens.txt", bytes = 504_662,
            sha256 = "c3788261a51df1899ea4b210b552cd42139204de72c0ad60f6cebb199078872e", required = true,
        ),
        ModelSpec(
            id = "llm-qwen3.5-2b-q4-k-m", role = ModelSpec.Role.Llm, title = "Aurink 1 Pro · 2B",
            summary = "預設。改寫與整理品質較好,1.2 GB",
            url = "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q4_K_M.gguf",
            file = "llm/Qwen3.5-2B-Q4_K_M.gguf", bytes = 1_280_835_840,
            sha256 = "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223", required = true,
        ),
        ModelSpec(
            id = "llm-qwen3.5-0.8b-q4-k-m", role = ModelSpec.Role.Llm, title = "Aurink 1 Light · 0.8B",
            summary = "Aurink 1 微調版。最快、最省記憶體,適合逐句潤飾,510 MB",
            url = "https://huggingface.co/joyyang0429/aurink1-light-08b-gguf/resolve/main/aurink1-light-08b-q4_k_m.gguf",
            file = "llm/aurink1-light-08b-q4_k_m.gguf", bytes = 534_701_824,
            sha256 = "ad3e02ba6936d96bd42f38dc67c42235c0e28c2eaa405d0470ad2ee497f91876", required = false,
        ),
        ModelSpec(
            id = "llm-qwen3.5-2b-q5-k-m", role = ModelSpec.Role.Llm, title = "替代 · 2B Q5",
            summary = "Aurink 1 Pro 的替代量化。檔案較大,品質略好,1.4 GB",
            url = "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q5_K_M.gguf",
            file = "llm/Qwen3.5-2B-Q5_K_M.gguf", bytes = 1_435_238_656,
            sha256 = "1885b3a9195f8cc09da9a7a7a75afdc1e8d5cbf9fc4a499c3961dddea37098ac", required = false,
        ),
        ModelSpec(
            id = "llm-qwen3.5-4b-q4-k-m", role = ModelSpec.Role.Llm, title = "潤飾 Qwen3.5 4B · Q4",
            summary = "品質最好,建議在桌機使用,2.6 GB",
            url = "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-4B-Q4_K_M.gguf",
            file = "llm/Qwen3.5-4B-Q4_K_M.gguf", bytes = 2_740_937_888,
            sha256 = "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4", required = false,
        ),
        ModelSpec(
            id = "diar-segmentation-pyannote3", role = ModelSpec.Role.Diarization, title = "說話人切分 pyannote 3.0",
            summary = "會議結束時分辨說話人的切分模型(sherpa-onnx,int8),1.5 MB",
            url = "https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/resolve/main/model.int8.onnx",
            file = "diarization/seg-pyannote3.int8.onnx", bytes = 1_540_506,
            sha256 = "d582f4b4c6b48205de7e0643c57df0df5615a3c176189be3fc461e9d18827b5d", required = false,
        ),
        ModelSpec(
            id = "diar-embedding-campplus", role = ModelSpec.Role.Diarization, title = "聲紋嵌入 CAM++",
            summary = "3D-Speaker 中文聲紋嵌入,27 MB;要換別的嵌入模型改這一條即可",
            url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx",
            file = "diarization/campplus.onnx", bytes = 28_281_138,
            sha256 = "f682b514c05d947ee3fa91cd6ec6c5c7543479a128373fa29b1faedccd21fd11", required = false,
        ),
    )

    fun spec(id: String): ModelSpec? = all.firstOrNull { it.id == id }

    /**
     * LLMs offered in the picker. iOS hides the 4B model under 12 GB RAM; on
     * Android apply the same rule (pass the device RAM), on desktop all are
     * visible.
     */
    fun visibleLLMs(ramBytes: Long? = null): List<ModelSpec> {
        val llms = all.filter { it.role == ModelSpec.Role.Llm }
        if (ramBytes != null && ramBytes < 12_000_000_000) {
            return llms.filter { it.id != "llm-qwen3.5-4b-q4-k-m" }
        }
        return llms
    }
}

sealed interface ModelStatus {
    object NotDownloaded : ModelStatus
    data class Downloading(val progress: Double) : ModelStatus
    object Verifying : ModelStatus
    object Ready : ModelStatus
    data class Failed(val message: String) : ModelStatus
}
