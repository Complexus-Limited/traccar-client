package org.traccar.client

internal data class BeaconRegistration(
    val uuid: String,
    val mac: String
) {
    fun toJson(): String = """{"uuid":"$uuid","mac":"$mac"}"""

    fun toPreferenceValues(): Map<String, String> = mapOf(
        UUID_KEY to uuid,
        MAC_KEY to mac,
        JSON_KEY to toJson()
    )

    companion object {
        const val UUID_KEY = "registered_beacon_uuid"
        const val MAC_KEY = "registered_beacon_mac"
        const val JSON_KEY = "registered_beacon_json"

        private val MAC_PATTERN = Regex("^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$")

        fun create(uuid: String, mac: String): BeaconRegistration? {
            val normalizedMac = normalizeMac(mac) ?: return null
            return BeaconRegistration(uuid, normalizedMac)
        }

        fun read(readPreference: (String) -> String?): Map<String, String?> {
            val storedMac = readPreference(MAC_KEY)
            return mapOf(
                "uuid" to readPreference(UUID_KEY),
                "mac" to storedMac?.let { normalizeMac(it) ?: it }
            )
        }

        private fun normalizeMac(mac: String): String? =
            if (MAC_PATTERN.matches(mac)) mac.uppercase() else null
    }
}
