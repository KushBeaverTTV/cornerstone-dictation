package com.cornerstone.dictation

import android.content.Context
import android.content.res.Configuration
import android.os.Build

/** Colors taken from the phone: its wallpaper palette (Android 12+) and its light or dark mode. ARGB ints. */
class Colors(
    val bg: Int, val surface: Int, val outline: Int, val text: Int, val muted: Int,
    val accent: Int, val onAccent: Int, val good: Int, val danger: Int,
)

object Theme {
    fun isDark(c: Context) = (c.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    fun colors(c: Context): Colors {
        val dark = isDark(c)
        if (Build.VERSION.SDK_INT >= 31) {
            fun sys(id: Int) = c.getColor(id)
            return if (dark) Colors(
                bg = sys(android.R.color.system_neutral1_900), surface = sys(android.R.color.system_neutral1_800),
                outline = sys(android.R.color.system_neutral2_700), text = sys(android.R.color.system_neutral1_50),
                muted = sys(android.R.color.system_neutral2_300), accent = sys(android.R.color.system_accent1_200),
                onAccent = sys(android.R.color.system_accent1_800), good = 0xFF7DD99B.toInt(), danger = 0xFFF2B8B5.toInt(),
            ) else Colors(
                bg = sys(android.R.color.system_neutral1_10), surface = sys(android.R.color.system_neutral2_50),
                outline = sys(android.R.color.system_neutral2_200), text = sys(android.R.color.system_neutral1_900),
                muted = sys(android.R.color.system_neutral2_600), accent = sys(android.R.color.system_accent1_600),
                onAccent = sys(android.R.color.system_accent1_0), good = 0xFF1E7B45.toInt(), danger = 0xFFB3261E.toInt(),
            )
        }
        // Before Android 12 there is no wallpaper palette: neutral greys with a blue accent.
        return if (dark) Colors(0xFF121212.toInt(), 0xFF1E1E1E.toInt(), 0xFF3A3A3A.toInt(), 0xFFECECEC.toInt(), 0xFFA0A0A0.toInt(),
            0xFF8AB4F8.toInt(), 0xFF0B2A5B.toInt(), 0xFF7DD99B.toInt(), 0xFFF2B8B5.toInt())
        else Colors(0xFFFAFAFA.toInt(), 0xFFF0F0F0.toInt(), 0xFFD0D0D0.toInt(), 0xFF1B1B1B.toInt(), 0xFF5F5F5F.toInt(),
            0xFF1A73E8.toInt(), 0xFFFFFFFF.toInt(), 0xFF1E7B45.toInt(), 0xFFB3261E.toInt())
    }
}
