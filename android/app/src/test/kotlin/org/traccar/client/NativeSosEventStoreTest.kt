package org.traccar.client

import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine

object NativeSosEventStoreTest {
    @JvmStatic
    fun main(args: Array<String>) {
        testPendingEventSurvivesRestartUntilAcknowledged()
        testBurstDuplicatesAreSuppressedAcrossAcknowledgementAndRestart()
        testOfflineDeliverySurvivesRestartAndRetriesOnce()
        testTimedOutDeliveryRemainsPending()
        testCancellationLeavesEventPending()
        testLegacyOutboxRemainsDartManaged()
        testCorruptOutboxIsNotDiscarded()
        testFailedWriteDoesNotReturnAnEventForDelivery()
        println("All 8 native SOS event store tests passed")
    }

    private fun testLegacyOutboxRemainsDartManaged() {
        val directory = Files.createTempDirectory("b10-sos-legacy").toFile()
        try {
            val file = File(directory, "events.txt")
            val store = NativeSosEventStore(file)
            store.record("C3:00:00:9A:B1:A7", "UUID", "frame", 100_000)
                ?: throw AssertionError("Expected the new worker-managed event")
            val fields = file.readText().trim().split('|')

            file.writeText(fields.take(6).joinToString("|") + "\n")
            val legacyStore = NativeSosEventStore(file)
            assert(
                !legacyStore.pending().single().workerManaged,
                "Legacy outbox event was treated as worker-managed"
            )
            assert(
                legacyStore.pendingDelivery().isEmpty(),
                "Legacy event was scheduled for a duplicate native upload"
            )

            file.writeText(fields.take(7).joinToString("|") + "\n")
            val transitionalStore = NativeSosEventStore(file)
            assert(
                !transitionalStore.pending().single().workerManaged,
                "Ambiguous seven-field event was treated as worker-managed"
            )
            assert(
                transitionalStore.pendingDelivery().isEmpty(),
                "Ambiguous event was scheduled before Flutter could reconcile it"
            )
            assert(transitionalStore.acknowledge(
                transitionalStore.pending().single().id
            ), "Legacy event was not acknowledged after import")
            assert(
                NativeSosEventStore(file).pendingDelivery().isEmpty(),
                "Rewritten legacy event became worker-managed"
            )
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testOfflineDeliverySurvivesRestartAndRetriesOnce() {
        val directory = Files.createTempDirectory("b10-sos-offline").toFile()
        try {
            val file = File(directory, "events.txt")
            val firstStore = NativeSosEventStore(file)
            val event = firstStore.record(
                "C3:00:00:9A:B1:A7",
                "UUID",
                "frame",
                100_000
            ) ?: throw AssertionError("Expected the SOS event to be persisted")
            assert(
                !runSuspend {
                    NativeSosOutboxDelivery.deliverPending(firstStore, send = { false })
                },
                "Offline delivery unexpectedly succeeded"
            )

            val restartedStore = NativeSosEventStore(file)
            assert(
                restartedStore.pendingDelivery().single().id == event.id,
                "Offline SOS was not retained across restart"
            )
            assert(
                restartedStore.pending().single().id == event.id,
                "Offline SOS was acknowledged before delivery"
            )
            assert(
                restartedStore.record(
                    "C3:00:00:9A:B1:A7",
                    "UUID",
                    "frame",
                    129_999
                ) == null,
                "Repeated SOS advertisement created another event"
            )
            var uploads = 0
            val notifications = mutableListOf<NativeSosEvent>()
            assert(
                runSuspend {
                    NativeSosOutboxDelivery.deliverPending(
                        restartedStore,
                        {
                        uploads++
                        true
                    },
                    notifications::add
                    )
                },
                "Retry after connectivity did not complete"
            )
            assert(uploads == 1, "Retry sent more than one upload")
            assert(notifications.single().delivered, "Delivery was not marked after acceptance")
            assert(
                NativeSosEventStore(file).pendingDelivery().isEmpty(),
                "Delivered SOS remained scheduled for upload"
            )
            assert(
                NativeSosEventStore(file).pending().single().delivered,
                "Delivered native event was not retained for Flutter import"
            )
            assert(
                runSuspend {
                    NativeSosOutboxDelivery.deliverPending(
                        NativeSosEventStore(file),
                        {
                            uploads++
                            true
                        }
                    )
                } && uploads == 1,
                "Already accepted SOS was uploaded again"
            )
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testTimedOutDeliveryRemainsPending() {
        val directory = Files.createTempDirectory("b10-sos-timeout").toFile()
        try {
            val file = File(directory, "events.txt")
            val store = NativeSosEventStore(file)
            val event = store.record("C3:00:00:9A:B1:A7", "UUID", "frame", 100_000)
                ?: throw AssertionError("Expected the SOS event to be persisted")
            assert(
                !runSuspend {
                    NativeSosOutboxDelivery.deliverPending(
                        store,
                        send = { throw java.io.IOException("simulated upload timeout") }
                    )
                },
                "Timed out upload unexpectedly succeeded"
            )
            val afterRestart = NativeSosEventStore(file)
            assert(
                afterRestart.pendingDelivery().single().id == event.id,
                "Timed out SOS was not retained for retry"
            )
            assert(
                afterRestart.pending().single().id == event.id,
                "Timed out SOS was acknowledged"
            )
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun testCancellationLeavesEventPending() {
        val directory = Files.createTempDirectory("b10-sos-cancelled").toFile()
        try {
            val file = File(directory, "events.txt")
            val store = NativeSosEventStore(file)
            val event = store.record("C3:00:00:9A:B1:A7", "UUID", "frame", 100_000)
                ?: throw AssertionError("Expected the SOS event to be persisted")
            try {
                runSuspend {
                    NativeSosOutboxDelivery.deliverPending(
                        store,
                        send = {
                            throw java.util.concurrent.CancellationException("worker stopped")
                        }
                    )
                }
                throw AssertionError("Worker cancellation was swallowed")
            } catch (_: java.util.concurrent.CancellationException) {
                assert(
                    NativeSosEventStore(file).pendingDelivery().single().id == event.id,
                    "Cancelled delivery removed the event from the outbox"
                )
            }
        } finally {
            directory.deleteRecursively()
        }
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
            val duringBurst = NativeSosEventStore(file).record(
                "C3:00:00:9A:B1:A7",
                "UUID",
                "frame",
                144_999
            )
            assert(duringBurst == null, "Advertisement burst duplicate was persisted")
            assert(NativeSosEventStore(file).pending().isEmpty(), "Duplicate recreated a pending event")

            val laterEvent = NativeSosEventStore(file).record(
                "C3:00:00:9A:B1:A7",
                "UUID",
                "frame",
                145_000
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

    private fun <T> runSuspend(block: suspend () -> T): T {
        val outcome = AtomicReference<Result<T>>()
        val completed = CountDownLatch(1)
        block.startCoroutine(
            object : Continuation<T> {
                override val context = EmptyCoroutineContext

                override fun resumeWith(result: Result<T>) {
                    outcome.set(result)
                    completed.countDown()
                }
            }
        )
        if (!completed.await(10, TimeUnit.SECONDS)) {
            throw AssertionError("Suspending test operation timed out")
        }
        return outcome.get().getOrThrow()
    }
}
