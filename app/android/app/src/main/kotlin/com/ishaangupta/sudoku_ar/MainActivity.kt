package com.ishaangupta.sudoku_ar

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Camera frames arrive in sensor orientation; turning them upright
        // needs the display rotation, in quarter turns (Surface.ROTATION_*).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sudoku_ar/display")
            .setMethodCallHandler { call, result ->
                if (call.method == "rotation") {
                    @Suppress("DEPRECATION")
                    val display =
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display
                        else windowManager.defaultDisplay
                    result.success(display?.rotation ?: 0)
                } else {
                    result.notImplemented()
                }
            }
    }
}
