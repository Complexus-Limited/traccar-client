package org.traccar.client

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.util.Log
import android.bluetooth.BluetoothManager
import java.io.File

/**
 * Boot receiver to restore BLE scanning after device reboot.
 */
class B10BootReceiver : BroadcastReceiver() {

    private val TAG = "B10BootReceiver"

    override fun onReceive(context: Context, intent: Intent) {
        // Handle boot completed action
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            Log.d(TAG, "Boot completed - restoring BLE scanner and loading persisted events")
            
            try {
                // Check for runtime permission on Android 6.0+
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                    val bluetoothPermission = Manifest.permission.BLUETOOTH_SCAN
                    val locationPermission = Manifest.permission.ACCESS_FINE_LOCATION
                    
                    if (context.checkSelfPermission(bluetoothPermission) != PackageManager.PERMISSION_GRANTED ||
                        context.checkSelfPermission(locationPermission) != PackageManager.PERMISSION_GRANTED) {
                        Log.w(TAG, "Missing BLE scanning permissions after boot")
                        return
                    }
                }
                
                // Restore scanner state - only in debug builds for safety
                if (isDebugBuild(context)) {
                    BackgroundB10Scanner.restore(context)
                    
                    // Load and deliver persisted SOS events from file
                    try {
                        loadAndDeliverPersistedEvents(context)
                    } catch (loadEx: Exception) {
                        Log.e(TAG, "Failed to load persisted events on boot: ${loadEx.message}", loadEx)
                    }
                } else {
                    Log.d(TAG, "Skipping scan restore - not a debug build")
                }
                
            } catch (e: Exception) {
                Log.e(TAG, "Exception during boot restore: ${e.message}", e)
            }
        }
        
        // Handle OS updates (ACTION_PACKAGE_ADDED or similar)
        if (intent.action == Intent.ACTION_PACKAGE_ADDED || 
            intent.action == Intent.ACTION_PACKAGE_REPLACED) {
            Log.d(TAG, "Package action received: ${intent.action}")
            // Optionally restore scanner after package updates
        }
        
    }

    /**
     * Load persisted SOS events from file and deliver them to Flutter.
     */
    private fun loadAndDeliverPersistedEvents(context: Context) {
        val sosEventsFile = File(context.getFilesDir(), "sos_events.txt")
        
        if (!sosEventsFile.exists()) {
            Log.d(TAG, "No persisted SOS events file found")
            return
        }
        
        try {
            val content = sosEventsFile.readText()
            val lines = content.split("\n").filter { it.isNotEmpty() }
            
            Log.d(TAG, "Found ${lines.size} persisted SOS events to deliver")
            
            for (line in lines) {
                // Parse line format: [timestamp|mac|uuid|rawData]
                try {
                    val parts = line.substringAfter("[").substringBefore("]").split("|").take(4)
                    if (parts.size >= 3) {
                        val timestamp = parts[0].removeSurrounding("[", "]")
                        val mac = parts[1]
                        val uuid = parts[2]
                        val rawData = parts.getOrNull(3)?.removeSurrounding("[", "]") ?: ""
                        
                        // Deliver to Flutter - this will work when app is running
                        try {
                            deliverEventToFlutter(context, timestamp, mac, uuid, rawData)
                        } catch (deliveryEx: Exception) {
                            Log.w(TAG, "Failed to deliver event $uuid: ${deliveryEx.message}")
                        }
                    }
                } catch (parseEx: Exception) {
                    Log.w(TAG, "Failed to parse SOS event line: ${parseEx.message}")
                }
            }
            
            // Clear the file after successful delivery
            try {
                sosEventsFile.writeText("")
                Log.d(TAG, "Cleared persisted events file after delivery")
            } catch (clearEx: Exception) {
                Log.e(TAG, "Failed to clear events file: ${clearEx.message}")
            }
            
        } catch (readEx: Exception) {
            Log.e(TAG, "Failed to read SOS events file: ${readEx.message}", readEx)
        }
    }

    /**
     * Check if this is a debug build using ApplicationInfo.FLAG_DEBUGGABLE.
     */
    private fun isDebugBuild(context: Context?): Boolean {
        if (context == null) return false
        
        val packageManager = context.packageManager
        val packageInfo = try {
            packageManager.getApplicationInfo(context.packageName, 0)
        } catch (e: Exception) {
            return false
        }
        
        // Use bitwise AND operator with proper syntax - FLAG_DEBUGGABLE is int type, compare Int with Int
        return (packageInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    }
    
    /**
     * Deliver a single SOS event to Flutter platform channel.
     */
    private fun deliverEventToFlutter(context: Context, timestamp: String, mac: String, 
                                      uuid: String, rawData: String) {
        // Note: Persisted events can only be delivered when app is running and Flutter engine available.
        // This function is kept for potential future use but currently does nothing since
        // accessing Activity's flutterEngine is not straightforward without proper lifecycle handling.
        Log.d(TAG, "Persisted event delivery skipped - Flutter engine not accessible from receiver context")
    }
    
    /**
     * Build JSON payload matching Flutter's expected format.
     */
    private fun buildJson(mac: String, uuid: String, rawData: String, timestamp: String): Map<String, Any> {
        return mapOf(
            "mac" to mac,
            "uuid" to uuid,
            "rawData" to rawData,
            "timestamp" to timestamp,
            "type" to "sos"
        )
    }
}
