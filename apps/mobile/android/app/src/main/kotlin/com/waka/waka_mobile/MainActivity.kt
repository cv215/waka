package com.waka.waka_mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.os.Vibrator
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val english get() = Locale.getDefault().language == "en"
    private val notifications get() = getSystemService(NotificationManager::class.java)
    /** In front, screen lit: the ride's card is already visible, the phone only rings. */
    private var inFront = false
    private var ringing: Ringtone? = null
    private var asked = false
    private var stopLabel = ""
    /** The ride now in the notification: title, text, end of the time to answer. */
    private var ride: Triple<String, String, Long>? = null
    private val ringSound get() = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
    private val ringUse = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
    /** Android 7 cannot end a notification by itself: without this it would ring until touched if the network fell. */
    private val ringEnds = Handler(Looper.getMainLooper())
    /** The phone's own voice (lib/core/platform/speech_io.dart): opened at the first sentence, closed with the app. */
    private var voice: TextToSpeech? = null
    private var voiceReady = false
    private var waitingWords: Pair<String, Boolean>? = null
    private var focus: AudioFocusRequest? = null
    private val stopRinging = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            notifications?.cancel(NEW_RIDE)
            // The ride stays there, silent, for as long as he can answer.
            ride?.let { (title, text, end) -> show(title, text, end, rings = false) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Founder, 13 December 2026: the activity notifications have their own channel, so that the person can turn
        // them off in the phone's settings without losing the alerts of their rides. 15 December 2026 (« les notifications
        // sonores [...] c'est que pour une course »): they are shown without any sound.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "ouimoon_activite",
                if (english) "Activity and offers" else "Activité et bons plans",
                NotificationManager.IMPORTANCE_LOW,
            )
            channel.description = if (english) "Drivers near you, free seats on your routes, moments of the city"
                else "Chauffeurs près de toi, places libres sur tes trajets, moments de la ville"
            notifications?.createNotificationChannel(channel)
            // Founder, 15 December 2026: only the rides ring. Same channel as the alerts the server sends (PushSender.java).
            val rides = NotificationChannel(RIDES, if (english) "Your rides" else "Tes courses", NotificationManager.IMPORTANCE_HIGH)
            rides.description = if (english) "Rings when a ride waits for your answer or your taxi arrives"
                else "Sonne quand une course attend ta réponse ou quand ton taxi arrive"
            rides.setSound(ringSound, ringUse)
            rides.enableVibration(true)
            rides.vibrationPattern = PATTERN
            rides.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            notifications?.createNotificationChannel(rides)
        }
        // « Arrêter la sonnerie », also on a locked phone (founder, 15 December 2026). This app only can send it.
        ContextCompat.registerReceiver(this, stopRinging, IntentFilter(STOP), ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    /** Back in Ouimoon Chauffeur leaves the app running behind, as the home button does: closing it would end the location
     *  service, and a driver on his way to Waze would receive no ride any more. */
    override fun popSystemNavigator(): Boolean = keepsDriversOnline() && moveTaskToBack(true)

    override fun onDestroy() {
        voice?.shutdown()
        voice = null
        unregisterReceiver(stopRinging)
        ringEnds.removeCallbacksAndMessages(null)
        notifications?.cancel(NEW_RIDE)
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        inFront = true
        notifications?.cancel(NEW_RIDE)
    }

    override fun onPause() {
        inFront = false
        super.onPause()
    }

    /** Founder, 15 December 2026: an online driver stays reachable with the phone locked (lib/core/platform/stay_online_io.dart). */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // K69, the driver's voice guide, and the other sentences said aloud: the words come from the app, in its language.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ouimoon/voice").setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    say(call.argument<String>("text").orEmpty().take(400), call.argument<Boolean>("english") == true)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ouimoon/stay_online").setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    // The question first: a service started before the answer keeps its lasting notification hidden. The app
                    // tries again by itself as soon as it is back in front, the question answered.
                    result.success(keepsDriversOnline() && !askNotifications())
                }
                "newRide" -> {
                    // The words come from the app: its language may not be the phone's.
                    stopLabel = call.argument<String>("stop").orEmpty()
                    newRide(call.argument<String>("title").orEmpty(), call.argument<String>("text").orEmpty(),
                        (call.argument<Number>("ms")?.toLong() ?: 30_000L).coerceIn(10_000L, 30_000L))
                    result.success(null)
                }
                "rideGone" -> {
                    notifications?.cancel(NEW_RIDE)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Only Ouimoon Chauffeur declares the location service; starting it without that closes the app. */
    private fun keepsDriversOnline(): Boolean {
        val declared = packageManager.getPackageInfo(packageName, PackageManager.GET_PERMISSIONS).requestedPermissions.orEmpty()
        return declared.contains("android.permission.FOREGROUND_SERVICE_LOCATION")
    }

    /** Android 13 and later: without it the phone stays silent when locked. Asked once each time the app is opened; refused,
     *  the driver stays online all the same. True while the question is on the screen. */
    private fun askNotifications(): Boolean {
        if (asked || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU
            || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return false
        asked = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NEW_RIDE)
        return true
    }

    private fun newRide(title: String, text: String, left: Long) {
        if (inFront) {
            ringing?.stop()
            ringing = RingtoneManager.getRingtone(this, ringSound)?.apply { audioAttributes = ringUse; play() }
            vibrate()
            return
        }
        val end = System.currentTimeMillis() + left
        ride = Triple(title, text, end)
        // Rings again until he looks, as a call does; the notification leaves by itself when the time to answer is over.
        show(title, text, end, rings = true)
    }

    private fun show(title: String, text: String, end: Long, rings: Boolean) {
        val left = end - System.currentTimeMillis()
        if (left <= 0) return
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, RIDES).setTimeoutAfter(left).apply {
                // Android's own way to show a notification of a ringing channel without its sound.
                if (!rings) setGroup("silencieux").setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            }
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_MAX).apply {
                if (rings) setSound(ringSound, ringUse).setVibrate(PATTERN)
            }
        }
        val open = PendingIntent.getActivity(this, NEW_RIDE,
            Intent(this, MainActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        builder.setSmallIcon(R.drawable.ouimoon_notification).setContentTitle(title).setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setCategory(Notification.CATEGORY_CALL)
            .setVisibility(Notification.VISIBILITY_PUBLIC).setContentIntent(open).setAutoCancel(true)
        if (rings) {
            val stop = PendingIntent.getBroadcast(this, NEW_RIDE, Intent(STOP).setPackage(packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            builder.addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ouimoon_notification),
                stopLabel, stop).build())
        }
        val shown = builder.build()
        if (rings) shown.flags = shown.flags or Notification.FLAG_INSISTENT
        notifications?.notify(NEW_RIDE, shown)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            ringEnds.removeCallbacksAndMessages(null)
            ringEnds.postDelayed({ notifications?.cancel(NEW_RIDE) }, left)
        }
    }

    /** The sentence replaces the one being said; music or the radio of the car is lowered meanwhile, as a GPS does. */
    private fun say(text: String, english: Boolean) {
        if (text.isBlank()) return
        val engine = voice
        if (engine == null) {
            waitingWords = text to english
            voice = TextToSpeech(this) { status ->
                voiceReady = status == TextToSpeech.SUCCESS
                voice?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) { releaseFocus() }
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) { releaseFocus() }
                })
                waitingWords?.let { (words, inEnglish) -> waitingWords = null; if (voiceReady) speakNow(words, inEnglish) }
            }
            return
        }
        if (!voiceReady) { waitingWords = text to english; return }
        speakNow(text, english)
    }

    private fun speakNow(text: String, english: Boolean) {
        val engine = voice ?: return
        val locale = if (english) Locale.UK else Locale.FRANCE
        if (engine.isLanguageAvailable(locale) >= TextToSpeech.LANG_AVAILABLE) engine.language = locale
        val use = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        engine.setAudioAttributes(use)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(use).build()
            getSystemService(AudioManager::class.java)?.requestAudioFocus(request)
            focus = request
        }
        engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "ouimoon")
    }

    private fun releaseFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) focus?.let { getSystemService(AudioManager::class.java)?.abandonAudioFocusRequest(it) }
        focus = null
    }

    private fun vibrate() {
        if (checkSelfPermission(Manifest.permission.VIBRATE) != PackageManager.PERMISSION_GRANTED) return
        @Suppress("DEPRECATION")
        val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(PATTERN, -1))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(PATTERN, -1)
        }
    }

    private companion object {
        const val NEW_RIDE = 7115
        const val RIDES = "ouimoon_course"
        const val STOP = "com.ouimoon.ARRETER_SONNERIE"
        val PATTERN = longArrayOf(0, 300, 150, 300, 150, 300)
    }
}
