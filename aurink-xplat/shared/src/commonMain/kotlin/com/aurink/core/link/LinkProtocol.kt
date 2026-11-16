package com.aurink.core.link

import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.random.Random

// Phone-as-mic link: the phone records and recognises on the device, then sends TEXT ONLY
// (plus candidate keywords) to the computer over the same Wi-Fi. No audio crosses the link.
//
// Ported from Shared/Link/LinkProtocol.swift. The JSON wire format matches
// Swift's synthesized enum Codable byte for byte: {"hello":{"name":...}},
// {"text":{"_0":{...}}}, {"ack":{"id":...}}, {"bye":{}} — so an iPhone running
// the Swift app pairs with a Windows/Linux box running this port.

/** What the QR code carries. The phone camera opens it as an aurink:// link. */
data class LinkPairing(
    val host: String,
    val port: Int,
    /** One-time pre-shared key, 32 hex chars. */
    val token: String,
    /** Computer name shown on the phone. */
    val name: String,
) {
    val url: String
        get() = "aurink://pair?h=${percentEncode(host)}&p=$port&t=$token&n=${percentEncode(name)}"

    companion object {
        fun parse(url: String): LinkPairing? {
            if (!url.startsWith("aurink://pair?") && url != "aurink://pair") return null
            val q = url.substringAfter('?', "")
            val items = q.split('&').mapNotNull {
                val k = it.substringBefore('=', "")
                val v = it.substringAfter('=', "")
                if (k.isEmpty()) null else percentDecode(k) to percentDecode(v)
            }.toMap()
            fun v(k: String): String? = items[k]
            val h = v("h")
            val ps = v("p")
            val p = ps?.toIntOrNull()
            val t = v("t")
            if (h.isNullOrEmpty() || p == null || p <= 0 || p > 65535) return null
            if (t == null || t.length != 32 || !t.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return null
            return LinkPairing(host = h, port = p, token = t, name = v("n") ?: "Mac")
        }

        fun makeToken(): String {
            val b = ByteArray(16)
            Random.Default.nextBytes(b)
            return b.joinToString("") { "%02x".format(it) }
        }

        private fun percentEncode(s: String): String =
            s.toByteArray(Charsets.UTF_8).joinToString("") { b ->
                val c = b.toInt() and 0xFF
                val ch = c.toChar()
                if (ch.isLetterOrDigit() || ch in "-._~") "$ch" else "%%%02X".format(c)
            }

        private fun percentDecode(s: String): String {
            val bytes = ArrayList<Byte>(s.length)
            var i = 0
            while (i < s.length) {
                if (s[i] == '%' && i + 2 <= s.length - 1) {
                    val hex = s.substring(i + 1, i + 3).toIntOrNull(16)
                    if (hex != null) {
                        bytes.add(hex.toByte())
                        i += 3
                        continue
                    }
                }
                for (b in s[i].toString().toByteArray(Charsets.UTF_8)) bytes.add(b)
                i += 1
            }
            return String(bytes.toByteArray(), Charsets.UTF_8)
        }
    }
}

/** A word the phone thinks it heard, with where and how sure. Candidates only: the polish step decides. */
@Serializable
data class LinkCandidate(
    val word: String,
    val start: Double,
    val end: Double,
    val score: Double,
)

@Serializable
data class LinkText(
    val id: String,
    val raw: String,
    val text: String,
    val candidates: List<LinkCandidate>,
    val duration: Double,
)

/** Link messages. JSON matches Swift's enum Codable layout (see file header). */
@Serializable(with = LinkMessageSerializer::class)
sealed interface LinkMessage {
    data class Hello(val name: String) : LinkMessage
    data class Text(val text: LinkText) : LinkMessage
    data class Ack(val id: String) : LinkMessage
    object Bye : LinkMessage
}

object LinkMessageSerializer : kotlinx.serialization.KSerializer<LinkMessage> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("LinkMessage")

    override fun serialize(encoder: Encoder, value: LinkMessage) {
        val je = encoder as? JsonEncoder ?: throw SerializationException("LinkMessage is JSON-only")
        val obj: JsonObject = when (value) {
            is LinkMessage.Hello -> buildJsonObject {
                put("hello", buildJsonObject { put("name", value.name) })
            }
            is LinkMessage.Text -> buildJsonObject {
                put("text", buildJsonObject { put("_0", je.json.encodeToJsonElement(LinkText.serializer(), value.text)) })
            }
            is LinkMessage.Ack -> buildJsonObject {
                put("ack", buildJsonObject { put("id", value.id) })
            }
            LinkMessage.Bye -> buildJsonObject { put("bye", buildJsonObject {}) }
        }
        je.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): LinkMessage {
        val jd = decoder as? JsonDecoder ?: throw SerializationException("LinkMessage is JSON-only")
        val obj = jd.decodeJsonElement() as? JsonObject ?: throw SerializationException("LinkMessage must be an object")
        return when {
            obj.containsKey("hello") -> {
                val inner = obj.getValue("hello") as JsonObject
                LinkMessage.Hello(inner.getValue("name").let { jd.json.decodeFromJsonElement(String.serializer(), it) })
            }
            obj.containsKey("text") -> {
                val inner = obj.getValue("text") as JsonObject
                LinkMessage.Text(jd.json.decodeFromJsonElement(LinkText.serializer(), inner.getValue("_0")))
            }
            obj.containsKey("ack") -> {
                val inner = obj.getValue("ack") as JsonObject
                LinkMessage.Ack(inner.getValue("id").let { jd.json.decodeFromJsonElement(String.serializer(), it) })
            }
            obj.containsKey("bye") -> LinkMessage.Bye
            else -> throw SerializationException("unknown LinkMessage: $obj")
        }
    }
}

