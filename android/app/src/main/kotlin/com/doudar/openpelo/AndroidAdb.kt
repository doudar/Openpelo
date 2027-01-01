package com.doudar.openpelo

import android.app.Activity
import android.app.AlertDialog
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.wifi.WifiManager
import androidx.core.content.ContextCompat
import com.flyfishxu.kadb.Kadb
import com.flyfishxu.kadb.cert.KadbCert
import com.flyfishxu.kadb.cert.OkioFilePrivateKeyStore
import com.flyfishxu.kadb.usb.KadbUsb
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.*
import okio.Path.Companion.toOkioPath
import okio.source

internal class AndroidAdb(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val usb = activity.getSystemService(UsbManager::class.java)
    private val sessions = ConcurrentHashMap<String, Kadb>()
    private val mirrors = ConcurrentHashMap<String, AndroidMirror>()
    private val pairing = ConcurrentHashMap<String, Deferred<Unit>>()
    private val deadlines = Executors.newSingleThreadScheduledExecutor()
    private var multicast: WifiManager.MulticastLock? = null

    init {
        val key = File(activity.noBackupFilesDir, "adbkey").toOkioPath()
        KadbCert.configure(OkioFilePrivateKeyStore(key))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        scope.launch {
            try {
                val value: Any? = when (call.method) {
                    "connectUsb" -> {
                        connectUsb()
                        null
                    }
                    "command" -> withContext(Dispatchers.IO) {
                        val args = requireNotNull(call.argument<List<String>>("args"))
                        command(args, call.argument<Int>("timeoutMs")?.toLong())
                    }
                    "screenshot" -> withContext(Dispatchers.IO) {
                        val client = sessions[call.arguments as String] ?: error("Device disconnected")
                        client.open("exec:screencap -p").use { it.source.readByteArray() }
                    }
                    "startMirror" -> withContext(Dispatchers.IO) { startMirror(call) }
                    "stopMirror" -> withContext(Dispatchers.IO) {
                        val serial = requireNotNull(call.argument<String>("serial"))
                        val scid = requireNotNull(call.argument<String>("scid"))
                        mirrors[serial]?.takeIf { it.scid == scid }?.close()
                        null
                    }
                    "multicast" -> {
                        if (call.arguments == true && multicast == null) {
                            val wifi = activity.applicationContext.getSystemService(WifiManager::class.java)
                            multicast = wifi.createMulticastLock("OpenPelo ADB discovery").apply { acquire() }
                        } else if (call.arguments == false) {
                            multicast?.release()
                            multicast = null
                        }
                        null
                    }
                    else -> {
                        result.notImplemented()
                        return@launch
                    }
                }
                result.success(value)
            } catch (e: Exception) {
                result.error("adb", e.message ?: "Device connection failed", null)
            }
        }
    }

    private suspend fun connectUsb() {
        val devices = KadbUsb.devices(usb)
        check(devices.isNotEmpty()) {
            "No USB debugging device found. Enable USB debugging on the target and use a data cable with this phone in USB host mode."
        }
        val device = if (devices.size == 1) devices.first() else suspendCancellableCoroutine { cont ->
            val labels = devices.map { "${it.productName ?: "Android device"} (${it.deviceName})" }
            val dialog = AlertDialog.Builder(activity).setTitle("Choose a USB device")
                .setItems(labels.toTypedArray()) { _, index -> cont.resume(devices[index]) }
                .setOnCancelListener { cont.cancel(CancellationException("USB selection cancelled")) }
                .show()
            cont.invokeOnCancellation { activity.runOnUiThread { dialog.dismiss() } }
        }
        if (!usb.hasPermission(device)) requestPermission(device)
        withContext(Dispatchers.IO) {
            openSession("usb-${device.deviceId}") { KadbUsb.create(activity, device) }
        }
    }

    private suspend fun requestPermission(device: UsbDevice) {
        val action = "${activity.packageName}.USB_PERMISSION.${device.deviceId}"
        val granted = CompletableDeferred<Boolean>()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == action) granted.complete(usb.hasPermission(device))
            }
        }
        ContextCompat.registerReceiver(activity, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        val intent = PendingIntent.getBroadcast(activity, device.deviceId, Intent(action).setPackage(activity.packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        try {
            usb.requestPermission(device, intent)
            check(withTimeout(60000) { granted.await() }) { "USB permission was declined or the device was unplugged." }
        } finally {
            activity.unregisterReceiver(receiver)
            intent.cancel()
        }
    }

    private fun openSession(serial: String, create: () -> Kadb) {
        val existing = sessions[serial]
        if (existing?.connectionCheck() == true) return
        val client = create()
        val timeout = deadlines.schedule({ client.close() }, 45, TimeUnit.SECONDS)
        try {
            check(client.shell("echo openpelo").output.trim() == "openpelo")
            check(timeout.cancel(false) && scope.isActive) { "Connection timed out" }
            sessions.put(serial, client)?.let { closeSession(serial, it) }
        } catch (e: Exception) {
            client.close()
            throw IllegalStateException("Could not authorize $serial. Check the connection and accept the debugging prompt on the target.", e)
        } finally {
            timeout.cancel(false)
        }
    }

    private suspend fun startMirror(call: MethodCall): Int {
        val serial = requireNotNull(call.argument<String>("serial"))
        val client = sessions[serial] ?: error("Device disconnected")
        val mirror = AndroidMirror(
            client,
            requireNotNull(call.argument<String>("scid")),
            requireNotNull(call.argument<String>("token")),
        ) { mirrors.remove(serial, it) }
        try {
            check(mirrors.putIfAbsent(serial, mirror) == null) { "Already mirroring this device" }
            check(scope.isActive && sessions[serial] === client) { "Device disconnected" }
            return mirror.start(
                requireNotNull(call.argument<Int>("maxSize")),
                requireNotNull(call.argument<Int>("maxFps")),
                requireNotNull(call.argument<Int>("bitRate")),
            )
        } catch (e: Exception) {
            mirror.close()
            throw e
        }
    }

    private fun closeSession(serial: String, client: Kadb) {
        mirrors[serial]?.takeIf { it.client === client }?.close()
        client.close()
    }

    private fun response(stdout: String = "", stderr: String = "", exitCode: Int = 0) =
        mapOf("stdout" to stdout, "stderr" to stderr, "exitCode" to exitCode)

    private suspend fun command(args: List<String>, timeoutMs: Long?): Map<String, Any> {
        try {
            when (args.first()) {
                "devices" -> {
                    for ((serial, client) in sessions) {
                        if (!client.connectionCheck() && sessions.remove(serial, client)) closeSession(serial, client)
                    }
                    return response("List of devices attached\n" + sessions.keys.sorted().joinToString("\n") { "$it\tdevice" })
                }
                "disconnect" -> {
                    // A remembered address can now belong to another device.
                    val endpoint = args[1]
                    sessions.remove(endpoint)?.let { closeSession(endpoint, it) }
                    return response()
                }
                "connect", "pair" -> {
                    val endpoint = args[1]
                    val host = endpoint.substringBeforeLast(':')
                    val port = endpoint.substringAfterLast(':').toInt()
                    require(host.isNotBlank() && port in 1..65535) { "Enter a valid host and port." }
                    if (args.first() == "pair") {
                        require(args[2].matches(Regex("[0-9]{6}"))) { "Enter the six-digit pairing code." }
                        pair(host, port, args[2])
                        return response("Successfully paired to $endpoint")
                    }
                    openSession(endpoint) { Kadb.create(host, port, connectTimeout = 8000) }
                    return response("connected to $endpoint")
                }
                "-s" -> return deviceCommand(args, timeoutMs)
                else -> error("Unsupported Android ADB command: ${args.first()}")
            }
        } catch (e: Exception) {
            return response(stderr = e.message ?: "ADB operation failed", exitCode = 1)
        }
    }

    private suspend fun pair(host: String, port: Int, code: String) {
        // Kadb's socket handshake is blocking. Bound the UI wait independently
        // and avoid opening another socket to the same pending pairing port.
        val endpoint = "$host:$port"
        val attempt = scope.async(Dispatchers.IO, start = CoroutineStart.LAZY) {
            Kadb.pair(host, port, code, "OpenPelo")
        }
        if (pairing.putIfAbsent(endpoint, attempt) != null) {
            attempt.cancel()
            error("Pairing is already in progress at $endpoint.")
        }
        attempt.invokeOnCompletion { pairing.remove(endpoint, attempt) }
        withTimeoutOrNull(30000) { attempt.await() }
            ?: error("Pairing timed out. Reopen the pairing dialog and check the IP and pairing port.")
    }

    private fun deviceCommand(args: List<String>, timeoutMs: Long?): Map<String, Any> {
        val serial = args[1]
        val client = sessions[serial] ?: error("Device disconnected")
        val timeout = timeoutMs?.let {
            deadlines.schedule({
                if (sessions.remove(serial, client)) closeSession(serial, client)
            }, it, TimeUnit.MILLISECONDS)
        }
        try {
            return when (args[2]) {
                "shell" -> {
                    val result = client.shell(args.drop(3).joinToString(" "))
                    response(result.output, result.errorOutput, result.exitCode)
                }
                "tcpip" -> {
                    require(args[3] == "5555")
                    response(client.open("tcpip:5555").use { it.source.readUtf8() })
                }
                "push" -> {
                    client.push(File(args[3]), args[4])
                    response()
                }
                "pull" -> {
                    client.pull(File(args[4]), args[3])
                    response()
                }
                "install" -> {
                    val apk = File(args.last())
                    val flags = args.subList(3, args.lastIndex).toTypedArray()
                    apk.source().use { client.install(it, apk.length(), *flags) }
                    response("Success")
                }
                "install-multiple" -> {
                    require(args.size >= 6 && args[3] == "-r")
                    val apks = args.drop(4).map { File(it) }
                    require(apks.all { it.isFile && it.length() > 0 }) { "Missing or empty APK" }
                    client.installMultiple(apks, "-r")
                    response("Success")
                }
                "uninstall" -> {
                    val result = client.shell("pm uninstall " + shellQuote(args[3]))
                    response(result.output, result.errorOutput, result.exitCode)
                }
                else -> error("Unsupported Android ADB command: ${args[2]}")
            }
        } finally {
            timeout?.cancel(false)
        }
    }

    private fun shellQuote(value: String) = "'" + value.replace("'", "'\\''") + "'"

    fun close() {
        scope.cancel()
        multicast?.release()
        multicast = null
        // Kadb writes ADB close packets. Never do this on the activity thread.
        deadlines.execute {
            mirrors.values.forEach { it.close() }
            mirrors.clear()
            sessions.values.forEach { runCatching { it.close() } }
            sessions.clear()
        }
        deadlines.shutdown()
    }
}
