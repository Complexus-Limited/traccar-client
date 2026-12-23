package org.traccar.client

import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanResult
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import java.io.File

class B10ScanReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "org.traccar.client.B10Scanner.PENDING_SCAN") return
        processScanResults(context, scanResults(intent))
    }

    private fun scanResults(intent: Intent): List<ScanResult> {
        @Suppress("DEPRECATION")
        return intent.getParcelableArrayListExtra(BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT)
            ?: emptyList()
    }

    companion object {
        fun processScanResults(context: Context, results: List<ScanResult>) {
            if (results.isEmpty()) return
            val preferences = context.getSharedPreferences("beacon_region", Context.MODE_PRIVATE)
            val registeredUuid = preferences.getString("registered_beacon_uuid", null)
            val registeredMac = preferences.getString("registered_beacon_mac", null)
            val store = NativeSosEventStore(
                File(context.filesDir, B10SosDeliveryWorker.OUTBOX_FILE)
            )

            results.forEach { result ->
                try {
                    val manufacturerData = result.scanRecord?.getManufacturerSpecificData(0x004c)
                        ?: return@forEach
                    val frame = B10SosDecoder.decodeManufacturerData(0x004c, manufacturerData)
                        ?: return@forEach
                    val mac = result.device.address
                    if (!B10SosDecoder.matchesRegistration(frame, mac, registeredUuid, registeredMac)) {
                        return@forEach
                    }

                    val normalizedMac = B10SosDecoder.normalizeMac(mac) ?: return@forEach
                    val event = store.record(
                        mac = normalizedMac,
                        uuid = frame.uuid,
                        rawData = manufacturerData.toHex(),
                        timestamp = System.currentTimeMillis()
                    )
                    if (event != null) {
                        Log.i(TAG, "Persisted registered B10 SOS event ${event.id}")
                        B10SosDeliveryWorker.enqueue(context)
                    }
                    MainActivity.notifyPendingSos(store.pending())
                } catch (error: Exception) {
                    Log.e(TAG, "Could not persist or hand off B10 SOS event", error)
                }
            }
        }

        private fun ByteArray.toHex(): String =
            joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }

        private const val TAG = "B10ScanReceiver"
    }
}
