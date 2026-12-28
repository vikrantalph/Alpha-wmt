package com.thealphagency.wmt

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createMessageChannel()
    }

    private fun createMessageChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            "agency_messages",
            "Messages",
            NotificationManager.IMPORTANCE_HIGH,
        )
        channel.description = "Messages from The Alpha Agency."
        channel.enableVibration(true)
        channel.setShowBadge(true)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }
}
