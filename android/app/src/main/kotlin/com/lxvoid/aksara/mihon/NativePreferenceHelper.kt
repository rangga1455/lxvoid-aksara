package com.lxvoid.aksara.mihon

import android.annotation.SuppressLint
import android.content.Context
import android.view.ContextThemeWrapper
import androidx.preference.CheckBoxPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceManager
import androidx.preference.PreferenceScreen
import androidx.preference.SwitchPreference
import androidx.preference.SwitchPreferenceCompat
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.preferenceKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Inspects and mutates Mihon `ConfigurableSource` preferences on Android using
 * a real AndroidX `PreferenceScreen` and serializes them into the exact shape
 * expected by Flutter's `SourcePreference.parseList`.
 */
object NativePreferenceHelper {

    @SuppressLint("RestrictedApi")
    private fun createScreen(context: Context, source: ConfigurableSource): PreferenceScreen {
        val themed = ContextThemeWrapper(context, android.R.style.Theme_DeviceDefault_NoActionBar)
        val manager = PreferenceManager(themed)
        manager.sharedPreferencesName = source.preferenceKey()
        manager.sharedPreferencesMode = Context.MODE_PRIVATE
        val screen = manager.createPreferenceScreen(themed)
        source.setupPreferenceScreen(screen)
        return screen
    }

    suspend fun getPreferences(
        context: Context,
        source: ConfigurableSource,
    ): List<Map<String, Any?>> = withContext(Dispatchers.Main) {
        val screen = createScreen(context, source)
        val prefs = source.getSourcePreferences()
        serializeScreen(screen, prefs)
    }

    suspend fun updatePreference(
        context: Context,
        source: ConfigurableSource,
        position: Int,
        value: Any?,
    ): List<Map<String, Any?>> = withContext(Dispatchers.Main) {
        val screen = createScreen(context, source)
        if (position < 0 || position >= screen.preferenceCount) {
            throw IllegalArgumentException("Posisi pengaturan tidak valid ($position)")
        }
        val pref = screen.getPreference(position)
        val key = pref.key
        val sharedPrefs = source.getSourcePreferences()

        val allowed = pref.onPreferenceChangeListener?.onPreferenceChange(pref, value) ?: true
        if (allowed && !key.isNullOrEmpty()) {
            val editor = sharedPrefs.edit()
            when (pref) {
                is CheckBoxPreference, is SwitchPreferenceCompat, is SwitchPreference -> {
                    val b = value as? Boolean ?: false
                    editor.putBoolean(key, b)
                }
                is ListPreference -> {
                    val s = value?.toString() ?: ""
                    editor.putString(key, s)
                    pref.value = s
                }
                is EditTextPreference -> {
                    val s = value?.toString() ?: ""
                    editor.putString(key, s)
                    pref.text = s
                }
                is MultiSelectListPreference -> {
                    val set = when (value) {
                        is List<*> -> value.mapNotNull { it?.toString() }.toSet()
                        is Set<*> -> value.mapNotNull { it?.toString() }.toSet()
                        else -> emptySet()
                    }
                    editor.putStringSet(key, set)
                    pref.values = set
                }
            }
            editor.apply()
        }

        // Rebuild screen so dynamic summaries (e.g. "%s" or listener-updated summary) reflect changes
        val refreshed = createScreen(context, source)
        serializeScreen(refreshed, sharedPrefs)
    }

    private fun serializeScreen(
        screen: PreferenceScreen,
        sharedPrefs: android.content.SharedPreferences,
    ): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        for (i in 0 until screen.preferenceCount) {
            out.add(serializeOne(screen.getPreference(i), sharedPrefs))
        }
        return out
    }

    private fun serializeOne(
        pref: Preference,
        sharedPrefs: android.content.SharedPreferences,
    ): Map<String, Any?> {
        val key = pref.key ?: ""
        val title = pref.title?.toString() ?: ""
        val summary = runCatching { pref.summary?.toString() ?: "" }.getOrDefault("")
        val base = mutableMapOf<String, Any?>(
            "key" to key,
            "title" to title,
            "summary" to summary,
            "visible" to pref.isVisible,
            "enabled" to pref.isEnabled,
        )

        when (pref) {
            is CheckBoxPreference -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getBoolean(key, pref.isChecked)
                } else {
                    pref.isChecked
                }
                base["__typename"] = "CheckBoxPreference"
                base["checkBoxValue"] = cur
                base["checkBoxDefault"] = pref.isChecked
            }
            is SwitchPreferenceCompat -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getBoolean(key, pref.isChecked)
                } else {
                    pref.isChecked
                }
                base["__typename"] = "SwitchPreference"
                base["switchValue"] = cur
                base["switchDefault"] = pref.isChecked
            }
            is SwitchPreference -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getBoolean(key, pref.isChecked)
                } else {
                    pref.isChecked
                }
                base["__typename"] = "SwitchPreference"
                base["switchValue"] = cur
                base["switchDefault"] = pref.isChecked
            }
            is ListPreference -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getString(key, pref.value) ?: ""
                } else {
                    pref.value ?: ""
                }
                base["__typename"] = "ListPreference"
                base["listValue"] = cur
                base["listDefault"] = pref.value ?: ""
                base["entries"] = pref.entries?.map { it.toString() } ?: emptyList<String>()
                base["entryValues"] = pref.entryValues?.map { it.toString() } ?: emptyList<String>()
            }
            is MultiSelectListPreference -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getStringSet(key, pref.values)?.toList() ?: emptyList()
                } else {
                    pref.values?.toList() ?: emptyList()
                }
                base["__typename"] = "MultiSelectListPreference"
                base["multiValue"] = cur
                base["multiDefault"] = pref.values?.toList() ?: emptyList<String>()
                base["entries"] = pref.entries?.map { it.toString() } ?: emptyList<String>()
                base["entryValues"] = pref.entryValues?.map { it.toString() } ?: emptyList<String>()
                base["dialogTitle"] = pref.dialogTitle?.toString() ?: ""
                base["dialogMessage"] = pref.dialogMessage?.toString() ?: ""
            }
            is EditTextPreference -> {
                val cur = if (key.isNotEmpty() && sharedPrefs.contains(key)) {
                    sharedPrefs.getString(key, pref.text) ?: ""
                } else {
                    pref.text ?: ""
                }
                base["__typename"] = "EditTextPreference"
                base["editTextValue"] = cur
                base["editTextDefault"] = pref.text ?: ""
                base["text"] = cur
                base["dialogTitle"] = pref.dialogTitle?.toString() ?: ""
                base["dialogMessage"] = pref.dialogMessage?.toString() ?: ""
            }
            else -> {
                base["__typename"] = "UnknownPreference"
            }
        }
        return base
    }
}
