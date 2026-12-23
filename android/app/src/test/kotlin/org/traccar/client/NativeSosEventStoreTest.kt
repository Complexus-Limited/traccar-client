package org.traccar.client

import java.io.File
import java.nio.file.Files

object NativeSosEventStoreTest {
    @JvmStatic
    fun main(args: Array<String>) {
        testPendingEventSurvivesRestartUntilAcknowledged()
        testBurstDuplicatesAreSuppressedAcrossAcknowledgementAndRestart()
        testCorruptOutboxIsNotDiscarded()
        testFailedWriteDoesNotReturnAnEventForDelivery()
        println("All 4 native SOS event store tests passed")
    }

    private fun testPendingEventSurvivesRestartUntilAcknowledged() {
        val directory = Files.createTempDirectory("b10-sos-store").toFile()
        try {
            val file = File(directory, "events.txt")
            val firstStore = NativeSosEventStore(file)
            val event = firstStore.record(
                mac = "C3:00:00:9A:B1:A7",
                uuid = "00010203-0405-0607-0809-0A0B0C0D0E0F",
                rawData = "4c000215",
                timestamp = 1_800_000_000_000
            ) ?: throw AssertionError("Expected event to be persisted")

            val restartedStore = NativeSosEventStore(file)
            val pending = restartedStore.pending()
            assert(pending.size == 1, "Pending event was lost after store restart")
            assert(pending.single().id == event.id, "Persisted event ID changed")
            assert(pending.single().timestamp == event.timestamp, "Timestamp was not preserved")
            assert(pending.single().rawData == event.rawData, "Payload was not preserved")
            assert(restartedStore.acknowledge(event.id), "Persisted event was not acknowledged")
            assert(NativeSosEventStore(file).pending().isEmpty(), "Acknowledged event replayed")
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testBurstDuplicatesAreSuppressedAcrossAcknowledgementAndRestart() {
        val directory = Files.createTempDirectory("b10-sos-dedupe").toFile()
        try {
            val file = File(directory, "events.txt")
            val store = NativeSosEventStore(file)
            val event = store.record("C3:00:00:9A:B1:A7", "UUID", "frame", 100_000)
                ?: throw AssertionError("Expected the first SOS event")
            assert(store.acknowledge(event.id), "First event was not acknowledged")
            val afterRestart = NativeSosEventStore(file).record(
                "C3:00:00:9A:B1:A7",
                "UUID",
                "frame",
                129_999
            )
            assert(afterRestart == null, "Advertisement burst duplicate was persisted")
            assert(NativeSosEventStore(file).pending().isEmpty(), "Duplicate recreated a pending event")

            val laterEvent = NativeSosEventStore(file).record(
                "C3:00:00:9A:B1:A7",
                "UUID",
                "frame",
                220_000
            )
            assert(laterEvent != null, "A later SOS press was suppressed")
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testCorruptOutboxIsNotDiscarded() {
        val directory = Files.createTempDirectory("b10-sos-corrupt").toFile()
        try {
            val file = File(directory, "events.txt")
            file.writeText("invalid-record\n")
            val original = file.readText()
            try {
                NativeSosEventStore(file).pending()
                throw AssertionError("Corrupt outbox unexpectedly loaded")
            } catch (_: java.io.IOException) {
                assert(file.readText() == original, "Corrupt outbox was modified")
            }
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testFailedWriteDoesNotReturnAnEventForDelivery() {
        val directory = Files.createTempDirectory("b10-sos-failure").toFile()
        try {
            val parentFile = File(directory, "not-a-directory").apply { writeText("occupied") }
            try {
                NativeSosEventStore(File(parentFile, "events.txt"))
                    .record("C3:00:00:9A:B1:A7", "UUID", "frame", 100_000)
                throw AssertionError("Outbox write unexpectedly succeeded")
            } catch (_: java.io.IOException) {
                assert(parentFile.readText() == "occupied", "Failed write damaged existing data")
            }
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun assert(condition: Boolean, message: String) {
        if (!condition) throw AssertionError(message)
    }
}
