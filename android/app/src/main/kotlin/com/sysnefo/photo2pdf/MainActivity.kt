package com.sysnefo.photo2pdf

import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // Video reading runs here, one job at a time, so the screen keeps painting
    // while a frame is decoded.
    private val videoExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var retriever: MediaMetadataRetriever? = null
    private var retrieverPath: String? = null

    // One reader per video; a new path releases the old one.
    private fun retrieverFor(path: String): MediaMetadataRetriever {
        val current = retriever
        if (current != null && retrieverPath == path) return current
        current?.release()
        val fresh = MediaMetadataRetriever()
        fresh.setDataSource(path)
        retriever = fresh
        retrieverPath = path
        return fresh
    }

    private fun runOnMain(action: () -> Unit) {
        mainHandler.post { action() }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Opening a saved PDF with the phone's viewer. The read grant lets the
        // viewer open the file the app just wrote in Downloads or in the
        // folder the person chose.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "photo2pdf/open")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val location = call.argument<String>("uri")
                if (location.isNullOrEmpty()) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    val uri = if (location.contains("://")) {
                        Uri.parse(location)
                    } else {
                        Uri.fromFile(java.io.File(location))
                    }
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/pdf")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (error: Exception) {
                    result.success(false)
                }
            }

        // Videos to PDF pages: the length in seconds and one JPEG frame at a
        // time. The phone's own media reader does the decoding.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "photo2pdf/video")
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "duration" -> videoExecutor.execute {
                        try {
                            val ms = retrieverFor(path)
                                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                                ?.toLongOrNull()
                            val seconds = if (ms != null && ms > 0) ms / 1000.0 else null
                            runOnMain { result.success(seconds) }
                        } catch (error: Exception) {
                            runOnMain {
                                result.error("video", error.message ?: "Cannot read the video", null)
                            }
                        }
                    }
                    "frame" -> {
                        val timeMs = (call.argument<Number>("timeMs") ?: 0).toLong()
                        val maxWidth = (call.argument<Number>("maxWidth") ?: 1280).toInt()
                        videoExecutor.execute {
                            try {
                                val bitmap = retrieverFor(path).getFrameAtTime(
                                    timeMs * 1000L,
                                    MediaMetadataRetriever.OPTION_CLOSEST,
                                )
                                if (bitmap == null) {
                                    runOnMain { result.success(null) }
                                    return@execute
                                }
                                val scaled = if (bitmap.width > maxWidth && maxWidth > 0) {
                                    val height = maxOf(1, bitmap.height * maxWidth / bitmap.width)
                                    Bitmap.createScaledBitmap(bitmap, maxWidth, height, true)
                                } else {
                                    bitmap
                                }
                                val out = ByteArrayOutputStream()
                                scaled.compress(Bitmap.CompressFormat.JPEG, 88, out)
                                if (scaled !== bitmap) scaled.recycle()
                                bitmap.recycle()
                                runOnMain { result.success(out.toByteArray()) }
                            } catch (error: Exception) {
                                runOnMain {
                                    result.error("video", error.message ?: "Cannot read a frame", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        videoExecutor.shutdown()
        retriever?.release()
        retriever = null
        retrieverPath = null
        super.onDestroy()
    }
}
