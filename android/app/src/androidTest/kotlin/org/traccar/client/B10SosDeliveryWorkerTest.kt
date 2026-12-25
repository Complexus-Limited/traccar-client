package org.traccar.client

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.Configuration
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.BackoffPolicy
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.WorkManagerTestInitHelper
import java.io.File
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class B10SosDeliveryWorkerTest {
    private lateinit var context: Context
    private lateinit var workManager: WorkManager
    private lateinit var testDriver: androidx.work.testing.TestDriver
    private lateinit var store: NativeSosEventStore
    private var uploadAttempts = 0
    private var uploaderCreations = 0

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        grantLocationPermissions()
        initializeTestWorkManager()
        workManager.cancelUniqueWork(B10SosDeliveryWorker.UNIQUE_WORK).result.get()

        store = NativeSosEventStore(File(context.filesDir, B10SosDeliveryWorker.OUTBOX_FILE))
        File(context.filesDir, B10SosDeliveryWorker.OUTBOX_FILE).delete()
        store.record(
            mac = "C3:00:00:9A:B1:A7",
            uuid = "00010203-0405-0607-0809-0A0B0C0D0E0F",
            rawData = "021500010203",
            timestamp = System.currentTimeMillis()
        ) ?: error("Could not persist the fixture SOS event")

        uploadAttempts = 0
        uploaderCreations = 0
        B10SosDeliveryRuntime.uploaderFactory = {
            uploaderCreations++
            B10SosUploader {
                uploadAttempts++
                uploadAttempts > 1
            }
        }
    }

    @After
    fun tearDown() {
        B10SosDeliveryRuntime.uploaderFactory = {
            sharedTracker()?.let { tracker ->
                B10SosUploader { tracker.requestPosition("sos") }
            }
        }
        workManager.cancelUniqueWork(B10SosDeliveryWorker.UNIQUE_WORK).result.get()
        File(context.filesDir, B10SosDeliveryWorker.OUTBOX_FILE).delete()
    }

    @Test
    fun networkConstraintRetryAndRecreationDeliverOnceWithoutFlutterActivity() {
        val request = B10SosDeliveryWorker.createRequest()
        assertEquals(NetworkType.CONNECTED, request.workSpec.constraints.requiredNetworkType)
        assertEquals(BackoffPolicy.EXPONENTIAL, request.workSpec.backoffPolicy)
        assertEquals(TimeUnit.SECONDS.toMillis(10), request.workSpec.backoffDelayDuration)
        assertTrue(request.workSpec.expedited)
        assertEquals(
            androidx.work.OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST,
            request.workSpec.outOfQuotaPolicy
        )

        workManager.enqueueUniqueWork(
            B10SosDeliveryWorker.UNIQUE_WORK,
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            request
        ).result.get()
        var info = uniqueWorkInfo()
        assertEquals(WorkInfo.State.ENQUEUED, info.state)
        assertEquals(0, uploadAttempts)
        assertEquals(1, store.pendingDelivery().size)
        assertEquals(1, store.pending().size)

        testDriver.setAllConstraintsMet(info.id)
        awaitCondition("first worker attempt") { uploadAttempts == 1 }
        awaitCondition("retry scheduling") {
            uniqueWorkInfo().state == WorkInfo.State.ENQUEUED
        }

        info = uniqueWorkInfo()
        assertEquals(1, uploadAttempts)
        assertEquals(1, info.runAttemptCount)
        assertEquals(1, store.pendingDelivery().size)
        assertEquals(1, store.pending().size)

        testDriver.setInitialDelayMet(info.id)
        testDriver.setAllConstraintsMet(info.id)
        awaitCondition("successful retry") {
            uniqueWorkInfo().state == WorkInfo.State.SUCCEEDED
        }
        assertEquals(2, uploadAttempts)
        assertTrue("Worker should have been recreated for retry", uploaderCreations >= 2)
        assertTrue(store.pendingDelivery().isEmpty())
        assertEquals(1, store.pending().size)
        assertTrue(store.pending().single().delivered)
        assertTrue(store.pending().single().workerManaged)

        B10SosDeliveryWorker.enqueue(context)
        val followup = uniqueWorkInfo()
        testDriver.setAllConstraintsMet(followup.id)
        awaitCondition("duplicate no-op work") {
            workManager.getWorkInfosForUniqueWork(B10SosDeliveryWorker.UNIQUE_WORK)
                .get().count { it.state == WorkInfo.State.SUCCEEDED } >= 2
        }
        assertEquals("Delivered event must not upload again", 2, uploadAttempts)
    }

    private fun uniqueWorkInfo(): WorkInfo {
        val workInfos = workManager
            .getWorkInfosForUniqueWork(B10SosDeliveryWorker.UNIQUE_WORK)
            .get()
        return workInfos.firstOrNull { !it.state.isFinished } ?: workInfos.last()
    }

    private fun initializeTestWorkManager() {
        WorkManagerTestInitHelper.initializeTestWorkManager(
            context,
            Configuration.Builder()
                .setExecutor(SynchronousExecutor())
                .setTaskExecutor(SynchronousExecutor())
                .build()
        )
        workManager = WorkManager.getInstance(context)
        testDriver = checkNotNull(WorkManagerTestInitHelper.getTestDriver(context))
    }

    private fun awaitCondition(description: String, condition: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(15)
        while (System.nanoTime() < deadline) {
            if (condition()) return
            Thread.sleep(25)
        }
        assertTrue("Timed out waiting for $description", condition())
    }

    private fun grantLocationPermissions() {
        val uiAutomation = InstrumentationRegistry.getInstrumentation().uiAutomation
        uiAutomation.grantRuntimePermission(
            context.packageName,
            Manifest.permission.ACCESS_FINE_LOCATION
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            uiAutomation.grantRuntimePermission(
                context.packageName,
                Manifest.permission.ACCESS_BACKGROUND_LOCATION
            )
        }
    }
}
