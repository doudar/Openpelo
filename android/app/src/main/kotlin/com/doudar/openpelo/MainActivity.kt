package com.doudar.openpelo

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var adb: AndroidAdb? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        adb = AndroidAdb(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(adb)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(null)
        adb?.close()
        adb = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
