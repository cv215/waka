package com.waka.waka_mobile

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import java.util.Locale

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Founder, 13 December 2026: the activity notifications have their own channel, so that the person can turn
        // them off in the phone's settings without losing the alerts of their rides.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val english = Locale.getDefault().language == "en"
            val channel = NotificationChannel(
                "ouimoon_activite",
                if (english) "Activity and offers" else "Activité et bons plans",
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            channel.description = if (english) "Drivers near you, free seats on your routes, moments of the city"
                else "Chauffeurs près de toi, places libres sur tes trajets, moments de la ville"
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
        }
    }
}
