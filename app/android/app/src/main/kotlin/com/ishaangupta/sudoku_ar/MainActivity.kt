package com.ishaangupta.sudoku_ar

import android.media.MediaMetadataRetriever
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
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sudoku_ar/media"
        ).setMethodCallHandler { call, result ->
            if (call.method == "videoRotation") {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(call.arguments as String)
                    result.success(
                        retriever.extractMetadata(
                            MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION
                        )?.toIntOrNull()
                    )
                } catch (e: RuntimeException) {
                    result.success(null)
                } finally {
                    retriever.release()
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
