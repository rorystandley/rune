package co.rorystandley.notes_app

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// F-Droid flavor stub. The Play Age Signals library is not on this
/// classpath. Every call reports unsupported and does nothing.
object AgeSignalBridge {
    const val channelName = "rune/age_signal"

    fun register(_activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "isApiAvailable" -> result.success(false)
                "isEligibleForAgeFeatures" ->
                    result.success(mapOf("outcome" to "unsupportedOS"))
                "requestAgeRange" ->
                    result.success(mapOf("outcome" to "unsupportedOS"))
                else -> result.notImplemented()
            }
        }
    }
}
