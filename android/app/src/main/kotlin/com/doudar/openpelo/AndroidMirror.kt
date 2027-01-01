package com.doudar.openpelo

import com.flyfishxu.kadb.Kadb
import com.flyfishxu.kadb.stream.AdbStream
import java.io.DataInputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import kotlinx.coroutines.*

/** One scrcpy server and two streams multiplexed over an existing ADB session. */
internal class AndroidMirror(
    val client: Kadb,
    val scid: String,
    private val token: String,
    private val onClosed: (AndroidMirror) -> Unit,
) : AutoCloseable {
    private val workers = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val resources = mutableListOf<AutoCloseable>()
    private var closed = false

    suspend fun start(maxSize: Int, maxFps: Int, bitRate: Int): Int = workers.async {
        require(scid.matches(Regex("[0-7][0-9a-f]{7}")) && token.matches(Regex("[0-9a-f]{32}")))
        require(maxSize in 0..16384 && maxFps in 1..120 && bitRate in 100000..100000000)
        withTimeoutOrNull(10_000L) {
            val server = open(
                "shell:CLASSPATH=/data/local/tmp/openpelo-scrcpy-$scid.jar exec app_process / " +
                    "com.genymobile.scrcpy.Server 3.3.4 scid=$scid video=true audio=false control=true " +
                    "tunnel_forward=true video_codec=h264 send_frame_meta=true send_codec_meta=true " +
                    "send_device_meta=true send_dummy_byte=true clipboard_autosync=false " +
                    "max_size=$maxSize max_fps=$maxFps video_bit_rate=$bitRate " +
                    "video_codec_options=max-bframes:int=0,i-frame-interval:int=1 cleanup=false"
            )
            // Keep the shell alive and drain its output without retaining device logs.
            pump {
                val buffer = ByteArray(8192)
                while (server.source.read(buffer) != -1) { }
            }
            val destination = "localabstract:scrcpy_$scid"
            val video = awaitVideo(destination)
            val control = open(destination)
            val listener = own(ServerSocket(0, 2, InetAddress.getByName("127.0.0.1")))
            listener.soTimeout = 5000
            val port = listener.localPort
            pump {
                val videoSocket = accept(listener)
                val controlSocket = accept(listener)
                listener.close()
                pump { control.source.inputStream().copyTo(controlSocket.getOutputStream()) }
                pump {
                    val input = controlSocket.getInputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val n = input.read(buffer)
                        if (n == -1) break
                        control.sink.write(buffer, 0, n).flush()
                    }
                }
                video.source.inputStream().copyTo(videoSocket.getOutputStream())
            }
            port
        } ?: error("Timed out starting scrcpy on the Android device")
    }.await()

    private suspend fun open(destination: String) = runInterruptible { own(client.open(destination)) }

    private suspend fun awaitVideo(destination: String): AdbStream {
        while (true) {
            try {
                return open(destination)
            } catch (_: IOException) {
                // The server may not have bound the abstract socket yet.
                delay(80)
            }
        }
    }

    private fun accept(listener: ServerSocket): Socket {
        val socket = own(listener.accept())
        socket.soTimeout = 2000
        socket.tcpNoDelay = true
        val supplied = ByteArray(32)
        DataInputStream(socket.getInputStream()).readFully(supplied)
        check(MessageDigest.isEqual(token.toByteArray(Charsets.US_ASCII), supplied))
        socket.soTimeout = 0
        // Dart waits for each ACK before opening the next socket or parsing video.
        socket.getOutputStream().apply { write(1); flush() }
        return socket
    }

    private fun pump(block: () -> Unit) {
        workers.launch {
            try {
                runInterruptible { block() }
            } catch (_: Exception) {
                // A socket or the ADB connection closed. Signal EOF to Dart.
            } finally {
                close()
            }
        }
    }

    private fun <T : AutoCloseable> own(resource: T): T = synchronized(resources) {
        if (closed) {
            resource.close()
            error("Mirror closed during startup")
        }
        resources.add(resource)
        resource
    }

    override fun close() {
        val owned = synchronized(resources) {
            if (closed) return
            closed = true
            resources.reversed()
        }
        workers.cancel()
        onClosed(this)
        owned.forEach { runCatching { it.close() } }
    }
}
