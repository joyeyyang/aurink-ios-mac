package com.aurink.core.store

import com.aurink.core.util.PlatformFiles
import java.io.File
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse

/**
 * Desktop model downloads (HuggingFace GGUF files) via java.net.http.
 * Runs on a daemon thread per download; ModelManager owns status transitions
 * and checksum/install.
 */
class DesktopModelDownloader : ModelManager.ModelDownloader {

    private val client: HttpClient = HttpClient.newBuilder()
        .followRedirects(HttpClient.Redirect.NORMAL)
        .build()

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

    /** Streams the body to [tmp]; returns null on success or the error text. */
    private fun fetch(url: String, tmp: String, expectedBytes: Long, onProgress: (Double) -> Unit): String? {
        return try {
            val response = client.send(
                HttpRequest.newBuilder(URI.create(url)).GET().build(),
                HttpResponse.BodyHandlers.ofInputStream(),
            )
            if (response.statusCode() !in 200..299) return "HTTP ${response.statusCode()}"
            val total = response.headers().firstValueAsLong("Content-Length").orElse(expectedBytes)
            response.body().use { input ->
                File(tmp).outputStream().use { out ->
                    val buf = ByteArray(1 shl 20)
                    var read = 0L
                    while (true) {
                        if (cancelled) return "已取消"
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        read += n
                        if (total > 0) onProgress((read.toDouble() / total).coerceIn(0.0, 1.0))
                    }
                }
            }
            null
        } catch (e: Exception) {
            e.message ?: e.toString()
        }
    }
}
