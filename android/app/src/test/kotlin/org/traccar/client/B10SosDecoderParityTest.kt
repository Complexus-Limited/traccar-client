package org.traccar.client

object B10SosDecoderParityTest {
    @JvmStatic
    fun main(args: Array<String>) {
        val tests = listOf(
            "Dart parity vector" to ::testDartParityVector,
            "invalid service UUID" to ::testInvalidServiceUuid,
            "invalid payload lengths" to ::testInvalidPayloadLengths,
            "18-byte payload without TX power" to ::testPayloadWithoutTxPower
        )
        val failures = mutableListOf<String>()

        tests.forEach { (name, test) ->
            try {
                test()
                println("PASS: $name")
            } catch (error: AssertionError) {
                failures.add("$name: ${error.message}")
                println("FAIL: $name: ${error.message}")
            }
        }

        if (failures.isNotEmpty()) {
            throw AssertionError("${failures.size} of ${tests.size} tests failed")
        }
        println("All ${tests.size} tests passed")
    }

    private fun testDartParityVector() {
        val payload = byteArrayOf(
            0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09,
            0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0xC5.toByte()
        )
        val frame = B10SosDecoder.decode("a5fd", payload)
            ?: throw AssertionError("Expected the decoder to return a frame")

        val mismatches = buildList {
            if (frame.uuid != "FDA50001-0203-0405-0607-08090A0B0C0D") {
                add("UUID expected FDA50001-0203-0405-0607-08090A0B0C0D but was ${frame.uuid}")
            }
            if (frame.major != 3599) {
                add("Major expected 3599 but was ${frame.major}")
            }
            if (frame.minor != 4113) {
                add("Minor expected 4113 but was ${frame.minor}")
            }
            if (frame.txPower != -59) {
                add("TX power expected -59 but was ${frame.txPower}")
            }
        }
        if (mismatches.isNotEmpty()) {
            throw AssertionError(mismatches.joinToString("; "))
        }
    }

    private fun testInvalidServiceUuid() {
        val payload = ByteArray(19)
        val frame = B10SosDecoder.decode("1234", payload)
        if (frame != null) {
            throw AssertionError("Expected an invalid service UUID to be rejected")
        }
    }

    private fun testInvalidPayloadLengths() {
        for (length in listOf(17, 20)) {
            val frame = B10SosDecoder.decode("a5fd", ByteArray(length))
            if (frame != null) {
                throw AssertionError("Expected payload length $length to be rejected")
            }
        }
    }

    private fun testPayloadWithoutTxPower() {
        val frame = B10SosDecoder.decode("a5fd", ByteArray(18))
            ?: throw AssertionError("Expected an 18-byte payload to decode")
        if (frame.txPower != null) {
            throw AssertionError("Expected TX power to be absent but was ${frame.txPower}")
        }
    }
}

