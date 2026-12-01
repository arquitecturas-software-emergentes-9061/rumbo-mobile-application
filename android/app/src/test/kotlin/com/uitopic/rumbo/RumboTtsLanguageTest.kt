package com.uitopic.rumbo

import android.speech.tts.TextToSpeech
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RumboTtsLanguageTest {
    private fun choose(vararg countries: String, language: Boolean = true) = RumboTts.chooseLanguage { locale ->
        when {
            locale.country.isNotEmpty() && locale.country in countries -> TextToSpeech.LANG_COUNTRY_AVAILABLE
            language -> TextToSpeech.LANG_AVAILABLE
            else -> TextToSpeech.LANG_MISSING_DATA
        }
    }

    @Test
    fun prefersTheSpanishOfPeru() = assertEquals(Locale("es", "PE"), choose("ES", "US", "PE"))

    @Test
    fun fallsBackToOtherCountries() {
        assertEquals(Locale("es", "US"), choose("ES", "US"))
        assertEquals(Locale("es", "ES"), choose("ES"))
    }

    @Test
    fun fallsBackToAnySpanish() = assertEquals(Locale("es"), choose())

    @Test
    fun hasNoLanguageWithoutASpanishVoice() = assertNull(choose(language = false))
}
