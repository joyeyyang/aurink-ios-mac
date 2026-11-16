package com.aurink.desktop

import com.aurink.core.link.LinkFraming
import com.aurink.core.link.LinkMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import java.net.ServerSocket

/**
 * The computer side of the phone link: the phone (Aurink iOS) connects over
 * Wi-Fi and pushes recognized takes; this acks them and types the text at the
 * cursor. Wire format is the Swift app's own protocol (see LinkProtocol.kt),
 * so an iPhone pairs with this server unchanged.
 *
 * TODO(pairing): the Swift server verifies the QR-code token before accepting
 * takes; that handshake is not ported yet. Until it is, the server only binds
 * when started and should stay on trusted Wi-Fi.
 */
class LinkServer(
    private val port: Int = DEFAULT_PORT,
    private val name: String = "Aurink Desktop",
    private val onText: (LinkMessage.Text) -> Unit,
) {
    private var server: ServerSocket? = null
    private val scope = CoroutineScope(Dispatchers.IO)

    fun start() {
        if (server != null) return
        val s = ServerSocket(port)
        server = s
        scope.launch {
            while (!s.isClosed) {
                val socket = try {
                    s.accept()
                } catch (e: Exception) {
                    break
                }
                launch { handle(socket) }
            }
        }
    }

    fun stop() {
        try {
            server?.close()
        } catch (_: Exception) {
        }
        server = null
    }

    private fun handle(socket: java.net.Socket) {
        try {
            socket.use { so ->
                val input = so.getInputStream()
                val output = so.getOutputStream()
                LinkFraming.encode(LinkMessage.Hello(name))?.let {
                    output.write(it)
                    output.flush()
                }
                val decoder = LinkFraming.Decoder()
                val buf = ByteArray(8192)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) return
                    if (n == 0) continue
                    for (msg in decoder.feed(buf.copyOf(n))) {
                        when (msg) {
                            is LinkMessage.Text -> {
                                LinkFraming.encode(LinkMessage.Ack(msg.text.id))?.let {
                                    output.write(it)
                                    output.flush()
                                }
                                onText(msg)
                            }
                            else -> Unit
                        }
                    }
                    if (decoder.failed) return
                }
            }
        } catch (_: Exception) {
        }
    }

    companion object {
        const val DEFAULT_PORT = 58750
    }
}
