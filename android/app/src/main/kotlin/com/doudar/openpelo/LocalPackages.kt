package com.doudar.openpelo

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class LocalPackages(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private var pending: MethodChannel.Result? = null
    private var staged = emptyList<File>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "device" -> result.success(mapOf(
                "model" to Build.MODEL,
                "manufacturer" to Build.MANUFACTURER,
                "sdk" to Build.VERSION.SDK_INT,
                "android" to Build.VERSION.RELEASE,
                "abis" to Build.SUPPORTED_ABIS.toList()
            ))
            "catalogInstalledApps" -> scope.launch {
                try {
                    val apps = withContext(Dispatchers.IO) {
                        val ids = requireNotNull(call.arguments as? List<*>)
                        ids.mapNotNull { installedApp(requireNotNull(it as? String)) }
                    }
                    result.success(apps)
                } catch (e: Exception) {
                    if (isActive) result.error("packages", "Could not read installed apps.", null)
                }
            }
            "install", "installSplits", "checkUpdateSigner", "uninstall" -> {
                if (pending != null) {
                    result.error("busy", "A package operation is already in progress.", null)
                    return
                }
                pending = result
                try {
                    if (call.method == "uninstall") {
                        openUninstaller(requireNotNull(call.arguments as? String))
                        return
                    }
                    val paths = if (call.method == "installSplits") {
                        requireNotNull(call.arguments as? List<*>).also { require(it.size >= 2) }
                    } else {
                        listOf(call.arguments)
                    }
                    staged = paths.map { File(requireNotNull(it as? String)).canonicalFile }
                    val root = File(activity.cacheDir, "package-installs").canonicalFile
                    require(staged.distinct().size == staged.size &&
                        staged.all { it.startsWith(root) && it.parentFile == staged.first().parentFile }) {
                        "Expected APKs in one staging directory."
                    }
                    require(staged.all { it.isFile }) { "A downloaded APK is missing." }
                    if (call.method == "checkUpdateSigner") {
                        val apk = staged.single()
                        runOperation { withContext(Dispatchers.IO) { checkUpdateSigner(apk) } }
                    } else if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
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

    // Only query the catalog IDs supplied by Flutter, never the whole device.
    @Suppress("DEPRECATION")
    private fun installedApp(id: String): Map<String, Any?>? {
        val info = try {
            activity.packageManager.getPackageInfo(id, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        val flags = info.applicationInfo?.flags ?: 0
        return mapOf(
            "packageName" to info.packageName,
            "versionCode" to if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong(),
            "versionName" to info.versionName,
            "isSystemApp" to (flags and ApplicationInfo.FLAG_SYSTEM != 0)
        )
    }

    @Suppress("DEPRECATION")
    private fun openUninstaller(id: String) {
        require(id.isNotBlank() && id != activity.packageName) { "Cannot uninstall OpenPelo from itself." }
        val prompt = Intent(Intent.ACTION_UNINSTALL_PACKAGE, Uri.fromParts("package", id, null))
            .putExtra(Intent.EXTRA_RETURN_RESULT, true)
        activity.startActivityForResult(prompt, UNINSTALL)
    }

    // Diagnose an incompatible update before prompting. Android still verifies the APK at install.
    @Suppress("DEPRECATION")
    private fun checkUpdateSigner(apk: File): Boolean {
        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
        val installed = pm.getPackageInfo(activity.packageName, flags)
        val update = checkNotNull(pm.getPackageArchiveInfo(apk.path, flags)) {
            "Android could not read the update APK."
        }
        check(update.packageName == installed.packageName) { "The downloaded APK is not OpenPelo." }
        val unreadable = "Android could not verify the OpenPelo signing certificates."
        if (Build.VERSION.SDK_INT >= 28) {
            val current = checkNotNull(installed.signingInfo) { unreadable }
            val next = checkNotNull(update.signingInfo) { unreadable }
            if (current.hasMultipleSigners() || next.hasMultipleSigners()) {
                return current.apkContentsSigners.toSet() == next.apkContentsSigners.toSet()
            }
            // A newer key may have a verified proof of rotation from the installed one.
            return current.apkContentsSigners.single() in next.signingCertificateHistory
        }
        return checkNotNull(installed.signatures) { unreadable }.toSet() ==
            checkNotNull(update.signatures) { unreadable }.toSet()
    }

    private fun runOperation(block: suspend () -> Boolean) {
        val reply = requireNotNull(pending)
        scope.launch {
            try {
                val value = block()
                if (pending === reply) clear()?.success(value)
            } catch (e: InstallFailure) {
                if (pending === reply) clear()?.error("install", e.message, e.detail)
            } catch (e: Exception) {
                if (pending === reply) clear()?.error("install", e.message ?: "Android could not process the APK.", null)
            }
        }
    }

    private fun openInstaller() {
        val files = staged
        runOperation { installPackage(activity, files) }
    }

    fun onResult(request: Int, result: Int): Boolean {
        if (request == UNINSTALL && pending != null) {
            clear()?.success(result == Activity.RESULT_OK)
            return true
        }
        if (request != SOURCE_SETTINGS || pending == null) return false
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            fail("Allow installs from OpenPelo in Android settings to install this APK.")
        } else {
            openInstaller()
        }
        return true
    }

    fun close() {
        scope.cancel()
        fail("The installer activity closed.")
    }

    private fun fail(message: String) {
        clear()?.error("install", message, null)
    }

    private fun clear(): MethodChannel.Result? {
        val reply = pending
        pending = null
        staged = emptyList()
        return reply
    }

    companion object {
        private const val SOURCE_SETTINGS = 0x5040
        private const val UNINSTALL = 0x5041
    }
}
