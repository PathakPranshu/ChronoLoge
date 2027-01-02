package com.example.chronologe

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/// Shows the Flutter app.
///
/// Location tracking runs in the Flutter engine. Android normally destroys the
/// engine with the screen, so pressing Back or swiping the app away would stop
/// the diary. Keeping the engine here lets it go on recording.
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        startEngine(applicationContext)
        super.onCreate(savedInstanceState)
    }

    override fun getCachedEngineId(): String = ENGINE_ID

    companion object {
        private const val ENGINE_ID = "chronologe"

        private fun startEngine(context: Context) {
            val engines = FlutterEngineCache.getInstance()
            if (engines.contains(ENGINE_ID)) return
            val engine = FlutterEngine(context)
            addChannels(context, engine)
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault(),
            )
            engines.put(ENGINE_ID, engine)
        }

        private fun addChannels(context: Context, engine: FlutterEngine) {
            val messenger = engine.dartExecutor.binaryMessenger
            MethodChannel(
                messenger,
                "chronologe/fonts",
                StandardMethodCodec.INSTANCE,
                messenger.makeBackgroundTaskQueue(),
            ).setMethodCallHandler { call, result ->
                if (call.method == "families") {
                    result.success(systemFontFamilies())
                } else {
                    result.notImplemented()
                }
            }
            TripMotionReceiver.register(context, messenger)
            lockWithScreen(context, messenger)
            MethodChannel(messenger, "chronologe/background_health")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getStatus" -> result.success(context.backgroundHealthStatus())
                        "openAppSettings" -> {
                            context.openAppSettings()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
        }

        // Tells the app lock when the phone's screen goes off.
        private fun lockWithScreen(context: Context, messenger: BinaryMessenger) {
            val channel = MethodChannel(messenger, "chronologe/screen_lock")
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) {
                    channel.invokeMethod("locked", null)
                }
            }
            context.registerReceiver(receiver, IntentFilter(Intent.ACTION_SCREEN_OFF))
        }
    }
}
