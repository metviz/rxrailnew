package com.rxrail.app

import android.bluetooth.BluetoothClass
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CarBluetoothReceiverTest {
    private val car = "AA:BB:CC:DD:EE:FF"
    private val carAudio = BluetoothClass.Device.AUDIO_VIDEO_CAR_AUDIO
    private val headphones = BluetoothClass.Device.AUDIO_VIDEO_HEADPHONES

    @Test
    fun pickedAddressMatchesOnlyThatDevice() {
        assertTrue(isCarDevice(car, car, headphones))
        assertTrue(isCarDevice(car, "aa:bb:cc:dd:ee:ff", null))
        // Another car-class device must not count once a car is picked.
        assertFalse(isCarDevice(car, "11:22:33:44:55:66", carAudio))
    }

    @Test
    fun withoutAPickFallsBackToDeviceClass() {
        assertTrue(isCarDevice(null, car, carAudio))
        assertTrue(isCarDevice("", car, BluetoothClass.Device.AUDIO_VIDEO_HANDSFREE))
        assertFalse(isCarDevice(null, car, headphones))
        assertFalse(isCarDevice(null, car, null))
    }
}
