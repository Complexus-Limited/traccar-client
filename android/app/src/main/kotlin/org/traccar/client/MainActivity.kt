package org.traccar.client

import android.app.Activity
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // Set up the MethodChannel for B10 beacon registration sync
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "complexus/beacon_region")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "write" -> handleRegistrationWrite(call, result)
                "read" -> handleRegistrationRead(call, result)
                "clearRegistration" -> handleRegistrationClear(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun handleRegistrationWrite(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments as? Map<String, Any>
        
        if (arguments == null) {
            result.error("INVALID_ARGUMENTS", "Expected a Map with 'uuid' and 'mac' keys", null)
            return
        }

        val uuidStr: String? = arguments["uuid"] as? String
        val macStr: String? = arguments["mac"] as? String

        if (uuidStr.isNullOrBlank() || macStr.isNullOrBlank()) {
            result.error("MISSING_KEYS", "Both 'uuid' and 'mac' keys must be non-null strings", null)
            return
        }

        // Validate UUID format (standard UUID: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)
        val uuidPattern = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
        if (!uuidPattern.matches(uuidStr)) {
            result.error("INVALID_UUID", "UUID '$uuidStr' does not match standard UUID format", null)
            return
        }

        // Validate MAC address format (colon-separated, lowercase hex)
        val macPattern = Regex("^[0-9a-f]{2}(:[0-9a-f]{2}){5}$")
        if (!macPattern.matches(macStr)) {
            result.error("INVALID_MAC", "MAC '$macStr' does not match expected format (e.g., 00:11:22:33:44:55)", null)
            return
        }

        // Persist the registration to SharedPreferences for restoration
        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)
        
        val registrationJson = """{"uuid":"$uuidStr","mac":"$macStr"}"""
        
        try {
            prefs.edit()
                .putString("registered_beacon_uuid", uuidStr)
                .putString("registered_beacon_mac", macStr)
                .putString("registered_beacon_json", registrationJson)
                .apply()
            
            // Restore scanner state if debug build (no-op for release)
            BackgroundB10Scanner.restore(context.applicationContext, registrationJson)

            result.success(null) // Success - no return value needed
        } catch (e: Exception) {
            result.error("PERSISTENCE_FAILED", "Failed to persist beacon registration: ${e.message}", null)
        }
    }

    private fun handleRegistrationRead(call: MethodCall, result: MethodChannel.Result) {
        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)

        try {
            val registeredUuid = prefs.getString("registered_beacon_uuid", null)
            val registeredMac = prefs.getString("registered_beacon_mac", null)

            if (!registeredUuid.isNullOrEmpty() && !registeredMac.isNullOrEmpty()) {
                val registrationJson = """{"uuid":"${registeredUuid}","mac":"${registeredMac}"}"""
                result.success(registrationJson)
            } else {
                result.success(null) // No registered beacon exists
            }
        } catch (e: Exception) {
            result.error("READ_FAILED", "Failed to read registration: ${e.message}", null)
        }
    }

    private fun handleRegistrationClear(call: MethodCall, result: MethodChannel.Result) {
        val context = this.applicationContext
        val prefs = context.getSharedPreferences("beacon_region", Activity.MODE_PRIVATE)

        try {
            // Clear all registration data from SharedPreferences
            prefs.edit()
                .clear()
                .apply()

            // Note: BackgroundB10Scanner state is managed by static methods as it's a singleton object
            BackgroundB10Scanner.stop(context.applicationContext) // Stop scanning

            result.success(null) // Success - no return value needed
        } catch (e: Exception) {
            result.error("CLEAR_FAILED", "Failed to clear registration: ${e.message}", null)
        }
    }
}
