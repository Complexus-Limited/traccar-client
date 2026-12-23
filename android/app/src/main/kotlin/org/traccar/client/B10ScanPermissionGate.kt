package org.traccar.client

internal fun hasB10ScanPermissions(
    sdkInt: Int,
    bluetoothScanGranted: Boolean,
    fineLocationGranted: Boolean,
    backgroundLocationGranted: Boolean
): Boolean =
    fineLocationGranted &&
        (sdkInt < ANDROID_Q_API || backgroundLocationGranted) &&
        (sdkInt < ANDROID_S_API || bluetoothScanGranted)

private const val ANDROID_Q_API = 29
private const val ANDROID_S_API = 31
