package com.sysnefo.photo2pdf

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
    }
}
