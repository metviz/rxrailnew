package com.rxrail.app

import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Timestamps car-Bluetooth connects and disconnects for the Dart park reminder
 * (park_reminder.dart), which reads it on its next tick and decides whether
 * a trip just ended. Needs BLUETOOTH_CONNECT on Android 12+; without it the
 * broadcast never arrives and the reminder falls back to its GPS timer.
 */
/**
 * Whether a disconnecting device is the user's car: the one [picked] in
 * Settings (MAC address), else a guess from [deviceClass].
 */
// ponytail: the class guess also matches a hands-free speaker or headset
// that reports HANDSFREE; the Settings picker is the fix.
internal fun isCarDevice(picked: String?, address: String, deviceClass: Int?): Boolean =
    if (!picked.isNullOrEmpty()) picked.equals(address, ignoreCase = true)
    else deviceClass == BluetoothClass.Device.AUDIO_VIDEO_CAR_AUDIO ||
        deviceClass == BluetoothClass.Device.AUDIO_VIDEO_HANDSFREE

class CarBluetoothReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val key = when (intent.action) {
            BluetoothDevice.ACTION_ACL_CONNECTED -> "flutter.carBtConnectedMs"
            BluetoothDevice.ACTION_ACL_DISCONNECTED -> "flutter.carBtDisconnectedMs"
            else -> return
        }
        val device: BluetoothDevice =
            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE) ?: return
        // The shared_preferences plugin's file and key prefix.
        val prefs =
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val deviceClass = try {
            device.bluetoothClass?.deviceClass
        } catch (e: SecurityException) {
            null
        }
        val picked = prefs.getString("flutter.carBtAddress", null)
        if (!isCarDevice(picked, device.address, deviceClass)) return
        prefs.edit()
            .putLong(key, System.currentTimeMillis())
            .apply()
    }
}
