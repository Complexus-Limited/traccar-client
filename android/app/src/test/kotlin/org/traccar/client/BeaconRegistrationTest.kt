package org.traccar.client

object BeaconRegistrationTest {
    @JvmStatic
    fun main(args: Array<String>) {
        testUppercaseAndLowercaseMacWrites()
        testRegistrationRoundTripAfterRestart()
        testMissingRegistrationRead()
        println("All 3 beacon registration tests passed")
    }

    private fun testUppercaseAndLowercaseMacWrites() {
        val uppercase = BeaconRegistration.create(UUID, "AA:BB:CC:DD:EE:FF")
            ?: throw AssertionError("Expected uppercase MAC to be accepted")
        val lowercase = BeaconRegistration.create(UUID, "aa:bb:cc:dd:ee:ff")
            ?: throw AssertionError("Expected lowercase MAC to be accepted")

        if (uppercase != lowercase || lowercase.mac != "AA:BB:CC:DD:EE:FF") {
            throw AssertionError("MAC writes should preserve canonical uppercase identity")
        }
    }

    private fun testRegistrationRoundTripAfterRestart() {
        val preferences = mutableMapOf<String, String>()
        val registration = BeaconRegistration.create(UUID, "aa:bb:cc:dd:ee:ff")
            ?: throw AssertionError("Expected lowercase MAC to be accepted")
        preferences.putAll(registration.toPreferenceValues())

        val restored = BeaconRegistration.read { key -> preferences[key] }
        val expected = mapOf<String, String?>(
            "uuid" to UUID,
            "mac" to "AA:BB:CC:DD:EE:FF"
        )
        if (restored != expected) {
            throw AssertionError("Expected $expected after restart but was $restored")
        }
        val previouslyStoredLowercaseMac = mapOf(
            BeaconRegistration.UUID_KEY to UUID,
            BeaconRegistration.MAC_KEY to "aa:bb:cc:dd:ee:ff"
        )
        val restoredLegacy = BeaconRegistration.read { key -> previouslyStoredLowercaseMac[key] }
        if (restoredLegacy != expected) {
            throw AssertionError("Expected canonical MAC after restoring legacy value but was $restoredLegacy")
        }
        if (preferences[BeaconRegistration.JSON_KEY] !=
            """{"uuid":"$UUID","mac":"AA:BB:CC:DD:EE:FF"}"""
        ) {
            throw AssertionError("Expected persisted registration JSON to use canonical MAC")
        }
    }

    private fun testMissingRegistrationRead() {
        val restored = BeaconRegistration.read { null }
        val expected = mapOf<String, String?>("uuid" to null, "mac" to null)
        if (restored != expected) {
            throw AssertionError("Expected $expected for absent registration but was $restored")
        }
    }

    private const val UUID = "FDA50001-0203-0405-0607-08090A0B0C0D"
}
