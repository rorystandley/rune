package co.rorystandley.notes_app

import android.app.Activity
import com.google.android.play.agesignals.AgeSignalsAccessRequest
import com.google.android.play.agesignals.AgeSignalsManager
import com.google.android.play.agesignals.AgeSignalsManagerFactory
import com.google.android.play.agesignals.AgeSignalsRequest
import com.google.android.play.agesignals.model.AgeSignalsStatus
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Method-channel bridge for the Play Age Signals API (`play` flavor only).
///
/// The channel returns only an outcome. Age bounds, install id, and source
/// stay in this class and are discarded. Nothing from the response is written
/// to disk, logged, or attached to crash output. The user is never sent to
/// the Play Store.
object AgeSignalBridge {
    const val channelName = "rune/age_signal"

    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "isApiAvailable" -> result.success(true)
                "isEligibleForAgeFeatures" ->
                    result.success(mapOf("outcome" to "eligible"))
                "requestAgeRange" -> requestAgeRange(activity, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun requestAgeRange(activity: Activity, result: MethodChannel.Result) {
        val manager =
            try {
                AgeSignalsManagerFactory.create(activity.applicationContext)
            } catch (_: Exception) {
                result.success(errorOutcome("notAvailable"))
                return
            }

        val accessRequest =
            AgeSignalsAccessRequest.builder().setActivity(activity).build()
        manager
            .requestAgeSignalsAccess(accessRequest)
            .addOnSuccessListener { access ->
                when (access.ageSignalsStatus()) {
                    AgeSignalsStatus.SHARED -> checkAndDiscard(manager, result)
                    AgeSignalsStatus.NOT_SHARED,
                    AgeSignalsStatus.VERIFICATION_REQUIRED,
                    AgeSignalsStatus.UNSPECIFIED,
                    -> {
                        // Shared, not shared, verification required, or
                        // unspecified: record only that a request was made.
                        // Never open the Play Store.
                        result.success(mapOf("outcome" to "requested"))
                    }
                    else -> result.success(mapOf("outcome" to "requested"))
                }
            }
            .addOnFailureListener {
                result.success(errorOutcome("notAvailable"))
            }
    }

    private fun checkAndDiscard(
        manager: AgeSignalsManager,
        result: MethodChannel.Result,
    ) {
        manager
            .checkAgeSignals(AgeSignalsRequest.builder().build())
            .addOnSuccessListener {
                // Discard the result. Do not read age bounds or other fields.
                result.success(mapOf("outcome" to "requested"))
            }
            .addOnFailureListener {
                result.success(errorOutcome("notAvailable"))
            }
    }

    private fun errorOutcome(code: String): Map<String, String> =
        mapOf("outcome" to "error", "code" to code)
}
