package com.neubetterpro.neu_better_pro

import android.content.res.Resources
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Reads Android 12+ Material You 65-color CorePalette over `neu_better/dynamic_color`. */
class DynamicColorBridge(private val resources: Resources) {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCorePalette" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        result.success(runCatching { readSystemCorePalette() }.getOrNull())
                    } else {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun readSystemCorePalette(): IntArray {
        val r = resources
        return intArrayOf(
            // Primary tonal palette (accent1)
            r.getColor(android.R.color.system_accent1_1000, null),
            r.getColor(android.R.color.system_accent1_900, null),
            r.getColor(android.R.color.system_accent1_800, null),
            r.getColor(android.R.color.system_accent1_700, null),
            r.getColor(android.R.color.system_accent1_600, null),
            r.getColor(android.R.color.system_accent1_500, null),
            r.getColor(android.R.color.system_accent1_400, null),
            r.getColor(android.R.color.system_accent1_300, null),
            r.getColor(android.R.color.system_accent1_200, null),
            r.getColor(android.R.color.system_accent1_100, null),
            r.getColor(android.R.color.system_accent1_50, null),
            r.getColor(android.R.color.system_accent1_10, null),
            r.getColor(android.R.color.system_accent1_0, null),
            // Secondary tonal palette (accent2)
            r.getColor(android.R.color.system_accent2_1000, null),
            r.getColor(android.R.color.system_accent2_900, null),
            r.getColor(android.R.color.system_accent2_800, null),
            r.getColor(android.R.color.system_accent2_700, null),
            r.getColor(android.R.color.system_accent2_600, null),
            r.getColor(android.R.color.system_accent2_500, null),
            r.getColor(android.R.color.system_accent2_400, null),
            r.getColor(android.R.color.system_accent2_300, null),
            r.getColor(android.R.color.system_accent2_200, null),
            r.getColor(android.R.color.system_accent2_100, null),
            r.getColor(android.R.color.system_accent2_50, null),
            r.getColor(android.R.color.system_accent2_10, null),
            r.getColor(android.R.color.system_accent2_0, null),
            // Tertiary tonal palette (accent3)
            r.getColor(android.R.color.system_accent3_1000, null),
            r.getColor(android.R.color.system_accent3_900, null),
            r.getColor(android.R.color.system_accent3_800, null),
            r.getColor(android.R.color.system_accent3_700, null),
            r.getColor(android.R.color.system_accent3_600, null),
            r.getColor(android.R.color.system_accent3_500, null),
            r.getColor(android.R.color.system_accent3_400, null),
            r.getColor(android.R.color.system_accent3_300, null),
            r.getColor(android.R.color.system_accent3_200, null),
            r.getColor(android.R.color.system_accent3_100, null),
            r.getColor(android.R.color.system_accent3_50, null),
            r.getColor(android.R.color.system_accent3_10, null),
            r.getColor(android.R.color.system_accent3_0, null),
            // Neutral tonal palette (neutral1)
            r.getColor(android.R.color.system_neutral1_1000, null),
            r.getColor(android.R.color.system_neutral1_900, null),
            r.getColor(android.R.color.system_neutral1_800, null),
            r.getColor(android.R.color.system_neutral1_700, null),
            r.getColor(android.R.color.system_neutral1_600, null),
            r.getColor(android.R.color.system_neutral1_500, null),
            r.getColor(android.R.color.system_neutral1_400, null),
            r.getColor(android.R.color.system_neutral1_300, null),
            r.getColor(android.R.color.system_neutral1_200, null),
            r.getColor(android.R.color.system_neutral1_100, null),
            r.getColor(android.R.color.system_neutral1_50, null),
            r.getColor(android.R.color.system_neutral1_10, null),
            r.getColor(android.R.color.system_neutral1_0, null),
            // Neutral variant tonal palette (neutral2)
            r.getColor(android.R.color.system_neutral2_1000, null),
            r.getColor(android.R.color.system_neutral2_900, null),
            r.getColor(android.R.color.system_neutral2_800, null),
            r.getColor(android.R.color.system_neutral2_700, null),
            r.getColor(android.R.color.system_neutral2_600, null),
            r.getColor(android.R.color.system_neutral2_500, null),
            r.getColor(android.R.color.system_neutral2_400, null),
            r.getColor(android.R.color.system_neutral2_300, null),
            r.getColor(android.R.color.system_neutral2_200, null),
            r.getColor(android.R.color.system_neutral2_100, null),
            r.getColor(android.R.color.system_neutral2_50, null),
            r.getColor(android.R.color.system_neutral2_10, null),
            r.getColor(android.R.color.system_neutral2_0, null),
        )
    }

    companion object {
        const val CHANNEL_NAME = "neu_better/dynamic_color"
    }
}
