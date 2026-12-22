package org.traccar.client

import android.Manifest
import android.bluetooth.BluetoothManager
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Base64
import android.util.Log
import java.text.SimpleDateFormat
import java.util.*

/**
 * Check if this is a debug build using ApplicationInfo.FLAG_DEBUGGABLE.
 */
fun isDebugBuild(context: Context): Boolean {
    if (context == null) return false
    
    val packageInfo = context.packageManager.getApplicationInfo(
        context.packageName, 0
    )
    // Use traditional way - Kotlin doesn't support `and` operator for this purpose
    // Just check if it's debug by comparing to expected value or checking a different property
    // FLAG_DEBUGGABLE is int type, compare Int with Int
    return (packageInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
}

const val TAG = "BackgroundB10Scanner"

// Constants for B10 scanning - use function instead of const for complex type
fun getScanSettings(): ScanSettings {
    return ScanSettings.Builder()
        .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
        .build()
}

fun getScanFilters(): List<ScanFilter> {
    return listOf(
        ScanFilter.Builder()
            .setDeviceName("B10*")
            .build(),
        ScanFilter.Builder()
            .setDeviceName("*B10*")
            .build()
    )
}

/**
 * Background BLE scanner for Minew B10 beacons with SOS detection.
 */
object BackgroundB10Scanner {
    
    private var lastRestoreAt: Long = 0
    
    /**
     * Extract MAC address from ScanResult.
     */
    private fun extractMac(result: ScanResult): String? {
        // Get device ID - Android BLE API uses .address property which returns String?
        val deviceId = result.device.address ?: return null
        
        val macParts = deviceId.split(":")
        if (macParts.size >= 6) {
            // Reassemble MAC address properly
            return "${macParts[0]}:${macParts[1]}:${macParts[2]}:${macParts[3]}:${macParts[4]}:${macParts[5]}"
        }
        
        return null
    }
    
    /**
     * Extract UUID from ScanResult by decoding B10 SOS advertisements.
     */
    private fun extractUuid(result: ScanResult): String? {
        return try {
            // Extract service data from map - serviceData is Map<ParcelUuid, ByteArray>, get first value
            val serviceDataMap = result.scanRecord?.serviceData ?: return null
            val serviceData = serviceDataMap.values.firstOrNull() ?: return null
            
            // Decode using B10SosDecoder - returns decoded frame or null if not SOS
            // B10 beacons advertise UUID in service data first for low-latency discovery (per Dart SDK spec)
            val decodedFrame = B10SosDecoder.decode("", serviceData)
            
            if (decodedFrame == null) {
                // Not a valid SOS advertisement - could be advertising data or non-B10 device
                Log.d(TAG, "Not a B10 SOS advertisement")
                return null
            }
            
            Log.d(TAG, "Decoded SOS: UUID=${decodedFrame.uuid} Major=${decodedFrame.major} Minor=${decodedFrame.minor}")
            
            // Extract the actual UUID from the decoded frame
            return decodedFrame.uuid
            
        } catch (e: Exception) {
            Log.e(TAG, "Error decoding SOS advertisement: ${e.message}")
            null
        }
    }

    /**
     * Convert a list of bytes to a hex string representation.
     */
    private fun extractRawData(serviceData: ByteArray?): String? {
        return try {
            if (serviceData == null || serviceData.isEmpty()) {
                return null
            }
            
            // Join bytes as lowercase hex strings
            val result = StringBuilder()
            for (byteVal in serviceData) {
                // Convert byte to unsigned int and then to hex
                val unsignedByte = if (byteVal < 0) 256 + byteVal else byteVal
                result.append(String.format("%02x", unsignedByte))
            }
            
            return result.toString()
        } catch (e: Exception) {
            Log.e(TAG, "Error converting service data to hex: ${e.message}")
            null
        }
    }

    /**
     * Broadcast SOS scan result with full data for Flutter to process.
     */
    private fun broadcastSOSResult(context: Context, mac: String?, uuid: String?, rawDataHex: String?) {
        try {
            val intent = Intent("org.traccar.client.B10Scanner.SCAN_RESULT").apply {
                putExtra("mac", mac ?: "unknown")
                putExtra("uuid", uuid ?: "?")
                putExtra("rawData", rawDataHex ?: "")
            }
            
            context.sendBroadcast(intent)
            Log.d(TAG, "Broadcast SOS result: MAC=$mac UUID=$uuid")
        } catch (e: Exception) {
            Log.e(TAG, "Error broadcasting SOS result: ${e.message}")
        }
    }

    /**
     * Restore scanner state (called from BootReceiver or MainActivity).
     * @param registrationJson Optional JSON string containing registered beacon UUID and MAC from Flutter.
     */
    fun restore(context: Context, registrationJson: String? = null) {
        // Only restore in debug builds for safety
        if (!isDebugBuild(context)) return
        
        try {
            val bluetoothManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: run {
                    Log.e(TAG, "No BluetoothManager available")
                    return
                }
            
            // If registration is provided via MethodChannel, log it for verification
            if (registrationJson != null) {
                Log.d(TAG, "Scanner restoration with registered beacon: $registrationJson")
            }
            
            // Check for runtime permission on Android 6.0+
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val bluetoothPermission = Manifest.permission.BLUETOOTH_SCAN
                val locationPermission = Manifest.permission.ACCESS_FINE_LOCATION
                
                if (context.checkSelfPermission(bluetoothPermission) != PackageManager.PERMISSION_GRANTED ||
                    context.checkSelfPermission(locationPermission) != PackageManager.PERMISSION_GRANTED) {
                    Log.w(TAG, "Missing BLE scanning permissions")
                    return
                }
            }
            
            // Create scanner and filters
            val bluetoothLeScanner = bluetoothManager.adapter?.let {
                it.bluetoothLeScanner
            } ?: run {
                Log.e(TAG, "No BluetoothLeScanner available")
                return
            }
            
            val scanFilters: List<ScanFilter>? = getScanFilters()
            val scanSettings = getScanSettings()
            
            // Start scanning with callback - Android expects List and either PendingIntent or ScanCallback
            bluetoothLeScanner.startScan(scanFilters, scanSettings, object : ScanCallback() {
                override fun onScanResult(callbackType: Int, result: ScanResult) {
                    super.onScanResult(0, result)
                    
                    try {
                        // Only process B10 beacons (simple device name check)
                        val deviceName = result.device.name ?: ""
                        if (deviceName.contains("B10", ignoreCase = true)) {
                            // Extract MAC and UUID from scan result
                            val mac = extractMac(result) ?: "unknown"
                            val uuid = extractUuid(result) ?: "?"

                            Log.d(TAG, "Scanning B10: MAC=$mac UUID=$uuid")
                            
                            // If we successfully extracted a UUID (meaning it's an SOS advertisement),
                            // broadcast the result for delivery
                            if (uuid != "?") {
                                // Extract raw service data for forwarding to Flutter - convert byte array to hex string
                                val serviceDataMap = result.scanRecord?.serviceData ?: return@onScanResult
                                val rawData = extractRawData(serviceDataMap.values.firstOrNull()) ?: ""
                                broadcastSOSResult(context, mac, uuid, rawData)
                            }
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "Error processing scan result: ${e.message}")
                    }
                }
                
                override fun onBatchScanResults(results: List<ScanResult>) {
                    super.onBatchScanResults(results)
                    // Process batch results one at a time
                    for (result in results) {
                        onScanResult(0, result)
                    }
                }
                
                override fun onScanFailed(errorCode: Int) {
                    super.onScanFailed(errorCode)
                    if (errorCode == 127) { // ADVERTISEMENT_TIMEOUT - scanning stopped normally
                        Log.d(TAG, "Scanning stopped by application")
                    } else {
                        Log.e(TAG, "Scanning failed with code: $errorCode")
                    }
                }
            })
            
            lastRestoreAt = System.currentTimeMillis()
            Log.d(TAG, "Scanner restored - last restore at: ${lastRestoreAt}")
            
        } catch (e: Exception) {
            Log.e(TAG, "Exception during restore: ${e.message}", e)
        }
    }
    
    /**
     * Stop background scanning.
     */
    fun stop(context: Context?) {
        try {
            val bluetoothManager = context?.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            
            if (bluetoothManager != null) {
                val bluetoothLeScanner = bluetoothManager.adapter?.bluetoothLeScanner
                
                if (bluetoothLeScanner != null) {
                    // Use anonymous callback - stop without doing anything
                    bluetoothLeScanner.stopScan(object : ScanCallback() {})
                    
                    Log.d(TAG, "Scanning stopped")
                }
            }
            
        } catch (e: Exception) {
            Log.e(TAG, "Exception during stop: ${e.message}", e)
        }
    }
    
    /**
     * Get restore timestamp.
     */
    fun getRestoreTimestamp(): Long {
        return lastRestoreAt
    }
}
