package com.doudar.openpelo

import android.content.Intent

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var adb: AndroidAdb? = null
    private val packages = LocalPackages(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        adb = AndroidAdb(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/packages")
            .setMethodCallHandler(packages)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(adb)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/packages")
            .setMethodCallHandler(null)
        packages.fail("The installer activity closed.")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(null)
        adb?.close()
        adb = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!packages.onResult(requestCode, resultCode)) super.onActivityResult(requestCode, resultCode, data)
    }
}
