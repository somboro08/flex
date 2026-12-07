package com.example.flex

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import me.leolin.shortcutbadger.ShortcutBadger
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannel()
    }

    // Must match the channel_id sent by the backend in FCM messages.
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "flex_default",
                "Notifications Flex",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Réservations, messages et alertes Flex"
            }
            getSystemService(NotificationManager::class.java)
                ?.createNotificationChannel(channel)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Exposes the package name and the signing certificate SHA-1 of the
        // installed APK. This lets the app show the exact fingerprint Google
        // must have registered, without requiring `adb logcat`.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flex/diagnostics")
            .setMethodCallHandler { call, result ->
                if (call.method == "androidDiagnostics") {
                    result.success(androidDiagnostics())
                } else {
                    result.notImplemented()
                }
            }

        // Launcher badge, driven by the unread notification count. Kept in the
        // app instead of a third-party plugin so the Gradle build stays
        // compatible with AGP 8 without extra plugin-specific configuration.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flex/badge")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(
                        ShortcutBadger.isBadgeCounterSupported(applicationContext),
                    )
                    "updateBadge" -> {
                        val count = call.argument<Int>("count") ?: 0
                        val ok = try {
                            if (count <= 0) {
                                ShortcutBadger.removeCount(applicationContext)
                            } else {
                                ShortcutBadger.applyCount(applicationContext, count)
                            }
                        } catch (e: Exception) {
                            false
                        }
                        result.success(ok)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun androidDiagnostics(): Map<String, String> {
        return try {
            val packageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                val legacy = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                legacy
            }

            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.signingInfo?.apkContentsSigners
            } else {
                @Suppress("DEPRECATION")
                val legacy = packageInfo.signatures
                legacy
            }

            val sha1 = signatures?.firstOrNull()?.toByteArray()?.let { signature ->
                val digest = MessageDigest.getInstance("SHA-1").digest(signature)
                digest.joinToString(":") { byte -> "%02X".format(byte.toInt() and 0xFF) }
            } ?: "unknown"

            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                val legacy = packageInfo.versionCode.toLong()
                legacy
            }

            mapOf(
                "packageName" to packageName,
                "sha1" to sha1,
                "versionName" to (packageInfo.versionName ?: "unknown"),
                "versionCode" to versionCode.toString(),
                "androidVersion" to Build.VERSION.RELEASE,
            )
        } catch (e: Exception) {
            mapOf("nativeDiagnosticsError" to (e.message ?: e.toString()))
        }
    }
}
