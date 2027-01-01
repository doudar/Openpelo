package com.doudar.openpelo

import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var adb: AndroidAdb? = null
    private val packages = LocalPackages(this)
    private val recordings = RecordingExport(this)
    private var mirrorChannel: MethodChannel? = null
    private var pendingMirrorLaunch = false

    private companion object {
        const val MIRROR_ID = "mirror-android"
        const val OPEN_CHOOSER = "com.doudar.openpelo.OPEN_MIRROR_CHOOSER"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        adb = AndroidAdb(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/packages")
            .setMethodCallHandler(packages)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/recordings")
            .setMethodCallHandler(recordings)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(adb)
        pendingMirrorLaunch = consumeMirrorExtra(intent)
        mirrorChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/mirrorShortcut"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeLaunch" -> {
                        result.success(pendingMirrorLaunch)
                        pendingMirrorLaunch = false
                    }
                    "pin" -> result.success(pinMirrorShortcut())
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun consumeMirrorExtra(intent: Intent): Boolean {
        if (!intent.getBooleanExtra(OPEN_CHOOSER, false)) return false
        intent.removeExtra(OPEN_CHOOSER)
        return true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (consumeMirrorExtra(intent)) {
            pendingMirrorLaunch = true
            mirrorChannel?.invokeMethod("launch", null)
        }
    }

    private fun pinMirrorShortcut(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return "unsupported"
        return try {
            val manager = getSystemService(ShortcutManager::class.java) ?: return "unsupported"
            if (!manager.isRequestPinShortcutSupported) return "unsupported"
            if (manager.pinnedShortcuts.any { it.id == MIRROR_ID }) return "pinned"
            val launch = Intent(this, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .putExtra(OPEN_CHOOSER, true)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val shortcut = ShortcutInfo.Builder(this, MIRROR_ID)
                .setShortLabel("Mirror Android")
                .setIcon(Icon.createWithResource(this, R.drawable.ic_mirror_android))
                .setIntent(launch)
                .build()
            if (manager.requestPinShortcut(shortcut, null)) "requested" else "unsupported"
        } catch (_: RuntimeException) {
            "failed"
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        mirrorChannel?.setMethodCallHandler(null)
        mirrorChannel = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/packages")
            .setMethodCallHandler(null)
        packages.close()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/recordings")
            .setMethodCallHandler(null)
        recordings.close()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.doudar.openpelo/adb")
            .setMethodCallHandler(null)
        adb?.close()
        adb = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (recordings.onResult(requestCode, resultCode, data)) return
        if (!packages.onResult(requestCode, resultCode)) super.onActivityResult(requestCode, resultCode, data)
    }
}
