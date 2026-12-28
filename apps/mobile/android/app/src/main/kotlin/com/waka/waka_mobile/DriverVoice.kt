package com.waka.waka_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * The voice of Ouimoon Chauffeur (founder, 28 December 2026), asked by lib/core/platform/speech_io.dart, which chooses
 * the voice and the words: the phone's own voices, free, and the recordings of the website. Nothing leaves the phone.
 * The music goes down while it speaks, then comes back; during a call it stays silent. The phone's speech engine only
 * starts with the first sentence: the passenger app never starts it.
 */
class DriverVoice(private val context: Context, private val ringing: () -> Boolean) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private val use = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private var engine: TextToSpeech? = null
    private var ready = false
    private var startedAt = 0L
    private var current: String? = null
    private val waiting = mutableListOf<(TextToSpeech?) -> Unit>()
    private var clip: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null
    /** The sentence under way: what an older one still answers no longer counts. */
    private var turn = 0
    private val lost = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) stop()
    }
    /** Some phones never answer when their speech engine is broken. */
    private val tooLate = Runnable { answered(null) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "voices" -> withEngine { list(it, call.argument<String>("lang").orEmpty(), result) }
            "say" -> say(call, result)
            "stop" -> {
                stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun say(call: MethodCall, result: MethodChannel.Result) {
        stop()
        // Silence wanted, not a failure of the voice.
        if (ringing() || !takeFocus()) return result.success(true)
        val mine = turn
        val text = call.argument<String>("text")
        val follows = call.argument<Boolean>("then") == true
        val words = { answer: (Boolean) -> Unit ->
            if (text == null) {
                leave()
                answer(true)
            } else {
                speak(text, call.argument<String>("voice").orEmpty(), call.argument<String>("lang").orEmpty(), mine, answer)
            }
        }
        val recording = call.argument<String>("clip") ?: return words(result::success)
        val started = play(recording, mine) { played -> if (follows || !played) words {} else leave() }
        if (started) result.success(true) else words(result::success)
    }

    private fun speak(text: String, name: String, lang: String, mine: Int, answer: (Boolean) -> Unit) = withEngine { tts ->
        if (turn != mine) return@withEngine answer(true)
        val said = tts != null && choose(tts, name, lang)
            && tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, mine.toString()) == TextToSpeech.SUCCESS
        if (!said) {
            drop()
            leave()
        }
        answer(said)
    }

    /** Plays a recording carried by the app; [end] tells whether it was heard to the end. False: it cannot be played. */
    private fun play(name: String, mine: Int, end: (Boolean) -> Unit): Boolean {
        val player = MediaPlayer()
        val finished = { played: Boolean ->
            if (clip === player) {
                clip = null
                player.release()
                if (turn == mine) end(played)
            }
        }
        return try {
            val file = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset("web/guide-cm-v1/serena/$name.mp3")
            player.setAudioAttributes(use)
            context.assets.openFd(file).use { player.setDataSource(it) }
            player.setOnCompletionListener { finished(true) }
            player.setOnErrorListener { _, _, _ ->
                finished(false)
                true
            }
            player.prepare()
            clip = player
            player.start()
            true
        } catch (_: Exception) {
            clip = null
            player.release()
            false
        }
    }

    private fun stop() {
        turn++
        clip?.release()
        clip = null
        if (ready) engine?.stop()
        leave()
    }

    fun close() {
        stop()
        drop()
        main.removeCallbacksAndMessages(null)
    }

    private fun withEngine(then: (TextToSpeech?) -> Unit) {
        val started = engine
        if (started != null && ready) return then(started)
        waiting += then
        if (started != null) return
        lateinit var mine: TextToSpeech
        mine = TextToSpeech(context) { status ->
            main.post { if (engine === mine) answered(if (status == TextToSpeech.SUCCESS) mine else null) }
        }
        engine = mine
        startedAt = SystemClock.elapsedRealtime()
        main.postDelayed(tooLate, 4_000)
    }

    private fun answered(tts: TextToSpeech?) {
        main.removeCallbacks(tooLate)
        if (tts == null) {
            drop()
        } else {
            ready = true
            tts.setAudioAttributes(use)
            tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) = Unit
                override fun onDone(id: String?) = over(id)
                @Deprecated("Deprecated in Java")
                override fun onError(id: String?) = over(id)
                override fun onError(id: String?, code: Int) = over(id)
            })
        }
        val asked = waiting.toList()
        waiting.clear()
        asked.forEach { it(tts) }
    }

    private fun over(id: String?) {
        main.post { if (id == turn.toString()) leave() }
    }

    private fun drop() {
        engine?.shutdown()
        engine = null
        ready = false
        current = null
    }

    /** Just started, an engine names its voices before it knows which ones are in the phone (Google's, seen on 28 December
     *  2026): asked again until one can speak [language], for a few seconds. */
    private fun list(tts: TextToSpeech?, language: String, result: MethodChannel.Result) {
        val known = tts?.let(::voices).orEmpty()
        val speaks = known.any { it["installed"] == true && it["network"] == false && "${it["lang"]}".startsWith(language) }
        if (tts == null || speaks || engine !== tts || SystemClock.elapsedRealtime() - startedAt > 6_000) return result.success(known)
        main.postDelayed({ list(tts, language, result) }, 300)
    }

    private fun voices(tts: TextToSpeech): List<Map<String, Any>> {
        val known = all(tts).mapNotNull { voice ->
            val lang = tag(voice.locale) ?: return@mapNotNull null
            mapOf("name" to voice.name, "lang" to lang, "quality" to voice.quality,
                "network" to voice.isNetworkConnectionRequired,
                "installed" to !voice.features.orEmpty().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED))
        }
        // An engine that gives no list may still speak the language.
        return known.ifEmpty {
            listOf("fr-FR", "en-GB").filter { choose(tts, "", it) }
                .map { mapOf("name" to "", "lang" to it, "quality" to 0, "network" to false, "installed" to true) }
        }
    }

    private fun all(tts: TextToSpeech) = try {
        tts.voices.orEmpty()
    } catch (_: Exception) {
        emptySet()
    }

    /** Some engines write « fra-FRA » where Android writes « fr-FR ». Only the two languages of the app. */
    private fun tag(locale: Locale): String? {
        val language = when (locale.language.lowercase()) {
            "fr", "fra", "fre" -> "fr"
            "en", "eng" -> "en"
            else -> return null
        }
        val country = when (val code = locale.country.uppercase()) {
            "FRA" -> "FR"
            "CAN" -> "CA"
            "CMR" -> "CM"
            "GBR" -> "GB"
            "USA" -> "US"
            else -> code
        }
        return if (country.isEmpty()) language else "$language-$country"
    }

    private fun choose(tts: TextToSpeech, name: String, lang: String): Boolean {
        if (current == "$name|$lang") return true
        val chosen = try {
            if (name.isEmpty()) {
                tts.setLanguage(Locale.forLanguageTag(lang)) >= TextToSpeech.LANG_AVAILABLE
                    && tts.voice?.isNetworkConnectionRequired != true
            } else {
                all(tts).firstOrNull { it.name == name }?.let { tts.setVoice(it) == TextToSpeech.SUCCESS } == true
            }
        } catch (_: Exception) {
            false
        }
        current = if (chosen) "$name|$lang" else null
        return chosen
    }

    /** False during a call, on the phone or in another app: the driver is talking to someone. */
    private fun takeFocus(): Boolean {
        val manager = audio ?: return true
        if (manager.mode != AudioManager.MODE_NORMAL) return false
        val answer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(use).setOnAudioFocusChangeListener(lost, main).build()
            focus = request
            manager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            manager.requestAudioFocus(lost, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
        return answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun leave() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let { audio?.abandonAudioFocusRequest(it) }
            focus = null
        } else {
            @Suppress("DEPRECATION")
            audio?.abandonAudioFocus(lost)
        }
    }
}