/** Length-prefixed JSON frames: 4-byte big-endian length, then the JSON body. */
object LinkFraming {
    const val MAX_FRAME = 1 shl 20

    private val json = Json { ignoreUnknownKeys = true }

    fun encode(m: LinkMessage): ByteArray? {
        val body = json.encodeToString(LinkMessageSerializer, m).toByteArray(Charsets.UTF_8)
        if (body.size > MAX_FRAME) return null
        val out = ByteArray(4 + body.size)
        out[0] = (body.size shr 24).toByte()
        out[1] = (body.size shr 16).toByte()
        out[2] = (body.size shr 8).toByte()
        out[3] = body.size.toByte()
        body.copyInto(out, 4)
        return out
    }

    class Decoder {
        private var buffer = ByteArray(0)
        var failed = false
            private set

        /**
         * Feed received bytes; returns every complete message. After a bad
         * frame [failed] is true and the connection should be dropped.
         */
        fun feed(data: ByteArray): List<LinkMessage> {
            if (failed) return emptyList()
            buffer = buffer + data
            val out = ArrayList<LinkMessage>()
            while (buffer.size >= 4) {
                val len = (buffer[0].toInt() and 0xFF shl 24) or
                    (buffer[1].toInt() and 0xFF shl 16) or
                    (buffer[2].toInt() and 0xFF shl 8) or
                    (buffer[3].toInt() and 0xFF)
                if (len <= 0 || len > MAX_FRAME) {
                    failed = true
                    buffer = ByteArray(0)
                    return out
                }
                if (buffer.size < 4 + len) break
                val body = buffer.copyOfRange(4, 4 + len)
                buffer = buffer.copyOfRange(4 + len, buffer.size)
                val m = try {
                    json.decodeFromString(LinkMessageSerializer, String(body, Charsets.UTF_8))
                } catch (e: Exception) {
                    failed = true
                    buffer = ByteArray(0)
                    return out
                }
                out.add(m)
            }
            return out
        }
    }
}
