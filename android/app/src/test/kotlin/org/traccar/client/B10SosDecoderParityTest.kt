package org.traccar.client

object B10SosDecoderParityTest {
    private val manufacturerData = byteArrayOf(
        0x02, 0x15, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x0e, 0x0f,
        0x10, 0x11, 0xc5.toByte()
    )

    @JvmStatic
    fun main(args: Array<String>) {
        val tests = listOf(
            "verified iBeacon manufacturer vector" to ::testIBeaconVector,
            "INFO and ACC advertisements are not SOS" to ::testNonIBeaconAdvertisements,
            "registered UUID and MAC are both required" to ::testRegistrationMatch,
            "malformed manufacturer data is rejected" to ::testMalformedData
        )
        val failures = mutableListOf<String>()
        tests.forEach { (name, test) ->
            try {
                test()
                println("PASS: $name")
            } catch (error: AssertionError) {
                failures += "$name: ${error.message}"
                println("FAIL: $name: ${error.message}")
            }
        }
        if (failures.isNotEmpty()) {
            throw AssertionError("${failures.size} of ${tests.size} tests failed")
        }
        println("All ${tests.size} tests passed")
    }

    private fun testIBeaconVector() {
        val frame = B10SosDecoder.decodeManufacturerData(0x004c, manufacturerData)
            ?: throw AssertionError("Expected the verified iBeacon to decode")
        check(frame.uuid == "00010203-0405-0607-0809-0A0B0C0D0E0F", "Unexpected UUID ${frame.uuid}")
        check(frame.major == 0x0e0f, "Unexpected major ${frame.major}")
        check(frame.minor == 0x1011, "Unexpected minor ${frame.minor}")
        check(frame.txPower == -59, "Unexpected transmit power ${frame.txPower}")
    }

    private fun testNonIBeaconAdvertisements() {
        val infoFrame = byteArrayOf(0xa1.toByte(), 0x08, 0x64, 0x66, 0x55, 0x44)
        val accFrame = byteArrayOf(0xa1.toByte(), 0x03, 0x64, 0, 0, 0, 0)
        if (B10SosDecoder.decodeManufacturerData(0xffe1, infoFrame) != null) {
            throw AssertionError("INFO frame was treated as SOS")
        }
        if (B10SosDecoder.decodeManufacturerData(0xffe1, accFrame) != null) {
            throw AssertionError("ACC frame was treated as SOS")
        }
        if (B10SosDecoder.decodeManufacturerData(0x004c, infoFrame) != null) {
            throw AssertionError("Service-data payload was treated as iBeacon SOS")
        }
    }

    private fun testRegistrationMatch() {
        val frame = B10SosDecoder.decodeManufacturerData(0x004c, manufacturerData)
        if (!B10SosDecoder.matchesRegistration(
                frame,
                "c3:00:00:9a:b1:a7",
                "00010203-0405-0607-0809-0A0B0C0D0E0F",
                "C3:00:00:9A:B1:A7"
            )
        ) {
            throw AssertionError("Matching registered beacon was rejected")
        }
        if (B10SosDecoder.matchesRegistration(
                frame,
                "c3:00:00:9a:b1:a7",
                "00010203-0405-0607-0809-0A0B0C0D0E10",
                "C3:00:00:9A:B1:A7"
            )
        ) {
            throw AssertionError("Unregistered UUID was accepted")
        }
        if (B10SosDecoder.matchesRegistration(
                frame,
                "c3:00:00:9a:b1:a8",
                frame?.uuid,
                "C3:00:00:9A:B1:A7"
            )
        ) {
            throw AssertionError("Unregistered MAC was accepted")
        }
    }

    private fun testMalformedData() {
        if (B10SosDecoder.decodeManufacturerData(0x004c, manufacturerData.copyOf(22)) != null) {
            throw AssertionError("Truncated manufacturer data was accepted")
        }
        val notIBeacon = manufacturerData.copyOf().also { it[1] = 0x16 }
        if (B10SosDecoder.decodeManufacturerData(0x004c, notIBeacon) != null) {
            throw AssertionError("Non-iBeacon manufacturer data was accepted")
        }
    }

    private fun check(condition: Boolean, message: String) {
        if (!condition) throw AssertionError(message)
    }
}
