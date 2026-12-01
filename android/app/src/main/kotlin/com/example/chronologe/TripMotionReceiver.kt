package com.example.chronologe

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.ActivityTransitionResult
import com.google.android.gms.location.DetectedActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// Keeps recent, derived activity changes in memory while the tracker runs.
class TripMotionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        if (callback == null || !hasAccess(context)) {
            stop(context)
            return
        }
        if (!ActivityTransitionResult.hasResult(intent)) return
        val events = ActivityTransitionResult.extractResult(intent)?.transitionEvents ?: return
        val elapsed = SystemClock.elapsedRealtimeNanos()
        val now = System.currentTimeMillis()
        for (event in events) {
            val ageMs = (elapsed - event.elapsedRealTimeNanos) / 1_000_000L
            if (ageMs !in 0..HISTORY_MS) continue
            changes.addLast(
                Transition(
                    now - ageMs,
                    event.activityType,
                    event.transitionType == ActivityTransition.ACTIVITY_TRANSITION_ENTER,
                ),
            )
        }
        while (changes.size > 512 || (changes.firstOrNull()?.atMs ?: now) < now - HISTORY_MS) {
            changes.removeFirst()
        }
    }

    companion object {
        private const val ACTION = "com.example.chronologe.TRIP_MOTION"
        private const val HISTORY_MS = 24 * 60 * 60 * 1000L
        private data class Transition(val atMs: Long, val type: Int, val entered: Boolean)
        private val changes = ArrayDeque<Transition>()
        private var callback: PendingIntent? = null
        private var registered = false

        fun register(context: Context, messenger: BinaryMessenger) {
            MethodChannel(messenger, "chronologe/trip_motion").setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestAccess" -> result.success(hasAccess(context))
                    "setCollecting" -> {
                        if (call.argument<Boolean>("enabled") == true) {
                            start(context, result)
                        } else {
                            stop(context)
                            result.success(false)
                        }
                    }
                    "getChanges" -> {
                        val from = call.argument<Number>("fromMs")?.toLong()
                        val to = call.argument<Number>("toMs")?.toLong()
                        if (from == null || to == null || !registered || !hasAccess(context)) {
                            result.success(emptyList<Any>())
                        } else {
                            result.success(readChanges(from, to))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        private fun hasAccess(context: Context): Boolean {
            val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                Manifest.permission.ACTIVITY_RECOGNITION
            } else {
                "com.google.android.gms.permission.ACTIVITY_RECOGNITION"
            }
            return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED &&
                GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) ==
                ConnectionResult.SUCCESS
        }

        private fun start(context: Context, result: MethodChannel.Result) {
            if (!hasAccess(context)) {
                stop(context)
                result.success(false)
                return
            }
            if (registered) {
                result.success(true)
                return
            }

            val pending = pendingCallback(context, PendingIntent.FLAG_UPDATE_CURRENT)
            if (pending == null) {
                result.success(false)
                return
            }
            callback = pending
            val types = listOf(
                DetectedActivity.WALKING,
                DetectedActivity.RUNNING,
                DetectedActivity.ON_BICYCLE,
                DetectedActivity.IN_VEHICLE,
                DetectedActivity.STILL,
            )
            val transitions = types.flatMap { type ->
                listOf(ActivityTransition.ACTIVITY_TRANSITION_ENTER, ActivityTransition.ACTIVITY_TRANSITION_EXIT)
                    .map { transition ->
                        ActivityTransition.Builder()
                            .setActivityType(type)
                            .setActivityTransition(transition)
                            .build()
                    }
            }
            try {
                ActivityRecognition.getClient(context)
                    .requestActivityTransitionUpdates(ActivityTransitionRequest(transitions), pending)
                    .addOnSuccessListener {
                        val isCurrent = callback === pending
                        if (isCurrent) registered = true
                        result.success(isCurrent)
                    }
                    .addOnFailureListener {
                        if (callback === pending) stop(context)
                        result.success(false)
                    }
            } catch (_: SecurityException) {
                stop(context)
                result.success(false)
            }
        }

        private fun stop(context: Context) {
            registered = false
            changes.clear()
            val pending = callback ?: pendingCallback(context, PendingIntent.FLAG_NO_CREATE) ?: return
            callback = null
            try {
                ActivityRecognition.getClient(context).removeActivityTransitionUpdates(pending)
            } catch (_: SecurityException) {
                // Revoking permission may also remove the subscription.
            } finally {
                pending.cancel()
            }
        }

        private fun pendingCallback(context: Context, flags: Int): PendingIntent? {
            val intent = Intent(context, TripMotionReceiver::class.java).setAction(ACTION)
            val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
            return PendingIntent.getBroadcast(context, 73, intent, flags or mutable)
        }

        private fun readChanges(from: Long, to: Long): List<Map<String, Any>> {
            val samples = mutableListOf<Map<String, Any>>()
            var active: Int? = null
            for (change in changes.sortedBy { it.atMs }) {
                if (change.atMs > to) break
                if (change.entered) active = change.type
                else if (active == change.type) active = null
                else continue
                if (change.atMs < from) continue
                val mode = when (active) {
                    DetectedActivity.WALKING -> "walking"
                    DetectedActivity.ON_BICYCLE -> "cycling"
                    DetectedActivity.IN_VEHICLE -> "driving"
                    else -> "moved"
                }
                samples.add(mapOf("atMs" to change.atMs, "mode" to mode))
            }
            return samples
        }
    }
}
