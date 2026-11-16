package com.aurink.desktop

import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem

/**
 * 16 kHz mono PCM capture via javax.sound, the exact input whisper.cpp wants.
 * start() begins collecting; stop() returns the take as normalized floats.
 */
class DesktopRecorder {

    private val format = AudioFormat(SAMPLE_RATE.toFloat(), 16, 1, true, false)
    private var line: javax.sound.sampled.TargetDataLine? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    private val chunks = ArrayList<ShortArray>()

    val available: Boolean
        get() = try {
            AudioSystem.getLine(javax.sound.sampled.DataLine.Info(javax.sound.sampled.TargetDataLine::class.java, format))
            true
        } catch (e: Exception) {
            false
        }

    fun start() {
        stop()
        val l = AudioSystem.getTargetDataLine(format)
        l.open(format, SAMPLE_RATE)
        synchronized(chunks) { chunks.clear() }
        line = l
        running = true
        l.start()
        thread = Thread {
            val buf = ByteArray(SAMPLE_RATE / 5)
            while (running) {
                val n = l.read(buf, 0, buf.size)
                if (n > 0) {
                    val shorts = ShortArray(n / 2)
                    for (i in shorts.indices) {
                        shorts[i] = ((buf[i * 2 + 1].toInt() shl 8) or (buf[i * 2].toInt() and 0xFF)).toShort()
                    }
                    synchronized(chunks) { chunks.add(shorts) }
                }
            }
        }.also { it.isDaemon = true; it.name = "aurink-mic"; it.start() }
    }

    /** Stops capturing and returns the take; null when nothing was captured. */
    fun stop(): FloatArray? {
        running = false
        thread?.join(1000)
        thread = null
        line?.stop()
        line?.close()
        line = null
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
