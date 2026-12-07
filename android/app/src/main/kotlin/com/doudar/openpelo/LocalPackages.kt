package com.doudar.openpelo

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class InstallFileProvider : FileProvider()

internal class LocalPackages(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null
    private var apk: Uri? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "device" -> result.success(mapOf(
                "model" to Build.MODEL,
                "manufacturer" to Build.MANUFACTURER,
                "sdk" to Build.VERSION.SDK_INT,
                "android" to Build.VERSION.RELEASE,
                "abis" to Build.SUPPORTED_ABIS.toList()
            ))
            "install" -> {
                if (pending != null) {
                    result.error("busy", "An installation is already in progress.", null)
                    return
                }
                pending = result
                try {
                    val file = File(requireNotNull(call.arguments as? String))
                    require(file.isFile) { "The downloaded APK is missing." }
                    apk = FileProvider.getUriForFile(activity, "${activity.packageName}.packages", file)
                    if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                        val settings = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${activity.packageName}"))
                        activity.startActivityForResult(settings, SOURCE_SETTINGS)
                    } else {
                        openInstaller()
                    }
                } catch (e: Exception) {
                    fail(e.message ?: "Android could not open the package installer.")
                }
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun openInstaller() {
        val install = Intent(Intent.ACTION_INSTALL_PACKAGE)
            .setDataAndType(requireNotNull(apk), "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            .putExtra(Intent.EXTRA_RETURN_RESULT, true)
        activity.startActivityForResult(install, INSTALL_APK)
    }

    fun onResult(request: Int, code: Int): Boolean {
        val reply = pending ?: return false
        when (request) {
            SOURCE_SETTINGS -> {
                if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                    fail("Allow installs from OpenPelo in Android settings to install this APK.")
                } else {
                    try {
                        openInstaller()
                    } catch (e: Exception) {
                        fail(e.message ?: "Android could not open the package installer.")
                    }
                }
            }
            INSTALL_APK -> {
                pending = null
                apk = null
                when (code) {
                    Activity.RESULT_OK -> reply.success(true)
                    Activity.RESULT_CANCELED -> reply.success(false)
                    else -> reply.error("install", "Android declined the package (result $code).", null)
                }
            }
            else -> return false
        }
        return true
    }

    fun fail(message: String) {
        pending?.error("install", message, null)
        pending = null
        apk = null
    }

    companion object {
        private const val SOURCE_SETTINGS = 0x5040
        private const val INSTALL_APK = 0x5041
    }
}
