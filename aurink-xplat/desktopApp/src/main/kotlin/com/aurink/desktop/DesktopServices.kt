package com.aurink.desktop

import com.aurink.core.asr.AsrEngine
import com.aurink.core.asr.WhisperBridge
import com.aurink.core.pipeline.DictationPipeline
import com.aurink.core.pipeline.KeywordLayerLogic
import com.aurink.core.pipeline.KeywordList
import com.aurink.core.polish.FallbackPolishEngine
import com.aurink.core.polish.LlamaBridge
import com.aurink.core.polish.LlamaPolishEngine
import com.aurink.core.polish.PolishEngine
import com.aurink.core.store.AppPaths
import com.aurink.core.store.DesktopKeyValueStore
import com.aurink.core.store.DesktopModelDownloader
import com.aurink.core.store.HistoryStore
import com.aurink.core.store.KeywordStore
import com.aurink.core.store.ModelCatalog
import com.aurink.core.store.ModelManager
import com.aurink.core.store.SettingsStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * Desktop singletons, mirroring the Android wiring: engines are lazy so a
 * model only loads into memory when a take needs it.
 */
object DesktopServices {

    val settings: SettingsStore by lazy { SettingsStore(DesktopKeyValueStore()) }
    val keywordStore: KeywordStore by lazy {
        KeywordStore(AppPaths.keywordsFile).also { store ->
            KeywordLayerLogic(store).sync(KeywordList.parse(settings.keywords))
        }
    }
    val history: HistoryStore by lazy { HistoryStore() }

    val models: ModelManager by lazy {
        ModelManager(
            asrModelKindRaw = { null }, // whisper.cpp small q5_1, same as iOS default
            downloader = DesktopModelDownloader(),
        )
    }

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

    val recorder = DesktopRecorder()

    private val scope = CoroutineScope(Dispatchers.Default)

    private val _recording = MutableStateFlow(false)
    val recording: StateFlow<Boolean> = _recording

    private val _busy = MutableStateFlow(false)
    val busy: StateFlow<Boolean> = _busy

    /** Phone-link server: the iOS app pushes recognized text, we type it. */
    val link: LinkServer by lazy {
        LinkServer { take ->
            scope.launch {
                history.add(take.text.text, raw = take.text.raw, duration = take.text.duration)
                PasteBack.paste(take.text.text)
            }
        }.also { it.start() }
    }

    fun startHotkey() = GlobalHotkey.create { toggleDictation() }.start()

    /** Hotkey handler: first press starts recording, second finishes and pastes. */
    fun toggleDictation() {
        if (_busy.value) return
        if (!_recording.value) {
            if (!recorder.available || !asrReady.value) return
            recorder.start()
            _recording.value = true
        } else {
            _recording.value = false
            val samples = recorder.stop() ?: return
            _busy.value = true
            scope.launch {
                try {
                    val outcome = pipeline().runOnce(samples)
                    if (outcome != null) PasteBack.paste(outcome.text)
                } finally {
                    _busy.value = false
                }
            }
        }
    }
}
