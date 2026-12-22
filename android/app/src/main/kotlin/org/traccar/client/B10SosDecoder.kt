package org.traccar.client

object B10SosDecoder {
    private const val SOS_SERVICE_UUID_SHORT = "a5fd"
    private const val SOS_SERVICE_UUID_EXTENDED = "0000a5fd-0000-1000-8000-00805f9b34fb"

    data class B10SosFrame(
        val uuid: String,
        val major: Int,
        val minor: Int,
        val txPower: Int?
    )

    fun decode(serviceUuid: String?, serviceData: ByteArray): B10SosFrame? {
        // Make UUID optional - can be passed empty or null
        val uuidToUse = when {
            serviceUuid == null -> ""
            !serviceUuid.isNullOrBlank() -> parseShortUuid(serviceUuid) ?: ""
            else -> ""
        }

        if (serviceData.size !in 18..19) {
            return null
        }

        val shortUuid = uuidToUse.ifBlank { parseShortUuid("a5fd") }

        // Per Dart spec: UUID is FD A5 followed by serviceData bytes 0-13 (total 16 bytes)
        // Major and minor are at serviceData[14-17]
        
        // Build UUID: [0xfd, 0xa5] + serviceData[0..13] - treat all as unsigned
        val uuidBytes = byteArrayOf(0xfd.toByte(), 0xa5.toByte()) + 
            serviceData.copyOfRange(0, 14)

        if (uuidBytes.size != 16) {
            return null
        }

        // Convert bytes to uppercase hex string
        val hexChars = buildString(32) {
            for (b in uuidBytes) {
                append((b.toInt() and 0xFF).toString(16).uppercase().padStart(2, '0'))
            }
        }

        // Format: XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
        val uuidFormatted = "${hexChars.substring(0, 8)}-${hexChars.substring(8, 12)}-" +
            "${hexChars.substring(12, 16)}-${hexChars.substring(16, 20)}-" +
            "${hexChars.substring(20)}"

        // Major: big-endian at positions 14-15 of serviceData (treat as unsigned)
        val major = ((serviceData[14].toInt() and 0xFF) shl 8) or (serviceData[15].toInt() and 0xFF)

        // Minor: big-endian at positions 16-17 of serviceData (treat as unsigned)
        val minor = ((serviceData[16].toInt() and 0xFF) shl 8) or (serviceData[17].toInt() and 0xFF)

        // TX power: optional signed byte at position 18
        val txPower = if (serviceData.size == 19) {
            val rawUnsigned = serviceData[18].toInt() and 0xFF
            when {
                rawUnsigned > 127 -> rawUnsigned - 256
                else -> rawUnsigned
            }
        } else null

        return B10SosFrame(uuid = uuidFormatted, major = major, minor = minor, txPower = txPower)
    }

    private fun parseShortUuid(serviceUuid: String): String? {
        val normalized = serviceUuid
            .lowercase()
            .replace("-", "")
            .replace("[{}]".toRegex(), "")

        if (normalized == SOS_SERVICE_UUID_SHORT) {
            return SOS_SERVICE_UUID_SHORT
        }

        // Handle extended UUID format: 0000a5fd-0000-1000-8000-00805f9b34fb or with braces
        val expectedExtendedShortKey = SOS_SERVICE_UUID_EXTENDED.replace("-", "")
        if (normalized == expectedExtendedShortKey) {
            return "a5fd"
        }

        return null
    }
}

