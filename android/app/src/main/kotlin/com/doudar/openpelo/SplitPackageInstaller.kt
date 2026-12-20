package com.doudar.openpelo

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.content.pm.PackageInstaller.SessionParams
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import java.io.File
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** A split set is one package. Android validates and installs all APKs atomically. */
internal suspend fun installSplitPackage(activity: Activity, files: List<File>): Boolean =
    withContext(Dispatchers.IO) {
        val context = activity.applicationContext
        val installer = context.packageManager.packageInstaller
        val params = SessionParams(SessionParams.MODE_FULL_INSTALL).apply {
            setSize(files.sumOf { it.length() })
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(SessionParams.USER_ACTION_REQUIRED)
        }
        val sessionId = installer.createSession(params)
        val action = "${context.packageName}.INSTALL_STATUS.$sessionId"
        val result = CompletableDeferred<Boolean>()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (!isActive || result.isCompleted || intent.action != action ||
                    intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != sessionId) return

                try {
                    when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                        PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                            val prompt = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
                            activity.startActivity(checkNotNull(prompt) { "Missing Android install confirmation." })
                        }
                        PackageInstaller.STATUS_SUCCESS -> result.complete(true)
                        PackageInstaller.STATUS_FAILURE_ABORTED -> result.complete(false)
                        else -> error(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                            ?: "Android declined the package (status $status).")
                    }
                } catch (e: Exception) {
                    result.completeExceptionally(e)
                }
            }
        }
        var callback: PendingIntent? = null
        var registered = false
        try {
            installer.openSession(sessionId).use { session ->
                files.forEachIndexed { index, file ->
                    ensureActive()
                    val name = if (index == 0) "base.apk" else "split-$index.apk"
                    session.openWrite(name, 0, file.length()).use { output ->
                        file.inputStream().use { it.copyTo(output) }
                        session.fsync(output)
                    }
                }
                ensureActive()
                ContextCompat.registerReceiver(context, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
                registered = true
                // PackageInstaller must fill in status extras, including a possible confirmation intent.
                val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val status = PendingIntent.getBroadcast(context, sessionId,
                    Intent(action).setPackage(context.packageName), flags or PendingIntent.FLAG_CANCEL_CURRENT)
                callback = status
                session.commit(status.intentSender)
            }
            withTimeoutOrNull(5 * 60_000L) { result.await() }
                ?: error("Timed out waiting for Android to finish the installation.")
        } catch (e: Exception) {
            // Android may already have discarded a failed session.
            runCatching { installer.abandonSession(sessionId) }
            throw e
        } finally {
            if (registered) context.unregisterReceiver(receiver)
            callback?.cancel()
        }
    }
