package com.example.chronologe

import android.app.ActivityManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

// What Android allows the app to do in the background, for Settings and the log.
internal fun Context.backgroundHealthStatus(): Map<String, Any> {
    val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
    val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    val usageStatsManager = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager

    val bucket = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        standbyBucketName(usageStatsManager.appStandbyBucket)
    } else {
        "unavailable"
    }
    val restricted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        activityManager.isBackgroundRestricted
    } else {
        false
    }

    return mapOf(
        "ignoresBatteryOptimizations" to
            powerManager.isIgnoringBatteryOptimizations(packageName),
        "isBackgroundRestricted" to restricted,
        "standbyBucket" to bucket,
        "deviceLabel" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "sdkInt" to Build.VERSION.SDK_INT,
    )
}

private fun standbyBucketName(bucket: Int): String {
    return when (bucket) {
        UsageStatsManager.STANDBY_BUCKET_ACTIVE -> "active"
        UsageStatsManager.STANDBY_BUCKET_WORKING_SET -> "working_set"
        UsageStatsManager.STANDBY_BUCKET_FREQUENT -> "frequent"
        UsageStatsManager.STANDBY_BUCKET_RARE -> "rare"
        UsageStatsManager.STANDBY_BUCKET_RESTRICTED -> "restricted"
        else -> "unknown"
    }
}

internal fun Context.openAppSettings() {
    val intent = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.parse("package:$packageName"),
    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    startActivity(intent)
}
