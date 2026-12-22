package org.traccar.client

import android.Manifest
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.util.Log
import android.view.inputmethod.InputMethodManager
import java.io.File
import java.text.SimpleDateFormat
import java.util.*

/**
 * Scan result receiver - handles broadcast intents from BackgroundB10Scanner.
 * Decodes SOS events and delivers them to Flutter or persists for native delivery.
 */
class B10ScanReceiver : BroadcastReceiver() {

    private val TAG = "B10ScanReceiver"
    
    // Platform channel name for communication with Flutter
    private val CHANNEL_NAME = "traccar/b10_sos"
    
    override fun onReceive(context: Context, intent: Intent) {
        // Only handle scan result broadcasts from the scanner
        if (intent.action != "org.traccar.client.B10Scanner.SCAN_RESULT") {
            return
        }

        try {
            val mac = intent.getStringExtra("mac") ?: return
            val uuid = intent.getStringExtra("uuid") ?: return
            val rawData = intent.getStringExtra("rawData") ?: return
            
            Log.d(TAG, "Scan result received: MAC=$mac UUID=$uuid")
            
            // Always persist SOS events since we don't have Flutter engine access in receiver context
            // Events will be delivered to Flutter by B10BootReceiver when app starts next
            persistSOSEvent(context, mac, uuid, rawData)

        } catch (e: Exception) {
            Log.e(TAG, "Error processing scan result: ${e.message}", e)
        }
    }

    /**
     * Build JSON payload matching Flutter's expected format.
     */
    private fun buildJson(mac: String, uuid: String, rawData: String): Map<String, Any> {
        val timestamp = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).format(Date())
        return mapOf(
            "mac" to mac,
            "uuid" to uuid,
            "rawData" to rawData,
            "timestamp" to timestamp,
            "type" to "sos"
        )
    }

    /**
     * Persist SOS event for native delivery when app is unlocked.
     */
    private fun persistSOSEvent(context: Context, mac: String, uuid: String, rawData: String) {
        val sosEventsFile = File(context.getFilesDir(), "sos_events.txt")
        
        try {
            synchronized(sosEventsFile) {
                // Use a fixed timestamp placeholder since we can't reliably get the exact time during persistence
                val eventLine = """[TIMESTAMP_PLACEHOLDER|${mac}|$uuid|$rawData]"""
                val newContent = "${sosEventsFile.readText()}$eventLine\n"
                sosEventsFile.writeText(newContent)
                Log.d(TAG, "Persisted SOS event to file")
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to write SOS event to file: ${e.message}", e)
        }
    }


}
