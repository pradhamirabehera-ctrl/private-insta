package com.privateinsta.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "private_insta/share"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "Share to Instagram" (Instagram integration, Phase 4): a plain
        // Android ACTION_SEND share sheet. No share_plus dependency —
        // see lib/features/instagram/instagram_share.dart. Direct
        // publishing to Instagram is out of scope (Content Publishing
        // API + App Review, Business accounts only).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "shareText") {
                    val text = call.argument<String>("text").orEmpty()
                    if (text.isEmpty()) {
                        result.success(false)
                    } else {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        startActivity(
                            Intent.createChooser(intent, "Share to Instagram"),
                        )
                        result.success(true)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
