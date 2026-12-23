package org.traccar.client

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.traccar.client.sharedTracker

internal fun interface B10SosUploader {
    suspend fun upload(): Boolean
}

internal object B10SosDeliveryRuntime {
    @Volatile
    var uploaderFactory: suspend () -> B10SosUploader? = {
        sharedTracker()?.let { tracker ->
            B10SosUploader { tracker.requestPosition("sos") }
        }
    }
}

class B10SosDeliveryWorker(
    context: Context,
    parameters: WorkerParameters
) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val store = NativeSosEventStore(File(applicationContext.filesDir, OUTBOX_FILE))
        return try {
            if (store.pendingDelivery().isEmpty()) return Result.success()
            if (!hasLocationPermissions(applicationContext)) {
                Log.w(TAG, "Location permissions unavailable; retaining SOS events for retry")
                return Result.retry()
            }
            val uploader = withContext(Dispatchers.IO) {
                B10SosDeliveryRuntime.uploaderFactory()
            } ?: return Result.retry()

            val accepted = NativeSosOutboxDelivery.deliverPending(
                store = store,
                send = {
                    withTimeoutOrNull(DELIVERY_TIMEOUT_MILLIS) {
                        uploader.upload()
                    } ?: false
                },
                onDelivered = MainActivity::notifySosDelivered
            )
            if (accepted) Result.success() else Result.retry()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            Log.w(TAG, "SOS upload failed; retaining events for retry", error)
            Result.retry()
        }
    }

    private fun hasLocationPermissions(context: Context): Boolean {
        fun granted(permission: String) =
            context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION)) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            !granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        ) {
            return false
        }
        return true
    }

    companion object {
        const val OUTBOX_FILE = "b10_sos_events.txt"
        private const val TAG = "B10SosDeliveryWorker"
        internal const val UNIQUE_WORK = "b10_sos_delivery"
        private const val DELIVERY_TIMEOUT_MILLIS = 60_000L

        fun enqueue(context: Context) {
            val request = createRequest()
            try {
                WorkManager.getInstance(context.applicationContext).enqueueUniqueWork(
                    UNIQUE_WORK,
                    ExistingWorkPolicy.APPEND_OR_REPLACE,
                    request
                )
            } catch (error: IllegalStateException) {
                Log.w(TAG, "WorkManager unavailable; SOS remains in the durable outbox", error)
            }
        }

        internal fun createRequest() =
            OneTimeWorkRequestBuilder<B10SosDeliveryWorker>()
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build()
                )
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 10, TimeUnit.SECONDS)
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .build()
    }
}
