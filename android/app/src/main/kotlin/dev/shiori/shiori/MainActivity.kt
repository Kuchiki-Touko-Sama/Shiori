package dev.shiori.shiori

import android.os.Build
import android.os.Bundle
import android.webkit.CookieManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val COOKIE_CHANNEL = "dev.shiori.shiori/webview_cookies"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            COOKIE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            val cookieManager = CookieManager.getInstance()
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrEmpty()) {
                        result.error("INVALID_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    result.success(cookieManager.getCookie(url))
                }

                "setCookie" -> {
                    val url = call.argument<String>("url")
                    val cookie = call.argument<String>("cookie")
                    if (url.isNullOrEmpty() || cookie == null) {
                        result.error("INVALID_ARGS", "url and cookie are required", null)
                        return@setMethodCallHandler
                    }
                    cookieManager.setCookie(url, cookie)
                    result.success(null)
                }

                "flush" -> {
                    cookieManager.flush()
                    result.success(null)
                }

                "clearSessionCookies" -> {
                    cookieManager.removeSessionCookies { removed ->
                        cookieManager.flush()
                        result.success(removed)
                    }
                }

                "clearAllCookies" -> {
                    cookieManager.removeAllCookies { removed ->
                        cookieManager.flush()
                        result.success(removed)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }
}
