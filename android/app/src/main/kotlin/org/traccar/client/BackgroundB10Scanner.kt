package org.traccar.client

import android.Manifest
import android.app.PendingIntent
import android.bluetooth.BluetoothManager
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log

object BackgroundB10Scanner {
    private const val TAG = "BackgroundB10Scanner"
    private const val REQUEST_CODE = 7106
    private const val APPLE_COMPANY_ID = 0x004c
    private const val IBEACON_PREFIX_1 = 0x02
    private const val IBEACON_PREFIX_2 = 0x15
    private var legacyScanner: BluetoothLeScanner? = null
    private var legacyCallback: ScanCallback? = null

    fun restore(context: Context): Boolean {
        val preferences = context.getSharedPreferences("beacon_region", Context.MODE_PRIVATE)
        val uuid = B10SosDecoder.normalizeUuid(
            preferences.getString("registered_beacon_uuid", null)
        ) ?: return false
        val mac = B10SosDecoder.normalizeMac(
            preferences.getString("registered_beacon_mac", null)
        ) ?: return false

        try {
            if (NativeSosEventStore(
                    java.io.File(context.filesDir, B10SosDeliveryWorker.OUTBOX_FILE)
                ).pendingDelivery().isNotEmpty()
            ) {
                B10SosDeliveryWorker.enqueue(context)
            }
        } catch (error: Exception) {
            Log.e(TAG, "Could not schedule pending B10 SOS delivery", error)
        }

        if (!hasScanPermissions(context)) {
            Log.w(TAG, "BLE scan permissions are unavailable")
            return false
        }

        val scanner = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)
            ?.adapter?.bluetoothLeScanner
        if (scanner == null) {
            Log.w(TAG, "Bluetooth LE scanner is unavailable")
            return false
        }

        val manufacturerPrefix = byteArrayOf(
            IBEACON_PREFIX_1.toByte(),
            IBEACON_PREFIX_2.toByte()
        ) + uuid.replace("-", "").chunked(2).map { it.toInt(16).toByte() }
        val manufacturerMask = ByteArray(manufacturerPrefix.size) { 0xff.toByte() }
        val filter = ScanFilter.Builder()
            .setDeviceAddress(mac)
            .setManufacturerData(APPLE_COMPANY_ID, manufacturerPrefix, manufacturerMask)
            .build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_POWER)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val oldPendingIntent = scanPendingIntent(context, immutable = true)
                scanner.stopScan(oldPendingIntent)
                oldPendingIntent.cancel()
                val pendingIntent = scanPendingIntent(context)
                scanner.stopScan(pendingIntent)
                scanner.startScan(listOf(filter), settings, pendingIntent)
            } else {
                legacyCallback?.let { legacyScanner?.stopScan(it) }
                val callback = object : ScanCallback() {
                    override fun onScanResult(callbackType: Int, result: ScanResult) {
                        B10ScanReceiver.processScanResults(context, listOf(result))
                    }

                    override fun onBatchScanResults(results: MutableList<ScanResult>) {
                        B10ScanReceiver.processScanResults(context, results)
                    }
                }
                scanner.startScan(listOf(filter), settings, callback)
                legacyScanner = scanner
                legacyCallback = callback
            }
            Log.i(TAG, "Registered iBeacon SOS background scan restored")
            return true
        } catch (error: SecurityException) {
            Log.w(TAG, "BLE scan permission was revoked", error)
        } catch (error: IllegalStateException) {
            Log.e(TAG, "Could not restore BLE scan", error)
        }
        return false
    }

    fun stop(context: Context) {
        val scanner = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)
            ?.adapter?.bluetoothLeScanner ?: return
        if (!hasScanPermissions(context)) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                scanner.stopScan(scanPendingIntent(context))
                val oldPendingIntent = scanPendingIntent(context, immutable = true)
                scanner.stopScan(oldPendingIntent)
                oldPendingIntent.cancel()
            } else {
                legacyCallback?.let { legacyScanner?.stopScan(it) }
                legacyCallback = null
                legacyScanner = null
            }
        } catch (error: SecurityException) {
            Log.w(TAG, "BLE scan permission was revoked before stopping", error)
        }
    }

    internal fun scanPendingIntent(context: Context, immutable: Boolean = false): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            REQUEST_CODE,
            Intent(context, B10ScanReceiver::class.java).setAction(
                "org.traccar.client.B10Scanner.PENDING_SCAN"
            ),
            PendingIntent.FLAG_UPDATE_CURRENT or when {
                immutable -> PendingIntent.FLAG_IMMUTABLE
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> PendingIntent.FLAG_MUTABLE
                else -> 0
            }
        )

    private fun hasScanPermissions(context: Context): Boolean {
        val sdkInt = Build.VERSION.SDK_INT
        return hasB10ScanPermissions(
            sdkInt = sdkInt,
            bluetoothScanGranted = sdkInt < Build.VERSION_CODES.S ||
                context.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) ==
                PackageManager.PERMISSION_GRANTED,
            fineLocationGranted = context.checkSelfPermission(
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED,
            backgroundLocationGranted = sdkInt < Build.VERSION_CODES.Q ||
                context.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
        )
    }
}
