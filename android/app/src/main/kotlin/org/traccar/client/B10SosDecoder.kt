package org.traccar.client

object B10SosDecoder {
    private const val APPLE_COMPANY_ID = 0x004c
    private const val IBEACON_PREFIX_1 = 0x02
    private const val IBEACON_PREFIX_2 = 0x15

    data class B10SosFrame(
        val uuid: String,
        val major: Int,
        val minor: Int,
        val txPower: Int?
    )

    fun decodeManufacturerData(companyId: Int, data: ByteArray): B10SosFrame? {
        if (companyId != APPLE_COMPANY_ID || data.size != 23 ||
            data[0] != IBEACON_PREFIX_1.toByte() ||
            data[1] != IBEACON_PREFIX_2.toByte()
        ) {
            return null
        }

        val uuidHex = data.copyOfRange(2, 18).toHex()
        val uuid = "${uuidHex.substring(0, 8)}-${uuidHex.substring(8, 12)}-" +
            "${uuidHex.substring(12, 16)}-${uuidHex.substring(16, 20)}-" +
            uuidHex.substring(20)
        val major = unsignedShort(data, 18)
        val minor = unsignedShort(data, 20)
        val rawTxPower = data[22].toInt() and 0xff
        val txPower = if (rawTxPower > 127) rawTxPower - 256 else rawTxPower
        return B10SosFrame(uuid, major, minor, txPower)
    }

    fun normalizeMac(value: String?): String? {
        val candidate = value?.trim() ?: return null
        if (!candidate.matches(Regex(
                "^(?:[0-9A-Fa-f]{12}|(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2})$"
            ))
        ) {
            return null
        }
        val hex = candidate.replace(":", "").replace("-", "").uppercase()
        if (!hex.matches(Regex("[0-9A-F]{12}"))) return null
        return hex.chunked(2).joinToString(":")
    }

    fun matchesRegistration(
        frame: B10SosFrame?,
        advertisedMac: String?,
        registeredUuid: String?,
        registeredMac: String?
    ): Boolean {
        val expectedUuid = normalizeUuid(registeredUuid) ?: return false
        val expectedMac = normalizeMac(registeredMac) ?: return false
        return frame != null &&
            normalizeUuid(frame.uuid) == expectedUuid &&
            normalizeMac(advertisedMac) == expectedMac
    }

    fun normalizeUuid(value: String?): String? {
        val hex = value?.replace("-", "")?.trim()?.uppercase() ?: return null
        if (!hex.matches(Regex("[0-9A-F]{32}"))) return null
        return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-" +
            "${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}"
    }

    private fun unsignedShort(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)

    private fun ByteArray.toHex(): String = joinToString("") {
        (it.toInt() and 0xff).toString(16).uppercase().padStart(2, '0')
    }
}

