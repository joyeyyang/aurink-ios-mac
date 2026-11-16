package com.aurink.app.ime

import android.Manifest
import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.annotation.RequiresPermission

/**
 * 16 kHz mono PCM capture, the exact input whisper.cpp wants.
 * start() begins collecting; stop() returns the take as normalized floats.
 */
class AudioRecorder {

    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    private val chunks = ArrayList<ShortArray>()

    @SuppressLint("MissingPermission")
    @RequiresPermission(Manifest.permission.RECORD_AUDIO)
    fun start() {
        stop()
        val minBuf = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val r = AudioRecord(
            MediaRecorder.AudioSource.MIC,
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minBuf, SAMPLE_RATE),
        )
        check(r.state == AudioRecord.STATE_INITIALIZED) { "AudioRecord init failed" }
        synchronized(chunks) { chunks.clear() }
        record = r
        running = true
        r.startRecording()
        thread = Thread {
            val buf = ShortArray(SAMPLE_RATE / 10)
            while (running) {
                val n = r.read(buf, 0, buf.size)
                if (n > 0) {
                    val copy = buf.copyOf(n)
                    synchronized(chunks) { chunks.add(copy) }
                }
            }
        }.also { it.name = "aurink-mic"; it.start() }
    }

    /** Stops capturing and returns the take; null when nothing was captured. */
    fun stop(): FloatArray? {
        running = false
        thread?.join(1000)
        thread = null
        record?.stop()
        record?.release()
        record = null
        val all: ShortArray = synchronized(chunks) {
            val total = chunks.sumOf { it.size }
            val out = ShortArray(total)
            var pos = 0
            for (c in chunks) {
                c.copyInto(out, pos)
                pos += c.size
            }
            chunks.clear()
            out
        }
        if (all.isEmpty()) return null
        return FloatArray(all.size) { all[it] / 32768.0f }
    }

    companion object {
        const val SAMPLE_RATE = 16000
    }
}
