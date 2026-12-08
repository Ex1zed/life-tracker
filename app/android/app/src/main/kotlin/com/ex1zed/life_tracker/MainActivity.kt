package com.ex1zed.life_tracker

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "life_tracker/checkin_widget")
            .setMethodCallHandler { call, result ->
                if (call.method != "update") {
                    result.notImplemented()
                } else {
                    try {
                        CheckinWidgetProvider.updateDate(applicationContext, call.arguments as? String)
                        result.success(null)
                    } catch (_: java.io.IOException) {
                        result.error("widget_io", "Cannot update launcher widget", null)
                    }
                }
            }
    }
}
