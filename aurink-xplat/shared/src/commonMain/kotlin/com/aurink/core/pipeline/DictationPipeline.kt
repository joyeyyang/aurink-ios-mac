package com.aurink.core.pipeline

import com.aurink.core.asr.ASRPostprocess
import com.aurink.core.asr.AsrEngine
import com.aurink.core.asr.ChunkPlanner
import com.aurink.core.asr.EnergyGate
import com.aurink.core.asr.TextStitcher
import com.aurink.core.asr.WhisperPrompt
import com.aurink.core.keywords.KeywordStore
import com.aurink.core.polish.FallbackPolishEngine
import com.aurink.core.polish.PolishEngine
import com.aurink.core.polish.PolishEngineError
import com.aurink.core.polish.PolishMode
import com.aurink.core.polish.PolishRequest
import com.aurink.core.store.HistoryRecord
import com.aurink.core.store.HistoryStore
import com.aurink.core.store.SettingsStore
import com.aurink.core.util.nowEpochSeconds

/**
 * One take of dictation, end to end:
 * samples -> energy gate -> whisper (chunked, prompted) -> echo/loop gates ->
 * s2t -> keyword correction (layer 1) -> polish with gated keyword hints
 * (layer 2) -> post-check -> history -> final text.
 *
 * Wires together only already-ported, already-tested pieces; the layer rules
 * are the ones documented in KeywordLayers: a listed keyword never overrides
 * what was said, and every change is recorded as a KeywordChange.
 *
 * The pipeline is engine-agnostic: the app injects the ASR engine and picks
 * the polish engine (LlamaPolishEngine when the model is installed and the
 * user kept model polish on, FallbackPolishEngine otherwise).
 */
class DictationPipeline(
    private val store: KeywordStore,
    private val settings: SettingsStore,
    private val asr: AsrEngine,
    /** Picked per take so a model landing or a settings flip takes effect immediately. */
    private val polishEngineProvider: () -> PolishEngine,
    private val history: HistoryStore? = null,
    private val language: () -> String? = { settings.languageCode },
) {

    data class Outcome(
        /** Final text to type. */
        val text: String,
        /** What the ASR actually heard (after s2t, before any correction). */
        val raw: String,
        /** Every substitution the layers made or accepted, for the result screen. */
        val changes: List<KeywordChange>,
        /** True when no on-device model produced the final text. */
        val usedFallback: Boolean,
        val elapsed: Double,
        /** Set when part of the pipeline could not do its job (e.g. model output rejected). */
        val caveat: String? = null,
    )

    private val layer = KeywordLayerLogic(store)

    /**
     * Runs one take. Returns null when there was no speech (silence, or the
     * model echoed its prompt / looped on noise) - the caller just resets.
     */
    suspend fun runOnce(
        samples: FloatArray,
        mode: PolishMode = PolishMode.Refine(com.aurink.core.polish.PolishTone.fromRaw(null)),
    ): Outcome? {
        val started = nowEpochSeconds()

        // 1. Drop silence; never hand the model a tiny clip.
        val trimmed = EnergyGate.trim(samples) ?: return null
        val audio = EnergyGate.padForModel(trimmed)

        // 2-3. Transcribe in chunks with the keyword prompt, stitch the overlap.
        val keywords = layer.texts
        val prompt = WhisperPrompt.make(keywords)
        val lang = language()
        val parts = ArrayList<String>()
        for (range in ChunkPlanner.chunks(audio.size)) {
            val slice = audio.copyOfRange(range.first, range.last + 1)
            parts.add(asr.transcribe(slice, prompt, lang) ?: "")
        }
        val joined = TextStitcher.join(parts.filter { it.isNotBlank() })
        if (joined.isBlank()) return null
        if (ASRPostprocess.isPromptEcho(joined, prompt)) return null
        if (ASRPostprocess.isRepetitionLoop(joined)) return null
        val raw = ASRPostprocess.finalText(joined) ?: return null

        // 4. Layer 1: pinyin post-correction (automatic replacements only).
        var changes = ArrayList<KeywordChange>()
        var text = raw
        if (settings.keywordCorrection) {
            val (corrected, ch) = layer.correct(raw, automaticPhonetic = settings.keywordAutoPhonetic)
            text = corrected
            changes.addAll(ch)
        }
        val guarded = changes.map { it.keyword }

        // 5. Polish with gated hints (layer 2a).
        val engine = polishEngineProvider()
        var usedFallback = engine is FallbackPolishEngine
        var caveat: String? = null
        val gated = if (settings.keywordInjection) {
            KeywordInjector.gate(text, keywords, layer)
        } else {
            emptyList()
        }
        val request = PolishRequest(
            text = text,
            mode = mode,
            audioDuration = audio.size / 16000.0,
            keywordsHint = KeywordInjector.promptLine(gated),
        )
        var polished: String = text
        var engineFailed = false
        try {
            polished = engine.polish(request).text
        } catch (e: PolishEngineError) {
            engineFailed = true
            if (engine !is FallbackPolishEngine) {
                // Model refused/failed: rules still remove fillers.
                try {
                    polished = FallbackPolishEngine().polish(request).text
                    usedFallback = true
                    caveat = "本機模型未可用,改用規則潤飾"
                } catch (e2: PolishEngineError) {
                    polished = text
                    caveat = "無法潤飾,保留原文"
                }
            } else {
                polished = text
                caveat = if (mode is PolishMode.Translate) "翻譯需要本機模型" else "無法潤飾,保留原文"
            }
        }

        // 6. Layer 2b: the model may not invent keywords or drop corrected ones.
        if (!engineFailed && settings.keywordInjection && keywords.isNotEmpty()) {
            val check = KeywordPostCheck.verify(input = text, output = polished, keywords = keywords, layer = layer)
            if (check.rejected || !KeywordPostCheck.keepsGuarded(polished, guarded)) {
                polished = text
                caveat = "模型改動了關鍵詞,已還原"
            } else {
                polished = check.text
                changes.addAll(check.changes)
            }
        }

        // 7. History.
        history?.add(text = polished, raw = raw, kind = HistoryRecord.Kind.Plain, duration = audio.size / 16000.0)

        return Outcome(
            text = polished,
            raw = raw,
            changes = changes,
            usedFallback = usedFallback,
            elapsed = nowEpochSeconds() - started,
            caveat = caveat,
        )
    }
}
