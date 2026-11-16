package com.aurink.core.store

import com.aurink.core.util.PlatformFiles
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Android model downloads (HuggingFace GGUF files) via HttpURLConnection -
 * no extra dependency. Runs on a daemon thread per download; ModelManager
 * owns status transitions and checksum/install.
 */
class AndroidModelDownloader : ModelManager.ModelDownloader {

    @Volatile private var cancelled = false

    override fun download(
        spec: ModelSpec,
        onProgress: (Double) -> Unit,
        onFinish: (tmpPath: String?, error: String?) -> Unit,
    ) {
        cancelled = false
        val tmp = "${PlatformFiles.tempDir()}/aurink-dl-${spec.id}.part"
        val t = Thread {
            val error = fetch(spec.url, tmp, spec.bytes, onProgress)
            if (error != null) PlatformFiles.delete(tmp)
            onFinish(if (error == null) tmp else null, error)
        }
        t.isDaemon = true
        t.name = "aurink-dl-${spec.id}"
        t.start()
    }

    override fun cancel(spec: ModelSpec) {
        cancelled = true
    }

    private fun fetch(url: String, tmp: String, expectedBytes: Long, onProgress: (Double) -> Unit): String? {
        return try {
            var current = url
            var conn: HttpURLConnection
            // follow redirects manually (HuggingFace resolve URLs redirect)
            var redirects = 0
            while (true) {
                conn = URL(current).openConnection() as HttpURLConnection
                conn.instanceFollowRedirects = false
                conn.connectTimeout = 30_000
                conn.readTimeout = 60_000
                when (conn.responseCode) {
                    in 200..299 -> break
                    HttpURLConnection.HTTP_MOVED_PERM, HttpURLConnection.HTTP_MOVED_TEMP,
                    HttpURLConnection.HTTP_SEE_OTHER, 307, 308 -> {
                        current = conn.getHeaderField("Location") ?: return "HTTP redirect without Location"
                        conn.disconnect()
                        if (++redirects > 8) return "HTTP 重新導向過多"
                    }
                    else -> {
                        val code = conn.responseCode
                        conn.disconnect()
                        return "HTTP $code"
                    }
                }
            }
            val total = conn.contentLengthLong.takeIf { it > 0 } ?: expectedBytes
            conn.inputStream.use { input ->
                File(tmp).outputStream().use { out ->
                    val buf = ByteArray(1 shl 20)
                    var read = 0L
                    while (true) {
                        if (cancelled) {
                            conn.disconnect()
                            return "已取消"
                        }
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        read += n
                        if (total > 0) onProgress((read.toDouble() / total).coerceIn(0.0, 1.0))
                    }
                }
            }
            conn.disconnect()
            null
        } catch (e: Exception) {
            e.message ?: e.toString()
        }
    }
}
