package org.traccar.client

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var beaconChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        beaconChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "complexus/beacon_region"
        )
        pendingSosChannel = beaconChannel
        beaconChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "write" -> handleRegistrationWrite(call, result)
                "read" -> handleRegistrationRead(result)
                "clearRegistration" -> handleRegistrationClear(call, result)
                "restoreScan" -> {
                    result.success(BackgroundB10Scanner.restore(applicationContext))
                }
                "androidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                "peekPendingSOS" -> handlePendingSosRead(result)
                "acknowledgePendingSOS" -> handlePendingSosAcknowledge(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleRegistrationWrite(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments as? Map<*, *>
        if (arguments == null) {
            result.error("INVALID_ARGUMENTS", "Expected a Map with 'uuid' and 'mac' keys", null)
            return
        }

        val uuidStr = B10SosDecoder.normalizeUuid(arguments["uuid"] as? String)
        val macStr = B10SosDecoder.normalizeMac(arguments["mac"] as? String)
        if (uuidStr == null || macStr == null) {
            result.error("MISSING_KEYS", "Both 'uuid' and 'mac' keys must be non-null strings", null)
            return
        }

        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)
        try {
            val saved = prefs.edit()
                .putString("registered_beacon_uuid", uuidStr)
                .putString("registered_beacon_mac", macStr)
                .commit()
            if (!saved) throw IllegalStateException("Registration could not be saved")
            BackgroundB10Scanner.restore(context)
            result.success(null)
        } catch (e: Exception) {
            result.error("PERSISTENCE_FAILED", "Failed to persist beacon registration: ${e.message}", null)
        }
    }

    private fun handleRegistrationRead(result: MethodChannel.Result) {
        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)

        try {
            val registeredUuid = prefs.getString("registered_beacon_uuid", null)
            val registeredMac = prefs.getString("registered_beacon_mac", null)

            if (!registeredUuid.isNullOrEmpty() && !registeredMac.isNullOrEmpty()) {
                result.success(mapOf("uuid" to registeredUuid, "mac" to registeredMac))
            } else {
                result.success(null)
            }
        } catch (e: Exception) {
            result.error("READ_FAILED", "Failed to read registration: ${e.message}", null)
        }
    }

    private fun handleRegistrationClear(call: MethodCall, result: MethodChannel.Result) {
        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)

        try {
            val cleared = prefs.edit().clear().commit()
            if (!cleared) {
                throw IllegalStateException("Registration could not be cleared")
            }
            BackgroundB10Scanner.stop(context)
            result.success(null)
        } catch (e: Exception) {
            result.error("CLEAR_FAILED", "Failed to clear registration: ${e.message}", null)
        }
    }

    private fun handlePendingSosRead(result: MethodChannel.Result) {
        try {
            val events = NativeSosEventStore(
                File(filesDir, B10SosDeliveryWorker.OUTBOX_FILE)
            )
                .pending()
                .map { it.toChannelMap() }
            result.success(events)
        } catch (error: Exception) {
            result.error("SOS_OUTBOX_READ_FAILED", error.message, null)
        }
    }

    private fun handlePendingSosAcknowledge(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ARGUMENTS", "Expected a pending event id", null)
            return
        }
        try {
            val acknowledged = NativeSosEventStore(
                File(filesDir, B10SosDeliveryWorker.OUTBOX_FILE)
            )
                .acknowledge(id)
            result.success(acknowledged)
        } catch (error: Exception) {
            result.error("SOS_OUTBOX_ACK_FAILED", error.message, null)
        }
    }

    override fun onResume() {
        super.onResume()
        BackgroundB10Scanner.restore(applicationContext)
    }

    override fun onDestroy() {
        if (::beaconChannel.isInitialized && pendingSosChannel === beaconChannel) {
            pendingSosChannel = null
        }
        super.onDestroy()
    }

    private fun NativeSosEvent.toChannelMap(): Map<String, Any> = mapOf(
        "id" to id,
        "uuid" to uuid,
        "timestamp" to timestamp,
        "mac" to mac,
        "rawData" to rawData,
        "type" to "sos",
        "delivered" to delivered,
        "workerManaged" to workerManaged
    )

    companion object {
        @Volatile
        private var pendingSosChannel: MethodChannel? = null
        private val mainHandler = Handler(Looper.getMainLooper())

        fun notifyPendingSos(events: List<NativeSosEvent>) {
            notifySosEvents("sosDetected", events)
        }

        fun notifySosDelivered(event: NativeSosEvent) {
            notifySosEvents("sosDelivered", listOf(event))
        }

        private fun notifySosEvents(method: String, events: List<NativeSosEvent>) {
            if (events.isEmpty()) return
            mainHandler.post {
                val channel = pendingSosChannel ?: return@post
                events.forEach { event ->
                    try {
                        channel.invokeMethod(
                            method,
                            event.toChannelMap()
                        )
                    } catch (error: RuntimeException) {
                        Log.w("MainActivity", "SOS notification deferred until replay", error)
                    }
                }
            }
        }

        private fun NativeSosEvent.toChannelMap(): Map<String, Any> = mapOf(
            "id" to id,
            "uuid" to uuid,
            "timestamp" to timestamp,
            "mac" to mac,
            "rawData" to rawData,
            "type" to "sos",
            "delivered" to delivered,
            "workerManaged" to workerManaged
        )
    }
}
