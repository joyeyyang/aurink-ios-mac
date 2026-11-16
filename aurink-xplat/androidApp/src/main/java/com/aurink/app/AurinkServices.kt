package com.aurink.app

import com.aurink.core.asr.AsrEngine
import com.aurink.core.asr.WhisperBridge
import com.aurink.core.pipeline.DictationPipeline
import com.aurink.core.pipeline.KeywordLayerLogic
import com.aurink.core.pipeline.KeywordList
import com.aurink.core.polish.FallbackPolishEngine
import com.aurink.core.polish.LlamaBridge
import com.aurink.core.polish.LlamaPolishEngine
import com.aurink.core.polish.PolishEngine
import com.aurink.core.store.AndroidKeyValueStore
import com.aurink.core.store.AndroidModelDownloader
import com.aurink.core.store.AppPaths
import com.aurink.core.store.HistoryStore
import com.aurink.core.store.KeywordStore
import com.aurink.core.store.ModelCatalog
import com.aurink.core.store.ModelManager
import com.aurink.core.store.ModelStatus
import com.aurink.core.store.SettingsStore
import com.aurink.core.util.AndroidPlatform
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * The app's shared singletons. Engines are lazy: nothing loads a model into
 * memory until a take actually needs it (phones are memory-tight).
 */
object AurinkServices {

    private val context get() = requireNotNull(AndroidPlatform.appContext) { "AurinkApp not created" }

    val settings: SettingsStore by lazy { SettingsStore(AndroidKeyValueStore(context)) }
    val keywordStore: KeywordStore by lazy {
        KeywordStore("${AppPaths.root}/keywords.json").also { store ->
            KeywordLayerLogic(store).sync(KeywordList.parse(settings.keywords))
        }
    }
    val history: HistoryStore by lazy { HistoryStore() }

    val models: ModelManager by lazy {
        ModelManager(
            asrModelKindRaw = { null }, // whisper.cpp small q5_1, same as iOS default
            downloader = AndroidModelDownloader(),
        )
    }

    /** True when the ASR model files are all on disk (IME gates the mic on this). */
    val asrReady = MutableStateFlow(false)

    fun refreshModelState() {
        models.refresh()
        asrReady.value = models.asrReady
    }

    private var asr: WhisperBridge? = null

    @Synchronized
    private fun asrEngine(): AsrEngine {
        var engine = asr
        if (engine == null) {
            engine = WhisperBridge()
            asr = engine
        }
        val path = models.filePath(ModelCatalog.activeASR(null).first())
        engine.load(path)
        return engine
    }

    private var llama: LlamaBridge? = null

    @Synchronized
    private fun polishEngine(): PolishEngine {
        val llmPath = models.llmPath(settings.llmModelID)
        if (settings.polishWithModel && llmPath != null) {
            var bridge = llama
            if (bridge == null) {
                bridge = LlamaBridge(nCtx = 2048)
                llama = bridge
            }
            if (bridge.load(llmPath)) {
                return LlamaPolishEngine(modelPathProvider = { llmPath }, completion = bridge.completion)
            }
        }
        return FallbackPolishEngine()
    }

    fun pipeline(): DictationPipeline = DictationPipeline(
        store = keywordStore,
        settings = settings,
        asr = asrEngine(),
        polishEngineProvider = { polishEngine() },
        history = history,
    )

    fun isModelDownloaded(id: String): Boolean {
        val spec = ModelCatalog.spec(id) ?: return false
        return models.status(of = spec) == ModelStatus.Ready
    }
}
