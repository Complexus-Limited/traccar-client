package org.traccar.client

object B10ScanPermissionGateTest {
    @JvmStatic
    fun main(args: Array<String>) {
        assert(
            hasB10ScanPermissions(28, false, true, false),
            "Android 9 scan should require only foreground location"
        )
        assert(
            !hasB10ScanPermissions(29, false, true, false),
            "Android 10 scan should require background location"
        )
        assert(
            hasB10ScanPermissions(30, false, true, true),
            "Android 11 scan should not require the Android 12 BLE permission"
        )
        assert(
            !hasB10ScanPermissions(31, false, true, true),
            "Android 12 scan should require Nearby Devices permission"
        )
        assert(
            !hasB10ScanPermissions(31, true, false, true),
            "Android 12 scan should require fine location"
        )
        assert(
            !hasB10ScanPermissions(31, true, true, false),
            "Android 12 background scan should require background location"
        )
        assert(
            hasB10ScanPermissions(31, true, true, true),
            "Android 12 scan should pass when all required permissions are granted"
        )
        println("All 7 B10 scan permission tests passed")
    }

    private fun assert(condition: Boolean, message: String) {
        if (!condition) throw AssertionError(message)
    }
}
