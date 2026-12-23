package org.traccar.client

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class B10BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != "android.intent.action.QUICKBOOT_POWERON" &&
            intent.action != "com.htc.intent.action.QUICKBOOT_POWERON"
        ) {
            return
        }
        Log.i(TAG, "Restoring registered B10 iBeacon background scan after boot")
        BackgroundB10Scanner.restore(context.applicationContext)
    }

    private companion object {
        const val TAG = "B10BootReceiver"
    }
}
