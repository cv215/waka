package com.waka.waka_mobile

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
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
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.WindowManager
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
    /** What is now in each notification, the ride's and the voice call's: title, text, end of the time to answer. */
    private val shown = mutableMapOf<Int, Triple<String, String, Long>>()
    /** Who asked whether the owner holds the phone, while Android's question is on the screen. */
    private var owner: MethodChannel.Result? = null
    private var voice: DriverVoice? = null
    /** The soft tone heard while the other phone rings, and the screen that goes dark against the ear. */
    private var waiting: ToneGenerator? = null
    private var ear: PowerManager.WakeLock? = null
    private val ringSound get() = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
    private val ringUse = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
    /** Android 7 cannot end a notification by itself: without this it would ring until touched if the network fell. */
    private val ringEnds = Handler(Looper.getMainLooper())
    private val ends = mutableMapOf<Int, Runnable>()
    private val stopRinging = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = if (intent.getBooleanExtra(CALL, false)) VOICE_CALL else NEW_RIDE
            notifications?.cancel(id)
            // It stays there, silent, for as long as he can answer.
            shown[id]?.let { (title, text, end) -> show(id, title, text, end, rings = false) }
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
            rides.description = if (english) "Rings when a ride waits for your answer, when your taxi arrives and at the end of a ride"
                else "Sonne quand une course attend ta réponse, quand ton taxi arrive et à la fin d’une course"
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
        unregisterReceiver(stopRinging)
        ringEnds.removeCallbacksAndMessages(null)
        notifications?.cancel(NEW_RIDE)
        notifications?.cancel(VOICE_CALL)
        voice?.close()
        callTone(false)
        callScreen(on = false, atEar = false)
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        inFront = true
        notifications?.cancel(NEW_RIDE)
        notifications?.cancel(VOICE_CALL)
    }

    override fun onPause() {
        inFront = false
        super.onPause()
    }

    /** Founder, 15 December 2026: an online driver stays reachable with the phone locked (lib/core/platform/stay_online_io.dart). */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                    val voiceCall = call.argument<Boolean>("call") == true
                    newRide(if (voiceCall) VOICE_CALL else NEW_RIDE, call.argument<String>("title").orEmpty(), call.argument<String>("text").orEmpty(),
                        (call.argument<Number>("ms")?.toLong() ?: 30_000L).coerceIn(10_000L, if (voiceCall) 45_000L else 30_000L))
                    result.success(null)
                }
                "callGone" -> {
                    notifications?.cancel(VOICE_CALL)
                    // The one the server sent (FcmPushSender.java): answered or refused here, it says nothing true any more.
                    // « Appel manqué » has the same tag, on the silent channel: it stays.
                    val old = notifications?.activeNotifications.orEmpty().firstOrNull { it.tag == "ride_call" }
                    if (old != null && (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || old.notification.channelId == RIDES)) notifications?.cancel(old.tag, old.id)
                    ringing?.stop()
                    result.success(null)
                }
                "rideGone" -> {
                    notifications?.cancel(NEW_RIDE)
                    ringing?.stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // Founder, 31 December 2026: the voice call of a ride (lib/core/platform/voice_line_io.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ouimoon/call").setMethodCallHandler { call, result ->
            when (call.method) {
                "waiting" -> { callTone(call.arguments == true); result.success(null) }
                "screen" -> { callScreen(call.argument<Boolean>("on") == true, call.argument<Boolean>("ear") == true); result.success(null) }
                else -> result.notImplemented()
            }
        }
        voice = DriverVoice(applicationContext, ::ringsBehind).also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ouimoon/voice").setMethodCallHandler(it)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ouimoon/device_lock").setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> result.success(getSystemService(KeyguardManager::class.java)?.isDeviceSecure == true)
                "confirm" -> confirmOwner(call.argument<String>("title").orEmpty(), call.argument<String>("reason").orEmpty(), result)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Founder, 25 December 2026: the face, the fingerprint or the phone's code, before a withdrawal and at the opening
     * (lib/core/platform/device_lock_io.dart). Android asks and compares by itself; the app only learns yes or no.
     * « none »: this phone has no lock at all. Whatever goes wrong is « refused », never a yes.
     */
    private fun confirmOwner(title: String, reason: String, result: MethodChannel.Result) {
        val keyguard = getSystemService(KeyguardManager::class.java)
        if (keyguard == null || !keyguard.isDeviceSecure) return result.success("none")
        // One question at a time: the one on the screen keeps its answer.
        if (owner != null) return result.success("refused")
        owner = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                BiometricPrompt.Builder(this).setTitle(title).setDescription(reason)
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build().authenticate(CancellationSignal(), mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(success: BiometricPrompt.AuthenticationResult?) = ownerAnswered(true)
                        override fun onAuthenticationError(code: Int, message: CharSequence?) = ownerAnswered(false)
                        // A finger not recognised is not the end: Android lets the person try again or type the code.
                    })
            } else {
                // Before Android 11 the phone's own screen asks for the code, and for the finger where it can.
                @Suppress("DEPRECATION")
                startActivityForResult(keyguard.createConfirmDeviceCredentialIntent(title, reason), OWNER)
            }
        } catch (_: Exception) {
            ownerAnswered(false)
        }
    }

    private fun ownerAnswered(confirmed: Boolean) {
        val waiting = owner ?: return
        owner = null
        waiting.success(if (confirmed) "confirmed" else "refused")
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == OWNER) return ownerAnswered(resultCode == Activity.RESULT_OK)
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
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

    private fun newRide(id: Int, title: String, text: String, left: Long) {
        if (inFront) {
            ringing?.stop()
            ringing = RingtoneManager.getRingtone(this, ringSound)?.apply { audioAttributes = ringUse; play() }
            vibrate()
            return
        }
        val end = System.currentTimeMillis() + left
        shown[id] = Triple(title, text, end)
        // Rings again until he looks, as a call does; the notification leaves by itself when the time to answer is over.
        show(id, title, text, end, rings = true)
    }

    /** Phone locked or another app in front: the ride rings until he looks, and nothing is said over it. */
    private fun ringsBehind() = !inFront && notifications?.activeNotifications.orEmpty().any {
        (it.id == NEW_RIDE || it.id == VOICE_CALL) && it.notification.flags and Notification.FLAG_INSISTENT != 0
    }

    private fun show(id: Int, title: String, text: String, end: Long, rings: Boolean) {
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
            val stop = PendingIntent.getBroadcast(this, id, Intent(STOP).setPackage(packageName).putExtra(CALL, id == VOICE_CALL),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            builder.addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ouimoon_notification),
                stopLabel, stop).build())
        }
        val made = builder.build()
        if (rings) made.flags = made.flags or Notification.FLAG_INSISTENT
        notifications?.notify(id, made)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            ends[id]?.let(ringEnds::removeCallbacks)
            ends[id] = Runnable { notifications?.cancel(id) }.also { ringEnds.postDelayed(it, left) }
        }
    }

    /** Heard where the voice will be: the ear, or the loudspeaker. A phone without a free tone stays silent: the screen says it. */
    private fun callTone(on: Boolean) {
        waiting?.run { stopTone(); release() }
        waiting = if (!on) null else try {
            ToneGenerator(AudioManager.STREAM_VOICE_CALL, 60).apply { startTone(ToneGenerator.TONE_SUP_RINGTONE) }
        } catch (_: RuntimeException) { null }
    }

    /** Lit during a call; dark while the phone is against the ear, so that the cheek touches no button. */
    private fun callScreen(on: Boolean, atEar: Boolean) {
        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val power = getSystemService(PowerManager::class.java) ?: return
        val kind = PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK
        if (on && atEar && ear == null && power.isWakeLockLevelSupported(kind)) {
            // Six minutes: a call lasts five at most, and nothing keeps the sensor awake after it.
            ear = power.newWakeLock(kind, "ouimoon:appel").apply { setReferenceCounted(false); acquire(6 * 60_000L) }
        } else if (!on || !atEar) {
            ear?.let { if (it.isHeld) it.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY) }
            ear = null
        }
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
        const val OWNER = 7116
        const val VOICE_CALL = 7117
        const val CALL = "appel"
        const val RIDES = "ouimoon_course"
        const val STOP = "com.ouimoon.ARRETER_SONNERIE"
        val PATTERN = longArrayOf(0, 300, 150, 300, 150, 300)
    }
}
