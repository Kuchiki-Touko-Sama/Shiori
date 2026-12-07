package dev.shiori.shiori

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.webkit.CookieManager
import androidx.core.content.pm.PackageInfoCompat
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val COOKIE_CHANNEL = "dev.shiori.shiori/webview_cookies"
        private const val APP_INFO_CHANNEL = "dev.shiori.shiori/app_info"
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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_INFO_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppInfo" -> {
                    val packageInfo = readPackageInfo()
                    val appName = applicationInfo.loadLabel(packageManager).toString()
                    val buildNumber = PackageInfoCompat.getLongVersionCode(packageInfo).toString()
                    result.success(
                        mapOf(
                            "appName" to appName,
                            "packageName" to packageName,
                            "version" to (packageInfo.versionName ?: "1.0.0"),
                            "buildNumber" to buildNumber,
                        ),
                    )
                }

                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    result.success(openExternalUrl(url))
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun readPackageInfo(): PackageInfo {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
    }

    private fun openExternalUrl(rawUrl: String): Boolean {
        val uri = runCatching { Uri.parse(rawUrl) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") {
            return false
        }
        val intent = Intent(Intent.ACTION_VIEW, uri).apply {
            addCategory(Intent.CATEGORY_BROWSABLE)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}
