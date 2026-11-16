package com.aurink.core

import com.aurink.core.asr.ASRPostprocess
import com.aurink.core.asr.CTCSpotting
import com.aurink.core.asr.ChunkPlanner
import com.aurink.core.asr.EnergyGate
import com.aurink.core.asr.TextStitcher
import com.aurink.core.asr.WhisperPrompt
import com.aurink.core.keywords.KeywordStore
import com.aurink.core.link.LinkCandidate
import com.aurink.core.link.LinkFraming
import com.aurink.core.link.LinkMessage
import com.aurink.core.link.LinkPairing
import com.aurink.core.link.LinkText
import com.aurink.core.pipeline.KeywordInjector
import com.aurink.core.pipeline.KeywordLayerLogic
import com.aurink.core.pipeline.KeywordPostCheck
import com.aurink.core.util.PlatformFiles
import com.aurink.core.util.randomUuidString
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.TimeSource

/**
 * Keyword layers + ASR helpers + phone link self-test,
 * ported from Tests/KeywordLayersSelfTest/main.swift.
 */
class KeywordLayersSelfTest {

    @Test
    fun keywordLayers() {
        val tmp = "${PlatformFiles.tempDir()}/kw-${randomUuidString()}.json"
        val store = KeywordStore(tmp)
        val kws = listOf("聽筆", "霧峰")
        for (k in kws) store.add(text = k)
        val layer = KeywordLayerLogic(store)

        // plain text with no keywords must be untouched
        for (s in listOf("今天我們開會討論公司的公式", "至於這個問題我覺得可以", "請把繪圖和串流的部分做完")) {
            val (text, changes) = layer.correct(s)
            assertEquals(s, text, "untouched: $s")
            assertTrue(changes.isEmpty(), "no changes: $s")
        }

        // post-check never lets the model add a keyword that was not said
        val v = KeywordPostCheck.verify(input = "今天天氣很好", output = "今天聽筆天氣很好", keywords = listOf("聽筆"), layer = layer)
        assertTrue(v.rejected || !v.text.contains("聽筆"), "post-check reverts or rejects an unlicensed keyword")

        // gate keeps only keywords that are in the text
        val g = KeywordInjector.gate(text = "我用聽筆記錄", keywords = listOf("聽筆", "霧峰", "Cloudflare"), layer = layer)
        assertTrue(g.contains("聽筆") && !g.contains("Cloudflare"), "gate only matching")

        // cap
        val many = (0 until 40).map { "詞語$it" }
        assertTrue(KeywordInjector.gate(text = many.joinToString(""), keywords = many, layer = layer).size <= 20, "gate cap")

        assertTrue(KeywordPostCheck.keepsGuarded(output = "我用聽筆記錄", guarded = listOf("聽筆")), "guarded keyword kept")
        assertFalse(KeywordPostCheck.keepsGuarded(output = "我用聽比記錄", guarded = listOf("聽筆")), "guarded keyword dropped is caught")

        // timing (real measurement, printed for the CI log; not asserted)
        val text = "我今天用聽筆做會議記錄然後整理成文件。".repeat(8)
        val t0 = TimeSource.Monotonic.markNow()
        val c = layer.correct(text)
        val t1 = TimeSource.Monotonic.markNow()
        KeywordInjector.gate(text = text, keywords = kws, layer = layer)
        val t2 = TimeSource.Monotonic.markNow()
        KeywordPostCheck.verify(input = text, output = c.first, keywords = kws, layer = layer)
        val t3 = TimeSource.Monotonic.markNow()
        println(
            "TIMING chars=${text.length} keywords=${kws.size} " +
                "correction=${t1 - t0} gate=${t2 - t1} postcheck=${t3 - t2}",
        )
    }

    @Test
    fun asrCore() {
        // energy gate
        assertNull(EnergyGate.trim(FloatArray(16000)), "silence has no speech")
        val burst = FloatArray(16000)
        for (i in 6000 until 10000) burst[i] = 0.2f * sin(i * 0.3f)
        val trimmed = EnergyGate.trim(burst)
        assertNotNull(trimmed, "gate finds the speech")
        assertTrue(trimmed.size < burst.size && trimmed.size >= 4000, "gate drops silence, keeps speech + padding")
        assertEquals(EnergyGate.MIN_MODEL_SAMPLES, EnergyGate.padForModel(FloatArray(100) { 0.1f }).size, "pads tiny clip")

        // postprocess
        assertNull(ASRPostprocess.finalText(" 。，… "), "punctuation-only is no text")
        assertNull(ASRPostprocess.finalText(""), "empty is no text")
        assertEquals("開會", ASRPostprocess.finalText("开会"), "s2t on output")

        // ctc default hook is a no-op
        assertTrue(
            CTCSpotting.current(listOf("聽筆"), CTCSpotting.LogProbs(frames = 0, vocabSize = 0, data = FloatArray(0), tokens = emptyList())).isEmpty(),
            "ctc default hook is a no-op",
        )
    }

