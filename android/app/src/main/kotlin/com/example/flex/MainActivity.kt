package com.example.flex

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import me.leolin.shortcutbadger.ShortcutBadger
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_ID = "flex_default"
        private const val EXTRA_ROUTE = "flex_notification_route"
    }

    private var notificationsChannel: MethodChannel? = null
    private var pendingRoute: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannel()
        // Remember a route carried by the notification that launched the app.
        // It is consumed once by the Flutter side after the router is ready.
        pendingRoute = intent?.getStringExtra(EXTRA_ROUTE)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = intent.getStringExtra(EXTRA_ROUTE)
        if (!route.isNullOrEmpty()) {
            val channel = notificationsChannel
            if (channel == null) {
                pendingRoute = route
            } else {
                channel.invokeMethod("onNotificationTap", route)
            }
            intent.removeExtra(EXTRA_ROUTE)
        }
    }

    // Must match the channel_id sent by the backend in FCM messages.
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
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

        // System-tray notifications that FCM does not display by itself (the
        // app is in the foreground) plus the real notification permission.
        notificationsChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flex/notifications")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "show" -> {
                            val title = call.argument<String>("title") ?: "Flex"
                            val body = call.argument<String>("body") ?: ""
                            val route = call.argument<String>("route")
                            result.success(showNotification(title, body, route))
                        }
                        "areNotificationsEnabled" ->
                            result.success(areNotificationsEnabled())
                        "openSettings" -> {
                            openNotificationSettings()
                            result.success(null)
                        }
                        "consumeLaunchRoute" -> {
                            val route = pendingRoute
                            pendingRoute = null
                            intent?.removeExtra(EXTRA_ROUTE)
                            result.success(route)
                        }
                        else -> result.notImplemented()
                    }
                }
    }

    private fun areNotificationsEnabled(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = checkSelfPermission(
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }
        val manager = getSystemService(NotificationManager::class.java) ?: return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.N || manager.areNotificationsEnabled()
    }

    private fun showNotification(title: String, body: String, route: String?): Boolean {
        if (!areNotificationsEnabled()) return false

        try {
            createNotificationChannel()
            val notificationId = (System.currentTimeMillis() % Int.MAX_VALUE).toInt()

            val launchIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                if (!route.isNullOrEmpty()) putExtra(EXTRA_ROUTE, route)
            }
            val pendingIntent = PendingIntent.getActivity(
                this,
                notificationId,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            builder
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                @Suppress("DEPRECATION")
                builder.setPriority(Notification.PRIORITY_HIGH)
            }

            getSystemService(NotificationManager::class.java)
                ?.notify(notificationId, builder.build())
            return true
        } catch (e: Exception) {
            return false
        }
    }

    private fun openNotificationSettings() {
        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.fromParts("package", packageName, null)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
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
                "notificationsEnabled" to areNotificationsEnabled().toString(),
            )
        } catch (e: Exception) {
            mapOf("nativeDiagnosticsError" to (e.message ?: e.toString()))
        }
    }
}
