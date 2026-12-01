package com.uitopic.rumbo

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Text to speech of the device (PR-324). It lives in the application context, so it also speaks while the AR
 * activity is in the foreground. Everything runs on the main thread.
 */
class RumboTts(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, CHANNEL).apply { setMethodCallHandler(::onCall) }
    private val waiting = mutableListOf<MethodChannel.Result>()
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        // A call or another app took the audio: the instruction would arrive late, so it is dropped.
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            handler.post { finish(current, "interrupted") }
        }
    }
    private var focus: AudioFocusRequest? = null
    private var engine: TextToSpeech? = null
    private var ready = false
    private var current: String? = null

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "prepare" -> prepare(result)
            "speak" -> speak(call.argument<String>("id").orEmpty(), call.argument<String>("text").orEmpty(), result)
            "stop" -> {
                silence()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun prepare(result: MethodChannel.Result) {
        if (ready) {
            result.success("ready")
            return
        }
        waiting += result
        if (engine != null) return
        var created: TextToSpeech? = null
        // The listener may be called before the constructor returns.
        created = TextToSpeech(app) { status -> handler.post { if (engine === created) onInit(status) } }
        engine = created
    }

    private fun onInit(status: Int) {
        val tts = engine ?: return
        val outcome = try {
            val language = if (status == TextToSpeech.SUCCESS) chooseLanguage(tts::isLanguageAvailable) else null
            when {
                status != TextToSpeech.SUCCESS -> "noEngine"
                language == null || tts.setLanguage(language) < TextToSpeech.LANG_AVAILABLE -> "noLanguage"
                else -> {
                    tts.setAudioAttributes(attributes)
                    tts.setOnUtteranceProgressListener(listener)
                    "ready"
                }
            }
        } catch (_: Exception) {
            "noEngine"
        }
        ready = outcome == "ready"
        if (!ready) release()
        val results = waiting.toList()
        waiting.clear()
        results.forEach { it.success(outcome) }
    }

    private fun speak(id: String, text: String, result: MethodChannel.Result) {
        val tts = engine
        if (!ready || tts == null) {
            result.error("TTS_NOT_READY", "El motor de voz no está listo.", null)
            return
        }
        current = null
        if (!requestFocus()) {
            result.success(null)
            emit(id, "interrupted")
            return
        }
        current = id
        if (tts.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), id) == TextToSpeech.SUCCESS) {
            result.success(null)
        } else {
            current = null
            abandonFocus()
            // The service of the engine died: the next preparation creates it again.
            ready = false
            release()
            result.error("TTS_FAILED", "El motor de voz no respondió.", null)
        }
    }

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(id: String) = Unit
        override fun onDone(id: String) { handler.post { finish(id, "done") } }

        @Deprecated("Deprecated in Java")
        override fun onError(id: String) { handler.post { finish(id, "error") } }
        override fun onError(id: String, code: Int) { handler.post { finish(id, "error") } }
    }

    /** Only the instruction being spoken can finish: an interrupted one must not end the one that replaced it. */
    private fun finish(id: String?, type: String) {
        if (id == null || id != current) return
        silence()
        emit(id, type)
    }

    private fun silence() {
        current = null
        try {
            engine?.stop()
        } catch (_: Exception) {
            // The engine is already gone.
        }
        abandonFocus()
    }

    private fun emit(id: String, type: String) = channel.invokeMethod("event", mapOf("id" to id, "type" to type))

    private fun requestFocus(): Boolean {
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener(focusListener, handler)
                .build().also { focus = it }
            audio.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
        return granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let(audio::abandonAudioFocusRequest)
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(focusListener)
        }
    }

    private fun release() {
        try {
            engine?.shutdown()
        } catch (_: Exception) {
            // The engine is already gone.
        }
        engine = null
    }

    fun shutdown() {
        channel.setMethodCallHandler(null)
        silence()
        ready = false
        release()
        waiting.clear()
    }

    companion object {
        private const val CHANNEL = "com.uitopic.rumbo/tts"

        /** Closest Spanish the engine can speak now, or null. */
        fun chooseLanguage(availability: (Locale) -> Int): Locale? =
            listOf(Locale("es", "PE"), Locale("es", "US"), Locale("es", "ES"), Locale("es"))
                .let { options ->
                    options.firstOrNull { availability(it) >= TextToSpeech.LANG_COUNTRY_AVAILABLE }
                        ?: options.last().takeIf { availability(it) >= TextToSpeech.LANG_AVAILABLE }
                }
    }
}