    @Test
    fun phoneLink() {
        // pairing URL round trip + bad input
        val pr = LinkPairing(host = "192.168.1.20", port = 51234, token = LinkPairing.makeToken(), name = "Joy Mac")
        assertEquals(pr, LinkPairing.parse(pr.url), "pairing url round trip")
        assertNull(LinkPairing.parse("aurink://pair?h=1.2.3.4&p=80&t=zz&n=x"), "rejects bad token")
        assertNull(LinkPairing.parse("aurink://record"), "rejects other host")

        // framing, one byte at a time
        val msg = LinkMessage.Text(
            LinkText(
                id = "1", raw = "听笔", text = "聽筆",
                candidates = listOf(LinkCandidate(word = "聽筆", start = 0.1, end = 0.6, score = -2.0)),
                duration = 1.2,
            ),
        )
        val dec = LinkFraming.Decoder()
        val frame = LinkFraming.encode(msg)!!
        val both = frame + LinkFraming.encode(LinkMessage.Ack(id = "1"))!!
        val got = ArrayList<LinkMessage>()
        for (b in both) got += dec.feed(byteArrayOf(b))
        assertEquals(listOf(msg, LinkMessage.Ack(id = "1")), got, "framing survives byte-by-byte delivery")

        val bad = LinkFraming.Decoder()
        bad.feed(byteArrayOf(0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(), 0x00))
        assertTrue(bad.failed, "framing rejects an oversized frame")
    }

    @Test
    fun whisperSupport() {
        // prompt, echo and loop gates, chunking, stitching
        val wp = WhisperPrompt.make(listOf("聽筆", "Aurink"))
        assertTrue(wp.contains("聽筆、Aurink") && wp.length <= WhisperPrompt.MAX_CHARS, "prompt names keywords")
        assertEquals("以下是繁體中文的語音內容。", WhisperPrompt.make(emptyList()), "prompt without keywords")
        assertTrue(
            WhisperPrompt.make((0 until 40).map { "詞$it" }).split("、").size <= 20,
            "prompt caps at 20 keywords",
        )
        assertTrue(ASRPostprocess.isPromptEcho("聽筆、Aurink。", wp), "echo of the prompt is rejected")
        assertTrue(ASRPostprocess.isPromptEcho(" 。", wp), "empty output is an echo")
        assertFalse(ASRPostprocess.isPromptEcho("我今天用聽筆開會", wp), "real sentence is not an echo")
        assertTrue(ASRPostprocess.isRepetitionLoop("謝謝謝謝謝謝謝謝謝謝謝謝"), "repetition loop is caught")
        assertTrue(ASRPostprocess.isRepetitionLoop("好的好的好的好的好的好的好的好的"), "phrase loop is caught")
        assertFalse(ASRPostprocess.isRepetitionLoop("今天天氣很好我們去公園散步然後吃飯"), "normal text is not a loop")

        val rate = ChunkPlanner.RATE
        assertEquals(listOf(0 until 20 * rate), ChunkPlanner.chunks(20 * rate), "short audio is one chunk")
        val longPlan = ChunkPlanner.chunks(40 * rate)
        assertTrue(
            longPlan.first().first == 0 && longPlan.last().last + 1 == 40 * rate &&
                longPlan.zip(longPlan.drop(1)).all { (a, b) -> a.last + 1 - b.first >= rate } &&
                longPlan.all { it.last - it.first + 1 <= 17 * rate },
            "long audio is covered with overlap",
        )
        assertTrue(
            ChunkPlanner.chunks(29 * rate + 3000).last().let { it.last - it.first + 1 } >= 2 * rate,
            "tiny tail is merged",
        )
        assertEquals("今天天氣很好我們去公園玩", TextStitcher.join(listOf("今天天氣很好我們去", "我們去公園玩")), "stitch drops duplicated overlap")
        assertEquals("你好世界", TextStitcher.join(listOf("你好", "世界")), "stitch keeps unrelated parts")
    }
}
