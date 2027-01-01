package com.doudar.openpelo

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Copy directly to Android's document provider. A ride can exceed the app's heap. */
internal class RecordingExport(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private var pending: Pair<File, MethodChannel.Result>? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "export") return result.notImplemented()
        if (pending != null) return result.error("busy", "Already exporting a recording.", null)
        try {
            val source = File(requireNotNull(call.arguments as? String)).canonicalFile
            require(source.isFile && source.name.startsWith("peloton_tutorial_") && source.extension == "mp4")
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("video/mp4")
                .putExtra(Intent.EXTRA_TITLE, source.name)
            pending = source to result
            activity.startActivityForResult(intent, SAVE_RECORDING)
        } catch (_: Exception) {
            pending = null
            result.error("export", "Could not open the recording or the Android save dialog.", null)
        }
    }

    fun onResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request != SAVE_RECORDING) return false
        val (source, reply) = pending ?: return true
        if (result == Activity.RESULT_CANCELED) {
            pending = null
            reply.success(false)
            return true
        }
        val destination = data?.data
        scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    require(result == Activity.RESULT_OK && destination != null && destination.scheme == "content")
                    source.inputStream().use { input ->
                        checkNotNull(activity.contentResolver.openOutputStream(destination)).use { output ->
                            input.copyTo(output)
                        }
                    }
                }
                reply.success(true)
            } catch (_: Exception) {
                if (pending != null) reply.error("export", "Could not save the recording. Try another folder.", null)
            } finally {
                pending = null
            }
        }
        return true
    }

    fun close() {
        pending?.second?.error("export", "The recording export was interrupted.", null)
        pending = null
        scope.cancel()
    }

    companion object {
        private const val SAVE_RECORDING = 0x5042
    }
}
