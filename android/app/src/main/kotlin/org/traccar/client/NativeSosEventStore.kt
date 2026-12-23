package org.traccar.client

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.charset.StandardCharsets
import java.net.URLDecoder
import java.net.URLEncoder

data class NativeSosEvent(
    val id: String,
    val timestamp: Long,
    val mac: String,
    val uuid: String,
    val rawData: String,
    val acknowledged: Boolean = false,
    val delivered: Boolean = false,
    val workerManaged: Boolean = true
)

class NativeSosEventStore(
    private val file: File,
    private val duplicateWindowMillis: Long = 45_000
) {
    fun record(mac: String, uuid: String, rawData: String, timestamp: Long): NativeSosEvent? =
        synchronized(lock) {
            val events = readEvents()
            val duplicate = events.lastOrNull {
                it.mac == mac && it.uuid == uuid &&
                    timestamp >= it.timestamp &&
                    timestamp - it.timestamp < duplicateWindowMillis
            }
            if (duplicate != null) return@synchronized null

            val event = NativeSosEvent(
                id = "$timestamp-$uuid",
                timestamp = timestamp,
                mac = mac,
                uuid = uuid,
                rawData = rawData
            )
            val retained = events.filter {
                !it.acknowledged || timestamp - it.timestamp < duplicateWindowMillis
            }
            writeEvents(retained + event)
            event
        }

    fun pending(): List<NativeSosEvent> = synchronized(lock) {
        readEvents().filterNot { it.acknowledged }
    }

    fun pendingDelivery(): List<NativeSosEvent> = synchronized(lock) {
        readEvents().filter { it.workerManaged && !it.delivered }
    }

    fun markDelivered(id: String): Boolean = synchronized(lock) {
        val events = readEvents()
        val index = events.indexOfFirst { it.id == id && !it.delivered }
        if (index < 0) return@synchronized false
        writeEvents(events.toMutableList().also {
            it[index] = it[index].copy(delivered = true)
        })
        true
    }

    fun acknowledge(id: String): Boolean = synchronized(lock) {
        val events = readEvents()
        val index = events.indexOfFirst { it.id == id && !it.acknowledged }
        if (index < 0) return@synchronized false
        writeEvents(events.toMutableList().also {
            it[index] = it[index].copy(acknowledged = true)
        })
        true
    }

    private fun readEvents(): List<NativeSosEvent> {
        if (!file.exists()) return emptyList()
        return file.readLines(StandardCharsets.UTF_8).filter(String::isNotEmpty).map { line ->
            val fields = line.split('|')
            if (fields.size !in 6..8) throw IOException("Invalid native SOS outbox record")
            NativeSosEvent(
                id = decode(fields[0]),
                timestamp = fields[1].toLong(),
                mac = decode(fields[2]),
                uuid = decode(fields[3]),
                rawData = decode(fields[4]),
                acknowledged = when (fields[5]) {
                    "0" -> false
                    "1" -> true
                    else -> throw IOException("Invalid native SOS acknowledgement state")
                },
                delivered = fields.getOrNull(6)?.let {
                    when (it) {
                        "0" -> false
                        "1" -> true
                        else -> throw IOException("Invalid native SOS delivery state")
                    }
                } ?: false,
                workerManaged = fields.getOrNull(7)?.let {
                    when (it) {
                        "0" -> false
                        "1" -> true
                        else -> throw IOException("Invalid native SOS worker state")
                    }
                } ?: false
            )
        }
    }

    private fun writeEvents(events: List<NativeSosEvent>) {
        val parent = file.parentFile ?: throw IOException("SOS outbox has no parent directory")
        if (!parent.exists() && !parent.mkdirs()) {
            throw IOException("Could not create SOS outbox directory")
        }
        val temporary = File(parent, "${file.name}.tmp")
        try {
            FileOutputStream(temporary).use { output ->
                val text = events.joinToString(separator = "", postfix = "") { event ->
                    "${encode(event.id)}|${event.timestamp}|${encode(event.mac)}|" +
                        "${encode(event.uuid)}|${encode(event.rawData)}|" +
                        "${if (event.acknowledged) 1 else 0}|" +
                        "${if (event.delivered) 1 else 0}|" +
                        "${if (event.workerManaged) 1 else 0}\n"
                }
                output.write(text.toByteArray(StandardCharsets.UTF_8))
                output.fd.sync()
            }
            if (!temporary.renameTo(file)) {
                throw IOException("Could not atomically replace SOS outbox")
            }
        } finally {
            temporary.delete()
        }
    }

    private fun encode(value: String): String =
        URLEncoder.encode(value, StandardCharsets.UTF_8.name())

    private fun decode(value: String): String =
        URLDecoder.decode(value, StandardCharsets.UTF_8.name())

    private companion object {
        val lock = Any()
    }
}
